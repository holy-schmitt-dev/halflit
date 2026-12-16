import HalflitHooks
import ImageIO
import PlatformKit
import SchedulerCore
import SwiftUI

// The Looks section in the "edge is the control" design (docs/design/Looks.dc.html): what Light and
// Dark set on this Mac, as a sun half and a night half.

// MARK: - Model

extension AppModel {
    /// The quick scene behind a look: "Light" or "Dark".
    static func lookName(_ appearance: Appearance) -> String { appearance == .light ? "Light" : "Dark" }

    /// What Light or Dark sets.
    func look(_ appearance: Appearance) -> SchedulerCore.Scene {
        var scene = savedLook(appearance)
        scene.appearance = appearance
        return scene
    }

    private func savedLook(_ appearance: Appearance) -> SchedulerCore.Scene {
        config.quickScenes.first { $0.name == Self.lookName(appearance) }?.scene ?? SchedulerCore.Scene(appearance: appearance)
    }

    /// Changes a look and saves it. Rules that switch to the look keep switching to it: a rule with
    /// exactly the old scene gets the new one. Returns false when the change is not valid.
    @discardableResult
    func editLook(_ appearance: Appearance, _ change: (inout SchedulerCore.Scene) -> Void) -> Bool {
        let old = savedLook(appearance)
        var new = look(appearance)
        change(&new)
        new.appearance = appearance
        do { try new.validate() } catch { return false }
        guard new != old else { return true }
        var updated = config
        let quick = QuickScene(name: Self.lookName(appearance), scene: new)
        if let index = updated.quickScenes.firstIndex(where: { $0.name == quick.name }) {
            updated.quickScenes[index] = quick
        } else {
            updated.quickScenes.append(quick)
        }
        for index in updated.schedule.rules.indices where updated.schedule.rules[index].scene == old {
            updated.schedule.rules[index].scene = new
        }
        save(updated)
        return true
    }

    func applyLook(_ appearance: Appearance) {
        pick(QuickScene(name: Self.lookName(appearance), scene: look(appearance)))
    }

    /// Warmth in percent: nil leaves Night Shift alone, 0 turns it off.
    func setWarmth(_ percent: Int?, in appearance: Appearance) {
        editLook(appearance) { $0.nightShift = percent.map { $0 == 0 ? .off : .on(warmth: Double($0) / 100) } }
    }

    static func warmth(_ scene: SchedulerCore.Scene) -> Int? {
        switch scene.nightShift {
        case nil: nil
        case .off: 0
        case .on(let warmth): Int((warmth * 100).rounded())
        }
    }

    /// The picture this look sets. The other appearance's picture, if a hand-edited file has one, stays.
    func setWallpaper(_ path: String?, in appearance: Appearance) {
        editLook(appearance) { scene in
            var pair = scene.wallpaper ?? WallpaperPair()
            if appearance == .light { pair.lightImagePath = path } else { pair.darkImagePath = path }
            scene.wallpaper = pair == WallpaperPair() ? nil : pair
        }
    }

    static func wallpaper(_ scene: SchedulerCore.Scene, _ appearance: Appearance) -> String? {
        appearance == .light ? scene.wallpaper?.lightImagePath : scene.wallpaper?.darkImagePath
    }

    /// An empty name leaves the app alone.
    func setTheme(_ name: String?, for app: DevApp, in appearance: Appearance) {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let theme = trimmed?.isEmpty == false ? trimmed : nil
        editLook(appearance) { scene in
            var themes = scene.devThemes ?? DevThemes()
            switch app {
            case .terminal: themes.terminal = theme
            case .iTerm2: themes.iTerm2 = theme
            case .vsCode: themes.vsCode = theme
            case .cursor: themes.cursor = theme
            case .xcode: themes.xcode = theme
            }
            scene.devThemes = themes == DevThemes() ? nil : themes
        }
    }

    /// A rule's name: the quick scene it switches to, or what it sets when it is none of them.
    func title(of rule: Rule) -> String {
        config.quickScenes.first { $0.scene == rule.scene && !$0.scene.isEmpty }?.name ?? StatusText.summary(rule.scene)
    }

    /// Whether Looks shows a private feature: this Mac has it and it is on.
    func canUse(_ key: String) -> Bool {
        guard isPrivateFeatureOn(key), let state = privateFeatures.first(where: { $0.key == key })?.state else { return false }
        return switch state {
        case .available, .untested, .degraded: true
        case .notChecked, .unavailable: false
        }
    }

    /// Features left out of Looks, named for the note that says so.
    var unusableLookFeatures: [String] {
        privateFeatures.filter { feature in
            guard ["nightShift", "trueTone", "displayBrightness"].contains(feature.key), !canUse(feature.key) else { return false }
            return feature.state != .notChecked
        }.map(\.name)
    }

    /// What a look sets that has no control here, from a hand-edited file.
    func otherSettings(_ scene: SchedulerCore.Scene) -> String? {
        var parts = [SceneProperty.keyboardBacklight, .focusShortcut].compactMap { StatusText.label(of: $0, in: scene) }
        for app in DevApp.allCases where !themedApps.contains(app) {
            if let theme = scene.devThemes.flatMap(app.theme) { parts.append("\(app.displayName) theme \"\(theme)\"") }
        }
        return parts.isEmpty ? nil : "Also sets: " + parts.joined(separator: ", ")
    }

    /// "Terminal: Pro, VS Code: Dark Modern".
    static func themesText(_ themes: DevThemes) -> String {
        DevApp.allCases.compactMap { app in app.theme(in: themes).map { "\(app.displayName): \($0)" } }.joined(separator: ", ")
    }
}

// MARK: - Section

struct EdgeLooksSection: View {
    let model: AppModel
    let width: CGFloat
    /// The space below the section names, which the halves fill.
    let minHeight: CGFloat
    @Environment(\.edgeColors) private var colors

    /// Below this the halves stack.
    private static let halfWidth: CGFloat = 360

    var body: some View {
        let sideBySide = width >= Self.halfWidth * 2
        VStack(alignment: .leading, spacing: 0) {
            if let permission = model.appearancePermission {
                AppearancePermissionCard(state: permission, allow: { model.allowAppearanceManagement() }, notNow: { model.dismissAppearancePermission() }, openSettings: { model.perform(.appearance) })
                    .padding(EdgeInsets(top: 4, leading: 32, bottom: 16, trailing: 32))
            }
            if let outcome = model.outcome {
                EdgeOutcomeView(outcome: outcome, openSettings: { model.perform($0) })
                    .padding(EdgeInsets(top: 4, leading: 32, bottom: 16, trailing: 32))
            }
            let layout = sideBySide ? AnyLayout(HStackLayout(alignment: .top, spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            layout {
                ForEach(Appearance.allCases, id: \.self) { appearance in
                    LookHalf(model: model, appearance: appearance, width: sideBySide ? width / 2 : width)
                }
            }
            footer
        }
        .frame(minHeight: minHeight, alignment: .top)
        .onAppear { model.checkPrivateFeatures() }
    }

    private var footer: some View {
        let missing = model.unusableLookFeatures
        let themed = model.config.schedule.rules.filter { rule in
            rule.scene.devThemes != nil && !model.config.quickScenes.contains { $0.scene == rule.scene }
        }
        return VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Rules that switch to Light or Dark use these looks. Anything not set stays as the last look left it, so set it in both to switch it.")
                if !missing.isEmpty {
                    Text("Not shown, because this Mac does not have them or they are off in Settings: \(missing.joined(separator: ", ")).")
                }
            }
            .foregroundStyle(colors.secondary)
            .fixedSize(horizontal: false, vertical: true)

            if !model.otherQuickScenes.isEmpty {
                list("Your other scenes") {
                    ForEach(model.otherQuickScenes) { quick in
                        row(quick.name, StatusText.summary(quick.scene)) {
                            Button { model.pick(quick) } label: { ActionLabel("Apply now", symbol: "play.fill", size: 15) }
                                .buttonStyle(PlainEdgeButtonStyle(color: colors.accent))
                                .accessibilityLabel("Apply \(quick.name) now")
                        }
                    }
                }
            }
            if !themed.isEmpty {
                list("App themes in your rules") {
                    ForEach(themed) { rule in
                        row(StatusText.describe(rule), rule.scene.devThemes.map(AppModel.themesText) ?? "") {}
                    }
                }
            }
        }
        .padding(EdgeInsets(top: 20, leading: 32, bottom: 24, trailing: 32))
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func list(_ title: String, @ViewBuilder rows: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            EdgeSectionTitle(title)
            rows()
        }
    }

    private func row(_ title: String, _ detail: String, @ViewBuilder trailing: () -> some View) -> some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Edge.body(Edge.windowBody, .semibold)).monospacedDigit()
                Text(detail).foregroundStyle(colors.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            trailing()
        }
        .padding(.vertical, 8)
        .overlay(alignment: .bottom) { Rectangle().fill(colors.divider).frame(height: 1) }
    }
}

// MARK: - One half

/// What one look sets: sun with ink text, or night with light text, whatever the Mac shows now.
private struct LookHalf: View {
    let model: AppModel
    let appearance: Appearance
    let width: CGFloat
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let name = AppModel.lookName(appearance)
        let scene = model.look(appearance)
        let light = appearance == .light
        VStack(alignment: .leading, spacing: 22) {
            HStack(spacing: 16) {
                Text(name)
                    .font(Edge.display(Edge.windowTitle))
                    .tracking(Edge.displayTracking(Edge.windowTitle))
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Button { model.applyLook(appearance) } label: {
                    ActionLabel("Apply now", symbol: "play.fill", size: 15).foregroundStyle(light ? Edge.sun : Edge.night)
                }
                .buttonStyle(PillButtonStyle(height: Edge.minHit, hugs: true))
                .accessibilityLabel("Apply \(name) now")
                .accessibilityHint("Keeps it until the schedule's next switch.")
            }
            LookWallpaper(appearance: appearance, path: AppModel.wallpaper(scene, appearance)) {
                model.setWallpaper($0, in: appearance)
            }
            sliders(scene)
            VStack(spacing: 0) {
                if model.canUse("trueTone") { trueTone(scene.trueTone) }
                ForEach(model.themedApps, id: \.self) { app in
                    divider
                    ThemeRow(app: app, theme: scene.devThemes.flatMap(app.theme)) {
                        model.setTheme($0, for: app, in: appearance)
                    }
                }
            }
            if let other = model.otherSettings(scene) {
                Text(other).fixedSize(horizontal: false, vertical: true)
            }
        }
        .font(Edge.body(Edge.windowBody))
        .foregroundStyle(Edge.text)
        .padding(EdgeInsets(top: 24, leading: 32, bottom: 32, trailing: 32))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(light ? Edge.sun : Edge.night)
        .environment(\.colorScheme, light ? .light : .dark)
        .environment(\.edgeFocusColor, light ? Edge.curveOverSun : nil)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(name) look")
    }

    private var divider: some View {
        Rectangle().fill(.foreground).opacity(contrast == .increased ? 0.6 : 0.24).frame(height: 1)
    }

    @ViewBuilder private func sliders(_ scene: SchedulerCore.Scene) -> some View {
        let warmth = model.canUse("nightShift"), brightness = model.canUse("displayBrightness")
        if warmth || brightness {
            let layout = width >= 496 ? AnyLayout(HStackLayout(alignment: .top, spacing: 32))
                : AnyLayout(VStackLayout(spacing: 20))
            layout {
                if warmth {
                    BarSlider(title: "Night Shift warmth", value: AppModel.warmth(scene)) { model.setWarmth($0, in: appearance) }
                }
                if brightness {
                    // Never below 10%, so a look cannot leave the screen black (docs/SPEC.md 6.4).
                    BarSlider(title: "Brightness", value: scene.displayBrightness, minimum: 10) { percent in
                        model.editLook(appearance) { $0.displayBrightness = percent }
                    }
                }
            }
        }
    }

    @ViewBuilder private func trueTone(_ value: Bool?) -> some View {
        divider
        HStack(spacing: 4) {
            TrueToneButton(value: value) { on in model.editLook(appearance) { $0.trueTone = on } }
            if value != nil { ClearButton(title: "True Tone") { model.editLook(appearance) { $0.trueTone = nil } } }
        }
    }
}

private struct TrueToneButton: View {
    let value: Bool?
    let set: (Bool) -> Void
    @FocusState private var focused: Bool

    var body: some View {
        let text = value.map { $0 ? "On" : "Off" } ?? "Not set"
        Button { set(value != true) } label: {
            HStack(spacing: 10) {
                Text("True Tone")
                Spacer(minLength: 0)
                Text(text).font(Edge.body(Edge.windowBody, .semibold))
                Circle()
                    .fill(value == true ? AnyShapeStyle(.foreground) : AnyShapeStyle(.clear))
                    .overlay(Circle().strokeBorder(.foreground, lineWidth: 2))
                    .opacity(value == nil ? 0.5 : 1)
                    .frame(width: 22, height: 22)
            }
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focused($focused)
        .focusEffectDisabled()
        .edgeFocusRing(focused)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("True Tone")
        .accessibilityValue(text)
        .accessibilityAddTraits([.isButton, .isToggle])
        .accessibilityAction { set(value != true) }
    }
}

/// An app's theme by name. Halflit does not read the app's own list, so the name is typed.
private struct ThemeRow: View {
    let app: DevApp
    let theme: String?
    let set: (String?) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 4) {
            Text(app.displayName)
            TextField(app.displayName, text: $text, prompt: Text(verbatim: ""))
                .textFieldStyle(.plain)
                .font(Edge.body(Edge.windowBody, .semibold))
                .multilineTextAlignment(.trailing)
                .frame(minHeight: 48)
                // A field's own prompt ignores the trailing alignment.
                .overlay(alignment: .trailing) {
                    if text.isEmpty {
                        Text(prompt).foregroundStyle(Edge.secondaryText).allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
                .focused($focused)
                .focusEffectDisabled()
                .edgeFocusRing(focused)
                .onSubmit(save)
                .accessibilityLabel("\(app.displayName) \(app == .terminal ? "profile" : "theme")")
                .accessibilityHint("Type its name as \(app.displayName) shows it. Empty leaves \(app.displayName) alone.")
            if theme != nil { ClearButton(title: "\(app.displayName) theme") { text = ""; set(nil) } }
        }
        .onAppear { text = theme ?? "" }
        .onChange(of: theme) { text = theme ?? "" }
        .onChange(of: focused) { if !focused { save() } }
        .onDisappear(perform: save)
    }

    private var prompt: String { app == .terminal ? "Type a profile name" : "Type a theme name" }

    private func save() {
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if name != theme ?? "" { set(name) }
    }
}

// MARK: - Wallpaper

private struct LookWallpaper: View {
    let appearance: Appearance
    let path: String?
    let set: (String?) -> Void
    @State private var picking = false
    @State private var picture = Picture.loading

    enum Picture {
        case loading, missing
        case image(CGImage)
    }

    var body: some View {
        let name = AppModel.lookName(appearance)
        VStack(alignment: .leading, spacing: 8) {
            preview
                .frame(maxWidth: .infinity)
                .frame(height: 220)
                .clipShape(RoundedRectangle(cornerRadius: Edge.Radius.wallpaper, style: .continuous))
                .accessibilityElement()
                .accessibilityAddTraits(.isImage)
                .accessibilityLabel(path == nil ? "No \(name) wallpaper set" : "\(name) wallpaper")
                .overlay(alignment: .bottomLeading) {
                    Button { picking = true } label: { ActionLabel(path == nil ? "Choose wallpaper" : "Change wallpaper", symbol: "photo", size: 15) }
                        // Ink on both halves, as drawn.
                        .buttonStyle(PillButtonStyle(height: Edge.minHit, hugs: true))
                        .environment(\.colorScheme, .light)
                        .accessibilityLabel("\(path == nil ? "Choose" : "Change") the \(name) wallpaper")
                        .padding(12)
                }
            HStack(spacing: 4) {
                Text("Wallpaper")
                Spacer(minLength: 8)
                Text(path.map { ($0 as NSString).lastPathComponent } ?? "Not set")
                    .font(Edge.body(Edge.windowBody, .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                if path != nil { ClearButton(title: "the \(name) wallpaper") { set(nil) } }
            }
            if path != nil, case .missing = picture {
                Label("This picture cannot be opened, so Halflit leaves your wallpaper as it is.", systemImage: "exclamationmark.triangle")
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .task(id: path) {
            guard let path else { return }
            picture = .loading
            let image = await Task.detached { Self.thumbnail(path) }.value
            if !Task.isCancelled { picture = image.map(Picture.image) ?? .missing }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.image]) { result in
            if case .success(let url) = result { set(url.path) }
        }
    }

    @ViewBuilder private var preview: some View {
        if path != nil, case .image(let image) = picture {
            GeometryReader { geo in
                Image(decorative: image, scale: 1)
                    .resizable()
                    .scaledToFill()
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
            }
        } else {
            LookLandscape(appearance: appearance)
        }
    }

    /// The picture at preview size, or nil when it cannot be read.
    nonisolated static func thumbnail(_ path: String) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1_600
        ] as CFDictionary)
    }
}

/// The design's mountains, under a sun or a moon, until the look has a wallpaper.
struct LookLandscape: View {
    let appearance: Appearance

    private static let ranges: [[(CGFloat, CGFloat)]] = [
        [(0, 140), (90, 92), (170, 132), (268, 70), (360, 128), (430, 100), (480, 124)],
        [(0, 172), (120, 130), (230, 168), (340, 126), (480, 170)],
        [(0, 204), (150, 170), (300, 200), (480, 168)]
    ]

    var body: some View {
        let colors = Edge.landscape(appearance)
        Canvas { context, size in
            // Drawn on 480 by 220, scaled to cover.
            let scale = max(size.width / 480, size.height / 220)
            context.translateBy(x: (size.width - 480 * scale) / 2, y: (size.height - 220 * scale) / 2)
            context.scaleBy(x: scale, y: scale)
            context.fill(Path(CGRect(x: 0, y: 0, width: 480, height: 220)), with: .color(colors[0]))
            let x: CGFloat = appearance == .light ? 372 : 108
            context.fill(Path(ellipseIn: CGRect(x: x - 38, y: 14, width: 76, height: 76)), with: .color(colors[1]))
            for (range, color) in zip(Self.ranges, colors.dropFirst(2)) {
                var path = Path()
                path.addLines(range.map { CGPoint(x: $0.0, y: $0.1) } + [CGPoint(x: 480, y: 220), CGPoint(x: 0, y: 220)])
                path.closeSubpath()
                context.fill(path, with: .color(color))
            }
        }
        .accessibilityHidden(true)
    }
}

/// A 24 pt section title.
struct EdgeSectionTitle: View {
    let title: String

    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title)
            .font(Edge.display(Edge.sectionTitle))
            .tracking(Edge.displayTracking(Edge.sectionTitle, em: -0.02))
            .accessibilityAddTraits(.isHeader)
    }
}
