import HalflitHooks
import SchedulerCore
import SwiftUI

/// The popover's content (docs/DESIGN.md "One loud thing"): a quiet "Dark now" line, the next switch as
/// the headline, today's strip, then the controls. It is opened often, so it barely animates.
struct SchedulePopover: View {
    /// "Dark now · Paused until 8:30 PM".
    let nowLine: String
    /// The SF Symbol for the current appearance.
    let symbol: String
    /// "Light at 7:02 AM, sunrise".
    let nextHeadline: String
    /// "Tomorrow, in 11 hours".
    let nextDetail: String?
    let isPaused: Bool
    let strip: DayStripModel
    let notices: [Notice]
    let outcome: ActionOutcome?
    /// No rules yet: the first-run setup takes the headline's place.
    let showsFirstRun: Bool
    let appearanceMode: AppearanceMode
    /// Quick scenes besides Light and Dark.
    let otherScenes: [QuickScene]
    let setAppearance: (AppearanceMode) -> Void
    let pause: (PauseChoice) -> Void
    let resume: () -> Void
    let pick: (QuickScene) -> Void
    let setUpSchedule: () -> Void
    let fix: (SettingsFix) -> Void
    let openSchedule: () -> Void
    let quit: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.m) {
            header

            if let outcome { OutcomeView(outcome: outcome, openSettings: fix) }

            ForEach(notices, id: \.self) { notice in
                NoticeView(notice: notice, isBanner: true, openSettings: fix)
            }

            controls

            Divider()

            footer
        }
        .font(Theme.body)
        .padding(Theme.Space.l)
        .frame(width: Theme.popoverWidth, alignment: .leading)
        .background {
            // Command-Q quits while the popover has focus. The visible Quit is in the overflow menu.
            Button("Quit Halflit", action: quit)
                .keyboardShortcut("q")
                .opacity(0)
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
        }
    }

    // MARK: Header: now, the one loud thing, today

    private var header: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            Label {
                Text(nowLine).monospacedDigit()
            } icon: {
                Image(systemName: symbol)
            }
            .font(Theme.label)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(nowLine)

            if showsFirstRun {
                FirstRunCard(setUp: setUpSchedule, isEmbedded: true)
            } else {
                VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                    Text(nextHeadline)
                        .font(Theme.headline)
                        .monospacedDigit()
                        .fixedSize(horizontal: false, vertical: true)
                    if let nextDetail {
                        Text(nextDetail).quietText().monospacedDigit()
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Next switch: \(nextHeadline)" + (nextDetail.map { ". \($0)" } ?? ""))
                .accessibilityAddTraits(.isHeader)
            }

            MiniDayStrip(strip: strip)
                .padding(.top, Theme.Space.xs)
        }
        .padding(Theme.Space.l)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(.ink, radius: Theme.Radius.pane, tint: strip.sky(at: strip.nowFraction))
        .animation(Theme.quietMotion(reduceMotion: reduceMotion), value: nextHeadline)
        .animation(Theme.quietMotion(reduceMotion: reduceMotion), value: nowLine)
    }

    // MARK: Controls

    private var controls: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            Picker("Appearance", selection: Binding(get: { appearanceMode }, set: { setAppearance($0) })) {
                ForEach(AppearanceMode.allCases) { mode in
                    Text(mode.title)
                        .tag(mode)
                        .help(mode.help)
                        .accessibilityHint(mode.help)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityLabel("Appearance")
            .accessibilityHint("Light and Dark switch now and stay until the next switch. Auto follows the schedule.")

            if !otherScenes.isEmpty {
                GlassEffectContainer(spacing: Theme.Space.s) {
                    HStack(spacing: Theme.Space.s) {
                        ForEach(otherScenes) { quick in
                            Button(quick.name) { pick(quick) }
                                .buttonStyle(.glass)
                                .accessibilityLabel("Switch to \(quick.name) now")
                                .accessibilityHint("Keeps it until the schedule's next switch.")
                        }
                    }
                }
            }

            HStack(spacing: Theme.Space.s) {
                Label(isPaused ? "Schedule paused" : "Schedule on",
                      systemImage: isPaused ? "pause.circle" : "clock")
                    .quietText()
                Spacer()
                if isPaused {
                    Button("Resume", action: resume)
                        .buttonStyle(.glass)
                        .accessibilityLabel("Resume the schedule")
                        .accessibilityHint("Applies what the schedule wants now.")
                } else {
                    Menu {
                        ForEach(PauseChoice.allCases) { choice in
                            Button(choice.title) { pause(choice) }
                        }
                    } label: {
                        Label("Pause", systemImage: "pause")
                    }
                    .menuStyle(.button)
                    .buttonStyle(.glass)
                    .fixedSize()
                    .accessibilityLabel("Pause the schedule")
                    .accessibilityHint("Choose how long. While paused, Halflit does not switch anything.")
                }
            }
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: Theme.Space.s) {
            Button("Open Schedule…", action: openSchedule)
                .buttonStyle(.glass)
                .keyboardShortcut(",")
                .accessibilityLabel("Open Schedule window")
            Spacer()
            Menu {
                Button("Open Schedule…", action: openSchedule)
                Divider()
                Button("Quit Halflit", action: quit)
                    .keyboardShortcut("q")
            } label: {
                Image(systemName: "ellipsis")
                    .accessibilityHidden(true)
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(.glass)
            .fixedSize()
            .help("More")
            .accessibilityLabel("More")
            .accessibilityHint("Open Schedule or quit Halflit.")
        }
    }
}

/// A notice that wraps to as many lines as it needs, never truncated. One with a fix, or one that
/// reports a failed action, is a banner with a button for the fix.
struct NoticeView: View {
    let notice: Notice
    var isBanner: Bool?
    let openSettings: (SettingsFix) -> Void

    var body: some View {
        let content = VStack(alignment: .leading, spacing: Theme.Space.s) {
            Label {
                Text(notice.text)
                    .lineLimit(nil)
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: notice.fix == .location ? "location" : "exclamationmark.triangle")
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Notice: \(notice.text)")
            if let fix = notice.fix {
                Button(fix.buttonTitle) { openSettings(fix) }
                    .buttonStyle(.glass)
                    .accessibilityLabel(fix.buttonTitle)
                    .accessibilityHint(fix.hint)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        if isBanner ?? (notice.fix != nil) {
            content
                .padding(Theme.Space.m)
                .glassSurface(.pane, radius: Theme.Radius.row)
        } else {
            content.quietText()
        }
    }
}

/// What the last pause, resume, scene pick or schedule setup did: a short confirmation, or a banner
/// for each part that did not apply, with its reason.
struct OutcomeView: View {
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
                .quietText()
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Done: \(outcome.done)")
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(outcome.problems, id: \.self) { problem in
                        NoticeView(notice: problem, isBanner: true, openSettings: openSettings)
                    }
                }
            }
        }
        .onAppear { announce() }
        .onChange(of: outcome) { announce() }
    }

    /// VoiceOver reads the outcome, since the button that caused it keeps focus.
    private func announce() {
        let text = outcome.succeeded ? outcome.done : outcome.problems.map(\.text).joined(separator: " ")
        AccessibilityNotification.Announcement(text).post()
    }
}

/// The first-run card: one tap adds Light at sunrise and Dark at sunset, every day.
/// In the popover it sits inside the header card, so it has no surface of its own.
struct FirstRunCard: View {
    let setUp: () -> Void
    var isEmbedded = false

    var body: some View {
        let content = VStack(alignment: .leading, spacing: Theme.Space.s) {
            Text("Set up your schedule")
                .font(isEmbedded ? Theme.headline : Theme.label)
                .accessibilityAddTraits(.isHeader)
            Text("Nothing changes until your schedule has a rule. One tap adds two that run every day.")
                .quietText()
                .fixedSize(horizontal: false, vertical: true)
            Button("Light at sunrise, Dark at sunset", action: setUp)
                .buttonStyle(.glassProminent)
                .accessibilityLabel("Add a Light at sunrise rule and a Dark at sunset rule")
                .accessibilityHint("Runs every day and switches to the right one now.")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        if isEmbedded {
            content
        } else {
            content
                .padding(Theme.Space.l)
                .glassSurface(.pane, radius: Theme.Radius.pane)
        }
    }
}

/// The menu bar symbol: sun.horizon or moon, replaced with the system's blur crossfade (nothing with
/// Reduce Motion), plus a small badge when the schedule is paused or a switch is held.
struct MenuBarGlyph: View {
    let glyph: MenuGlyph
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 1) {
            Image(systemName: glyph.symbol)
                .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
            if let badge = glyph.badge {
                Image(systemName: badge)
                    .imageScale(.small)
            }
        }
        .animation(Theme.motion(reduceMotion: reduceMotion), value: glyph)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(glyph.accessibilityLabel)
    }
}
