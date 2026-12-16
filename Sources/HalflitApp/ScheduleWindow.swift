import AppKit
import HalflitHooks
import SchedulerCore
import SwiftUI

/// The Schedule window (docs/SPEC.md 4.1): a row of section names beside the window buttons, and one
/// section below it. Schedule uses the design in docs/DESIGN.md; the other sections still show their
/// older panes until their own redesign.
struct ScheduleWindow: View {
    static let id = "schedule"

    enum Section: String, CaseIterable, Identifiable {
        case schedule = "Schedule"
        case looks = "Looks"
        case hold = "Hold"
        case settings = "Settings"

        var id: String { rawValue }
    }

    let model: AppModel
    @State var section = Section.schedule
    @FocusState private var focused: Section?
    @Environment(\.edgeColors) private var colors

    /// Two columns of rules and editor need this much.
    private static let wideWidth: CGFloat = 980

    var body: some View {
        GeometryReader { geo in
            VStack(alignment: .leading, spacing: 0) {
                navigation(titleBar: geo.safeAreaInsets.top)
                TimelineView(.everyMinute) { _ in
                    ScrollView {
                        if section == .schedule {
                            EdgeScheduleSection(model: model, isWide: geo.size.width >= Self.wideWidth)
                        } else {
                            older
                        }
                    }
                }
            }
            .ignoresSafeArea(edges: .top)
        }
        .font(Edge.body(Edge.windowBody))
        .foregroundStyle(Edge.text)
        .background(Edge.background)
        .frame(minWidth: 720, minHeight: 520)
        .onAppear { model.scheduleWindowOpened() }
        .onDisappear {
            model.clearOutcome()
            model.scheduleWindowClosed()
        }
    }

    /// The section names, level with the window buttons when they sit in a title bar.
    private func navigation(titleBar: CGFloat) -> some View {
        HStack(spacing: 28) {
            ForEach(Section.allCases) { item in
                let on = item == section
                Button { section = item } label: {
                    Text(item.rawValue)
                        .font(Edge.body(Edge.windowBody, on ? .semibold : .medium))
                        .foregroundStyle(on ? colors.accent : Edge.text)
                        .frame(height: max(titleBar, 28))
                        .frame(minHeight: Edge.minHit, alignment: .top)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focused($focused, equals: item)
                .focusEffectDisabled()
                .edgeFocusRing(focused == item)
                .accessibilityAddTraits(on ? [.isSelected] : [])
            }
            Spacer(minLength: 0)
        }
        // Clear of the window buttons.
        .padding(.leading, 96)
        .background { Color.clear.contentShape(Rectangle()).gesture(WindowDragGesture()) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Sections")
    }

    @ViewBuilder private var older: some View {
        let strip = model.dayStrip()
        let sky = strip.sky(at: strip.nowFraction)
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            Text(section.rawValue)
                .font(Edge.display(Edge.windowTitle))
                .tracking(Edge.displayTracking(Edge.windowTitle))
                .accessibilityAddTraits(.isHeader)
            switch section {
            case .schedule: EmptyView()
            case .looks:
                ScenesSection(model: model, sky: sky)
                DevThemesSection(model: model, sky: sky)
            case .hold:
                AutomationSection(model: model, sky: sky)
            case .settings:
                LocationPane(model: model, sky: sky)
                FeaturesSection(model: model, sky: sky)
                GeneralSection(model: model, sky: sky)
                PrivacySection(sky: sky)
            }
        }
        .font(Theme.body)
        .padding(EdgeInsets(top: 12, leading: 32, bottom: 32, trailing: 32))
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A titled glass pane.
private struct Pane<Content: View>: View {
    let title: String?
    let sky: SRGBColor?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            if let title {
                Text(title)
                    .font(Theme.label)
                    .accessibilityAddTraits(.isHeader)
            }
            content
        }
        .padding(Theme.Space.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(.pane, radius: Theme.Radius.pane, tint: sky)
    }
}

// MARK: - Location

private struct LocationPane: View {
    let model: AppModel
    let sky: SRGBColor?
    @State private var query = ""
    @State private var latitude = ""
    @State private var longitude = ""
    @State private var manualError: String?

    var body: some View {
        let status = model.locationStatus
        Pane(title: "Location", sky: sky) {
            HStack(alignment: .firstTextBaseline, spacing: Theme.Space.s) {
                Image(systemName: Self.symbol(status.kind))
                    .foregroundStyle(status.kind == .precise ? AnyShapeStyle(Theme.accent) : AnyShapeStyle(.secondary))
                    .accessibilityHidden(true)
                Text(status.text)
                    .monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                if status.offersPreciseLocation {
                    Button(SettingsFix.location.buttonTitle) { model.perform(.location) }
                        .buttonStyle(.glassProminent)
                        .accessibilityHint(SettingsFix.location.hint)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Location: \(status.text)")
            Text("Used on this Mac only, to calculate sunrise and sunset. Your location is never sent anywhere.")
                .quietText(Theme.caption)
            if model.config.schedule.location.useSystemLocation {
                Toggle("Use this Mac's location", isOn: Binding(
                    get: { model.config.schedule.location.useSystemLocation },
                    set: { model.setUseSystemLocation($0) }
                ))
                .tint(Theme.accent)
            }

            Divider()
            Text("Or pick a city or type coordinates")
                .font(Theme.label)
                .accessibilityAddTraits(.isHeader)
            TextField("City", text: $query, prompt: Text("Search cities"))
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel("Search cities")
            ForEach(Cities.search(query)) { city in
                Button("\(city.name), \(city.countryCode)") {
                    model.choose(city)
                    query = ""
                }
                .buttonStyle(.glass)
                .accessibilityLabel("Use \(city.name), \(city.countryCode)")
            }
            if let city = model.config.schedule.location.city {
                Button("Clear City (\(city.name))") { model.choose(nil) }
                    .buttonStyle(.glass)
                    .accessibilityLabel("Clear the city \(city.name)")
            }

            HStack {
                TextField("Latitude", text: $latitude, prompt: Text("Latitude"))
                    .accessibilityLabel("Latitude in degrees")
                TextField("Longitude", text: $longitude, prompt: Text("Longitude"))
                    .accessibilityLabel("Longitude in degrees")
                Button("Save") { saveManual() }
                    .buttonStyle(.glass)
                    .accessibilityLabel("Save latitude and longitude")
            }
            .textFieldStyle(.roundedBorder)
            .monospacedDigit()
            if let manualError { Text(manualError) }
            if model.config.schedule.location.manual != nil {
                Button("Clear Coordinates") { model.clearManual() }
                    .buttonStyle(.glass)
                    .accessibilityLabel("Clear the typed latitude and longitude")
            }
        }
    }

    static func symbol(_ kind: LocationStatus.Kind) -> String {
        switch kind {
        case .precise: "location.fill"
        case .approximate: "location"
        case .denied: "location.slash"
        case .none: "questionmark.circle"
        }
    }

    private func saveManual() {
        func number(_ text: String) -> Double? {
            Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "."))
        }
        guard let lat = number(latitude), let lon = number(longitude), model.setManual(latitude: lat, longitude: lon) else {
            manualError = "Enter a latitude from -90 to 90 and a longitude from -180 to 180."
            return
        }
        manualError = nil
    }
}

// MARK: - Scenes

private struct ScenesSection: View {
    let model: AppModel
    let sky: SRGBColor?

    var body: some View {
        Pane(title: "Quick scenes", sky: sky) {
            Text("Quick scenes appear in the menu bar popover. Picking one applies it now and keeps it until the schedule's next switch.")
                .quietText()
                .fixedSize(horizontal: false, vertical: true)
            if let outcome = model.outcome { OutcomeView(outcome: outcome) { model.perform($0) } }
            ForEach(model.config.quickScenes) { quick in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(quick.name).font(Theme.label)
                        Text(StatusText.summary(quick.scene)).quietText()
                    }
                    Spacer()
                    Button("Apply Now") { model.pick(quick) }
                        .buttonStyle(.glass)
                        .accessibilityLabel("Apply \(quick.name) now")
                }
                .padding(Theme.Space.m)
                .glassSurface(.pane, radius: Theme.Radius.row)
            }
        }
    }
}

// MARK: - Displays and features

private struct FeaturesSection: View {
    let model: AppModel
    let sky: SRGBColor?

    var body: some View {
        Pane(title: "Night Shift, True Tone and brightness", sky: sky) {
            Text("These use parts of macOS that Apple does not document, through a helper. Each one is checked before use and read back after every change. Turn one off and Halflit makes no call for it at all.")
                .quietText()
                .fixedSize(horizontal: false, vertical: true)
            ForEach(model.privateFeatures) { feature in
                let isOn = model.isPrivateFeatureOn(feature.key)
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(feature.name).font(Theme.label)
                        Label(isOn ? Self.describe(feature.state) : "Off",
                              systemImage: isOn ? Self.symbol(feature.state) : "circle")
                            .quietText()
                    }
                    Spacer()
                    if feature.offersSwitch(isOn: isOn) {
                        Toggle("On", isOn: Binding(get: { isOn }, set: { model.setPrivateFeature(feature.key, on: $0) }))
                            .toggleStyle(.switch)
                            .tint(Theme.accent)
                            .labelsHidden()
                            .accessibilityLabel("Use \(feature.name)")
                    }
                }
                .padding(Theme.Space.m)
                .glassSurface(.ink, radius: Theme.Radius.row)
                .accessibilityElement(children: .contain)
            }
            Button("Check Again") { model.checkPrivateFeatures() }
                .buttonStyle(.glass)
                .accessibilityLabel("Check Night Shift, True Tone and brightness again")
        }
        .onAppear { model.checkPrivateFeatures() }
    }

    static func describe(_ state: PrivateFeatureStatus.State) -> String {
        switch state {
        case .notChecked: "Not checked yet"
        case .available: "Available"
        case .untested: "Found, but not yet tested on this macOS version"
        case .unavailable(let reason): "Unavailable: \(reason)"
        case .degraded(let reason): "Stopped: \(reason)"
        }
    }

    static func symbol(_ state: PrivateFeatureStatus.State) -> String {
        switch state {
        case .notChecked: "circle.dashed"
        case .available: "checkmark.circle"
        case .untested: "questionmark.circle"
        case .unavailable: "minus.circle"
        case .degraded: "exclamationmark.triangle"
        }
    }
}

// MARK: - Dev themes

private struct DevThemesSection: View {
    let model: AppModel
    let sky: SRGBColor?

    var body: some View {
        let themed = model.config.schedule.rules.filter { $0.scene.devThemes != nil }
        Pane(title: "App themes in your rules", sky: sky) {
            Text("Rules can switch Terminal, iTerm2, VS Code, Cursor and Xcode themes. An app is changed only when a rule names a theme for it.")
                .quietText()
                .fixedSize(horizontal: false, vertical: true)
            if themed.isEmpty {
                Text("No rule sets an app theme.")
            }
            ForEach(themed) { rule in
                VStack(alignment: .leading, spacing: 2) {
                    Text(StatusText.describe(rule)).monospacedDigit()
                    Text(Self.themes(rule.scene.devThemes)).quietText()
                }
                .padding(Theme.Space.m)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassSurface(.pane, radius: Theme.Radius.row)
                .accessibilityElement(children: .combine)
            }
        }
    }

    static func themes(_ themes: DevThemes?) -> String {
        guard let themes else { return "" }
        let parts: [(String, String?)] = [("Terminal", themes.terminal), ("iTerm2", themes.iTerm2), ("VS Code", themes.vsCode),
                                          ("Cursor", themes.cursor), ("Xcode", themes.xcode)]
        return parts.compactMap { app, theme in theme.map { "\(app): \($0)" } }.joined(separator: ", ")
    }
}

// MARK: - Automation

private struct AutomationSection: View {
    let model: AppModel
    let sky: SRGBColor?

    var body: some View {
        Pane(title: "Don't interrupt", sky: sky) {
            Text("Hold a switch while one of these is on, and apply it when it ends.")
                .quietText()
            ForEach(GuardSignal.allCases, id: \.self) { signal in
                Toggle(signal.displayName, isOn: Binding(
                    get: { model.config.guardSettings.enabled.contains(signal) },
                    set: { model.setGuardSignal(signal, enabled: $0) }))
                    .tint(Theme.accent)
                    .accessibilityLabel("Hold switches for \(signal.displayName)")
            }
            Picker("Maximum hold", selection: Binding(
                get: { model.config.guardPolicy.maxDeferral },
                set: { model.setMaxHold($0) })) {
                ForEach(AppModel.maxHoldChoices(including: model.config.guardPolicy.maxDeferral), id: \.self) { seconds in
                    Text(AppModel.maxHoldName(seconds)).tag(seconds)
                }
            }
            .pickerStyle(.menu)
            .tint(Theme.accent)
            .monospacedDigit()
            .accessibilityHint("After this long, the switch applies even if one of these is still on.")
            Text("After the maximum hold, the switch applies even if one of these is still on.")
                .quietText()
                .fixedSize(horizontal: false, vertical: true)
        }
        Pane(title: "Changes you make by hand", sky: sky) {
            Toggle("Keep my change until the next switch", isOn: Binding(
                get: { model.config.detectsManualChanges },
                set: { model.setDetectsManualChanges($0) }))
                .tint(Theme.accent)
            Text("When you switch light or dark mode yourself, Halflit leaves it until the schedule's next switch.")
                .quietText()
        }
        Pane(title: "Shortcuts, links and the command line", sky: sky) {
            Text("Not in this build yet.")
                .quietText()
        }
    }
}

// MARK: - General

private struct GeneralSection: View {
    let model: AppModel
    let sky: SRGBColor?

    var body: some View {
        Pane(title: nil, sky: sky) {
            Toggle("Open at Login", isOn: Binding(get: { model.loginState.isOn }, set: { model.setLaunchAtLogin($0) }))
                .tint(Theme.accent)
                .accessibilityLabel("Open Halflit at login")
            if let message = model.loginState.message { Text(message) }
            ForEach(model.problemsToShow, id: \.self) { problem in
                Label(problem, systemImage: "exclamationmark.triangle").accessibilityLabel("Problem: \(problem)")
            }
        }
    }
}

// MARK: - Privacy

private struct PrivacySection: View {
    let sky: SRGBColor?

    var body: some View {
        Pane(title: nil, sky: sky) {
            Text("Halflit runs only on this Mac. It has no account, no analytics and makes no network requests.")
            Text("Your rules, scenes and location choices, and what Halflit needs after a restart, are kept in Halflit's folder in Application Support on this Mac.")
                .quietText()
                .fixedSize(horizontal: false, vertical: true)
            Text("Your location is used only to calculate sunrise and sunset, rounded to about 1 km, and never leaves this Mac.")
                .quietText()
                .fixedSize(horizontal: false, vertical: true)
            Text("Questions: help@holyschmittstudios.dev")
                .textSelection(.enabled)
        }
    }
}
