import HalflitHooks
import PlatformKit
import SchedulerCore
import SwiftUI

/// The menu bar popover in the "edge is the control" design (docs/design/Main.dc.html and
/// States.dc.html): 360 pt wide, flat token colors, the countdown, the day field with draggable
/// edges, the phase buttons and the split footer. First run and held switches use their own layouts.
struct EdgePopover: View {
    let model: AppModel
    let openSchedule: () -> Void
    let quit: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme
    /// The edge being dragged. The field and the countdown preview it; the rule is saved on release.
    @State private var drag: EdgeDrag?

    private var layout: PopoverLayout {
        PopoverHeadline.layout(hasRules: model.hasRules, isHeld: model.heldSwitch != nil)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            switch layout {
            case .firstRun: firstRun
            case .held: held
            case .main: main
            }
            messages
            extras
        }
        .font(Edge.body())
        .foregroundStyle(Edge.text)
        .frame(width: Edge.popoverWidth, alignment: .leading)
        // Text can grow while the window is open. Without this the rows overlap instead of the window growing.
        .fixedSize(horizontal: false, vertical: true)
        .background(Edge.background)
        .animation(Edge.motion(reduceMotion: reduceMotion), value: layout)
        .onDisappear { drag = nil }
        .background {
            // Command-Q quits while the popover has focus. The visible Quit is in the row below.
            Button("Quit Halflit", action: quit)
                .keyboardShortcut("q")
                .opacity(0)
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
        }
    }

    // MARK: Main (Main.dc.html; after dark it is the same layout in the dark appearance)

    private var main: some View {
        VStack(alignment: .leading, spacing: 0) {
            headlineBlock(model.popoverHeadline(previewing: drag), bigSize: Edge.popoverCountdown, bigLine: 80, topPadding: 24)
            dayField
            PhaseButtons(selection: model.appearanceMode) { model.setAppearanceMode($0) }
                .padding(.horizontal, 24)
                .padding(.top, 24)
                .padding(.bottom, 20)
            footer
        }
    }

    /// Fits beside its icon in half the 360 pt footer; "Pause until next switch" does not.
    static let pauseLabel = "Pause till next switch"

    /// A footer label with a leading SF Symbol, hidden from VoiceOver so only the words are read.
    static func footerLabel(_ title: String, symbol: String) -> some View {
        ActionLabel(title, symbol: symbol)
    }

    private var footer: some View {
        let paused = model.status().isPaused
        return HStack(spacing: 0) {
            Group {
                if paused {
                    Button { model.setPaused(false) } label: { Self.footerLabel("Resume", symbol: "play.circle") }
                        .buttonStyle(FooterButtonStyle(filled: true))
                        .accessibilityLabel("Resume the schedule")
                        .accessibilityHint("Applies what the schedule wants now.")
                } else {
                    pauseMenu(label: Self.pauseLabel, primary: .untilNextSwitch)
                }
            }
            .overlay(alignment: .trailing) { Rectangle().fill(divider).frame(width: 1) }
            Button(action: openSchedule) { Self.footerLabel("Open schedule", symbol: "calendar") }
                .buttonStyle(FooterButtonStyle(filled: false))
                .keyboardShortcut(",")
                .accessibilityLabel("Open Schedule window")
        }
        .overlay(alignment: .top) { Rectangle().fill(divider).frame(height: 1) }
    }

    /// "Pause until next" pauses until the next switch on click; the other lengths are in its menu.
    private func pauseMenu(label: String, primary: PauseChoice) -> some View {
        Menu {
            ForEach(PauseChoice.allCases) { choice in
                Button(choice.title) { model.pause(choice: choice) }
            }
        } label: {
            Self.footerLabel(label, symbol: "pause.circle")
        } primaryAction: {
            model.pause(choice: primary)
        }
        .menuStyle(.button)
        .buttonStyle(FooterButtonStyle(filled: false))
        .menuIndicator(.hidden)
        .accessibilityLabel("Pause the schedule")
        .accessibilityHint("Pauses until the next switch. Open the menu to choose another length.")
    }

    // MARK: First run (States.dc.html)

    private var firstRun: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Welcome to Halflit")
                    .font(Edge.body(14, .medium))
                    .foregroundStyle(secondary)
                Text("Split your day")
                    .font(Edge.display(42))
                    .tracking(Edge.displayTracking(42))
                    .padding(.top, 2)
                    .accessibilityAddTraits(.isHeader)
                Text("Nothing changes until your schedule has a rule. One tap adds two that run every day.")
                    .padding(.top, 6)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(EdgeInsets(top: 24, leading: 24, bottom: 20, trailing: 24))

            DayField(layout: model.dayField(), nightColor: Edge.nightField, isFirstRun: true)

            VStack(spacing: 8) {
                Button { model.addStarterRules() } label: { ActionLabel("Light at sunrise, dark at sunset", symbol: "sunrise") }
                    .buttonStyle(PillButtonStyle())
                    .accessibilityLabel("Add a Light at sunrise rule and a Dark at sunset rule")
                    .accessibilityHint("Runs every day and switches to the right one now.")
                Button(action: openSchedule) { ActionLabel("Make my own", symbol: "slider.horizontal.3") }
                    .buttonStyle(PlainEdgeButtonStyle())
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel("Make my own schedule")
                    .accessibilityHint("Opens the Schedule window.")
            }
            .padding(EdgeInsets(top: 20, leading: 24, bottom: 24, trailing: 24))
        }
    }

    // MARK: Held (States.dc.html)

    private var held: some View {
        let field = model.dayField(previewing: drag)
        let target = model.runner.lastStep?.state.scene.appearance
        let due = target == .light ? field.light?.fraction : field.dark?.fraction
        return VStack(alignment: .leading, spacing: 0) {
            headlineBlock(model.popoverHeadline, bigSize: 60, bigLine: 64, topPadding: 24)
            DayField(layout: field, nightColor: Edge.nightField, heldDue: due,
                     drag: preview, move: finishDrag, nudge: { model.nudgeEdge($0, byMinutes: $1) })
            VStack(spacing: 8) {
                Button { model.applyHeldAnyway() } label: { ActionLabel(model.heldActionTitle, symbol: model.heldActionSymbol) }
                    .buttonStyle(PillButtonStyle())
                    .accessibilityHint("Applies the held switch now, even though the interruption continues.")
                if model.status().isPaused {
                    Button { model.setPaused(false) } label: { Self.footerLabel("Resume", symbol: "play.circle") }.buttonStyle(PlainEdgeButtonStyle())
                } else {
                    pauseMenu(label: Self.pauseLabel, primary: .untilNextSwitch)
                }
            }
            .padding(EdgeInsets(top: 20, leading: 24, bottom: 24, trailing: 24))
        }
    }

    // MARK: Shared pieces

    private func headlineBlock(_ headline: PopoverHeadline, bigSize: CGFloat, bigLine: CGFloat,
                               topPadding: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(headline.kicker)
                .font(Edge.body(14, .medium))
                .foregroundStyle(secondary)
            // The trailing spaces keep negative tracking from clipping the last glyph's right edge.
            // No .monospacedDigit() here: with tracking it overlaps the letters of word headlines like "Dark".
            Text(headline.big + "  ")
                .font(Edge.display(headline.bigIsCountdown ? bigSize : min(bigSize, 60)))
                .tracking(headline.bigIsCountdown ? Edge.numeralTracking(bigSize)
                    : Edge.displayTracking(bigSize, em: bigSize >= 76 ? -0.055 : -0.05))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(minHeight: bigLine, alignment: .leading)
            if let detail = headline.detail {
                Text(detail)
                    .monospacedDigit()
                    .padding(.top, 6)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(EdgeInsets(top: topPadding, leading: 24, bottom: 20, trailing: 24))
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([headline.kicker, headline.big, headline.detail].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(.isHeader)
    }

    private var dayField: some View {
        DayField(layout: model.dayField(previewing: drag), drag: preview, move: finishDrag,
                 nudge: { model.nudgeEdge($0, byMinutes: $1) })
    }

    private func preview(_ edge: FieldEdge, _ fraction: Double) { drag = EdgeDrag(id: edge.id, fraction: fraction) }

    private func finishDrag(_ edge: FieldEdge, _ fraction: Double) {
        model.moveEdge(edge, to: fraction)
        drag = nil
    }

    /// Notices, action outcomes and errors, which the design does not draw.
    @ViewBuilder private var messages: some View {
        let outcome = model.outcome
        let notices = model.notices
        let permission = model.appearancePermission
        if outcome != nil || !notices.isEmpty || permission != nil {
            VStack(alignment: .leading, spacing: 8) {
                if let permission {
                    AppearancePermissionCard(state: permission, allow: { model.allowAppearanceManagement() },
                                             notNow: { model.dismissAppearancePermission() },
                                             openSettings: { model.perform(.appearance) })
                }
                if let outcome { EdgeOutcomeView(outcome: outcome, openSettings: { model.perform($0) }) }
                ForEach(notices, id: \.self) { notice in
                    EdgeNoticeView(notice: notice, openSettings: { model.perform($0) })
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .top) { Rectangle().fill(divider).frame(height: 1) }
        }
    }

    /// Quick scenes other than Light and Dark, and Quit.
    private var extras: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !model.otherQuickScenes.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 20) {
                        ForEach(model.otherQuickScenes) { quick in
                            Button(quick.name) { model.pick(quick) }
                                .buttonStyle(PlainEdgeButtonStyle())
                                .accessibilityLabel("Switch to \(quick.name) now")
                                .accessibilityHint("Keeps it until the schedule's next switch.")
                        }
                    }
                    .padding(.horizontal, 24)
                }
            }
            HStack {
                Spacer()
                Button(action: quit) { Self.footerLabel("Quit", symbol: "power") }
                    .buttonStyle(PlainEdgeButtonStyle())
                    .accessibilityLabel("Quit Halflit")
            }
            .padding(.horizontal, 24)
        }
        .overlay(alignment: .top) { Rectangle().fill(divider).frame(height: 1) }
    }

    private var secondary: Color { Edge.secondaryText(contrast: contrast, scheme: scheme) }
    private var divider: Color { Edge.divider(contrast: contrast, scheme: scheme) }
}

/// A footer half: 56 pt tall, semibold, filled with ink when it is the "Resume" state.
struct FooterButtonStyle: ButtonStyle {
    let filled: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Edge.body(14, .semibold))
            .foregroundStyle(filled ? Edge.background : Edge.text)
            .frame(maxWidth: .infinity, minHeight: 56)
            .background(filled ? Edge.text : Color.clear)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.75 : 1)
            .modifier(KeyboardFocusRing(radius: 6))
    }
}

/// A card in the edge style: flat, outlined with the divider color, 16 pt padding.
struct EdgeCard<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 12) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Edge.divider(contrast: contrast, scheme: scheme), lineWidth: contrast == .increased ? 2 : 1)
            }
    }
}

/// A small text link under a card's buttons, still a 44 pt hit area.
struct EdgeLinkButtonStyle: ButtonStyle {
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Edge.body(13, .medium))
            .foregroundStyle(Edge.secondaryText(contrast: contrast, scheme: scheme))
            .underline()
            .frame(minHeight: Edge.minHit)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.7 : 1)
            .modifier(KeyboardFocusRing(radius: 6))
    }
}

/// "Let Halflit manage Appearance?": asks permission to turn off macOS Auto, then confirms with a
/// green check once Auto reads back as off.
struct AppearancePermissionCard: View {
    let state: AppModel.AppearancePermission
    let allow: () -> Void
    let notNow: () -> Void
    let openSettings: () -> Void
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        EdgeCard {
            switch state {
            case .allowed:
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 22))
                        .foregroundStyle(Color.green)
                        .accessibilityHidden(true)
                    Text("Halflit is managing Appearance")
                        .font(Edge.body(15, .semibold))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Halflit is managing Appearance")
                .frame(minHeight: Edge.minHit)
            case .ask, .failed:
                Text("Let Halflit manage Appearance?")
                    .font(Edge.body(15, .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text(SceneApplier.macOSAutoReason)
                    .font(Edge.body(14))
                    .foregroundStyle(Edge.secondaryText(contrast: contrast, scheme: scheme))
                    .fixedSize(horizontal: false, vertical: true)
                if case .failed(let why) = state {
                    Label {
                        Text(why).fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle")
                    }
                    .font(Edge.body(13, .medium))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Error: \(why)")
                }
                HStack(spacing: 20) {
                    Button(action: allow) { ActionLabel(isFailed ? "Try again" : "Allow", symbol: isFailed ? "arrow.clockwise" : "checkmark") }
                        .buttonStyle(PillButtonStyle(height: 44, hugs: true))
                        .accessibilityHint("Turns off macOS Auto so Halflit can switch Light and Dark.")
                    Button("Not now", action: notNow)
                        .buttonStyle(PlainEdgeButtonStyle())
                        .accessibilityHint("Hides this until Halflit quits. macOS Auto stays on.")
                }
                Button("Open Appearance Settings", action: openSettings)
                    .buttonStyle(EdgeLinkButtonStyle())
                    .accessibilityHint("Opens System Settings.")
            }
        }
        .onAppear { announce() }
        .onChange(of: state) { announce() }
    }

    private var isFailed: Bool {
        if case .failed = state { return true }
        return false
    }

    private func announce() {
        switch state {
        case .allowed:
            AccessibilityNotification.Announcement("Halflit is managing Appearance").post()
        case .failed(let why):
            AccessibilityNotification.Announcement(why).post()
        case .ask:
            break
        }
    }
}

/// A notice in the new style. Notices with an action are cards with a real button.
struct EdgeNoticeView: View {
    let notice: Notice
    let openSettings: (SettingsFix) -> Void
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if notice.fix == .location {
            EdgeCard {
                Label {
                    Text("Location is approximate").font(Edge.body(15, .semibold))
                } icon: {
                    Image(systemName: "location")
                }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
                Text(locationBody)
                    .font(Edge.body(14))
                    .foregroundStyle(Edge.secondaryText(contrast: contrast, scheme: scheme))
                    .fixedSize(horizontal: false, vertical: true)
                Button { openSettings(.location) } label: { ActionLabel("Use precise location", symbol: "location") }
                    .buttonStyle(PillButtonStyle(height: 44, hugs: true))
                    .accessibilityHint(SettingsFix.location.hint)
            }
        } else if let fix = notice.fix {
            EdgeCard {
                Label {
                    Text(notice.text).fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "exclamationmark.triangle")
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Notice: \(notice.text)")
                Button { openSettings(fix) } label: { ActionLabel(fix.buttonTitle, symbol: fix.symbol) }
                    .buttonStyle(PillButtonStyle(height: 44, hugs: true))
                    .accessibilityLabel(fix.buttonTitle)
                    .accessibilityHint(fix.hint)
            }
            .font(Edge.body())
        } else {
            Label {
                Text(notice.text).fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "exclamationmark.triangle")
            }
            .font(Edge.body())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Notice: \(notice.text)")
        }
    }

    private var locationBody: String {
        notice.text.hasPrefix("Location is approximate")
            ? "Sunrise and sunset come from your time zone. Precise location makes them accurate."
            : notice.text
    }
}

/// The last action's outcome in the new style.
struct EdgeOutcomeView: View {
    let outcome: ActionOutcome
    let openSettings: (SettingsFix) -> Void

    var body: some View {
        Group {
            if outcome.succeeded {
                Label {
                    Text(outcome.done).fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: "checkmark.circle")
                }
                .font(Edge.body())
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Done: \(outcome.done)")
            } else if outcome.problems.contains(where: { !$0.asksAppearancePermission }) {
                VStack(alignment: .leading, spacing: 8) {
                    // The macOS Auto problem is the permission card, shown above.
                    ForEach(outcome.problems.filter { !$0.asksAppearancePermission }, id: \.self) { problem in
                        EdgeNoticeView(notice: problem, openSettings: openSettings)
                    }
                }
            }
        }
        .onAppear { announce() }
        .onChange(of: outcome) { announce() }
    }

    private func announce() {
        let text = outcome.succeeded ? outcome.done
            : outcome.problems.map { $0.asksAppearancePermission ? "Let Halflit manage Appearance?" : $0.text }.joined(separator: " ")
        AccessibilityNotification.Announcement(text).post()
    }
}
