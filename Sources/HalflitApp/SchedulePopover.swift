import HalflitHooks
import SchedulerCore
import SwiftUI

/// The popover's content (docs/DESIGN.md "One loud thing"): the next switch is the headline, everything
/// else is quiet. It is opened often, so it barely animates.
struct SchedulePopover: View {
    let status: PopoverStatus
    let strip: DayStripModel
    let notices: [Notice]
    let outcome: ActionOutcome?
    /// No rules yet: offer the starter schedule.
    let showsFirstRun: Bool
    let quickScenes: [QuickScene]
    let setPaused: (Bool) -> Void
    let pick: (QuickScene) -> Void
    let setUpSchedule: () -> Void
    let openSettings: (SettingsFix) -> Void
    let openSchedule: () -> Void
    let quit: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let sky = strip.sky(at: strip.nowFraction)
        VStack(alignment: .leading, spacing: 12) {
            // The one loud thing.
            VStack(alignment: .leading, spacing: 6) {
                Text(status.next)
                    .font(Theme.headline)
                    .monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel("Next switch: \(status.next)")
                    .accessibilityAddTraits(.isHeader)
                MiniDayStrip(strip: strip)
                HStack(spacing: 6) {
                    Text(status.current)
                        .accessibilityLabel("Current scene: \(status.current)")
                    if let hold = status.hold {
                        Text("·").accessibilityHidden(true)
                        Text(hold).accessibilityLabel("Status: \(hold)")
                    }
                }
                .quietText()
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassSurface(.ink, radius: Theme.Radius.pane, tint: sky)
            .animation(Theme.quietMotion(reduceMotion: reduceMotion), value: status)

            if showsFirstRun { FirstRunCard(setUp: setUpSchedule) }

            if let outcome { OutcomeView(outcome: outcome, openSettings: openSettings) }

            ForEach(notices, id: \.self) { notice in
                NoticeView(notice: notice, openSettings: openSettings)
            }

            Toggle("Pause schedule", isOn: Binding(get: { status.isPaused }, set: { setPaused($0) }))
                .toggleStyle(.switch)
                .tint(Theme.accent)
                .font(Theme.body)
                .accessibilityHint("While paused, Halflit does not switch anything.")

            if !quickScenes.isEmpty {
                GlassEffectContainer(spacing: 8) {
                    HStack(spacing: 8) {
                        ForEach(quickScenes) { quick in
                            Button(quick.name) { pick(quick) }
                                .buttonStyle(.glass)
                                .accessibilityLabel("Switch to \(quick.name) now")
                                .accessibilityHint("Keeps it until the schedule's next switch.")
                        }
                    }
                }
            }

            HStack {
                Button("Open Schedule…", action: openSchedule)
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(",")
                    .accessibilityLabel("Open Schedule window")
                Spacer()
                Button("Quit", action: quit)
                    .buttonStyle(.glass)
                    .keyboardShortcut("q")
                    .accessibilityLabel("Quit Halflit")
            }
        }
        .font(Theme.body)
        .padding(14)
        .frame(width: 320, alignment: .leading)
    }
}

/// A notice that wraps to as many lines as it needs. One with a fix, or one that reports a failed
/// action, is a banner with a button that opens the System Settings pane that fixes it.
struct NoticeView: View {
    let notice: Notice
    var isBanner: Bool?
    let openSettings: (SettingsFix) -> Void

    var body: some View {
        let content = VStack(alignment: .leading, spacing: 8) {
            Label {
                Text(notice.text).fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "exclamationmark.triangle")
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Notice: \(notice.text)")
            if let fix = notice.fix {
                Button(fix.buttonTitle) { openSettings(fix) }
                    .buttonStyle(.glass)
                    .accessibilityLabel(fix.buttonTitle)
                    .accessibilityHint("Opens System Settings.")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        if isBanner ?? (notice.fix != nil) {
            content
                .padding(10)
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
struct FirstRunCard: View {
    let setUp: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Set up your schedule")
                .font(.system(size: 13, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            Text("Halflit does not change anything until your schedule has a rule. This adds two rules that run every day and switches to the right one now.")
                .quietText()
                .fixedSize(horizontal: false, vertical: true)
            Button("Light at sunrise, Dark at sunset", action: setUp)
                .buttonStyle(.glassProminent)
                .accessibilityLabel("Add a Light at sunrise rule and a Dark at sunset rule")
                .accessibilityHint("Runs every day and switches to the right one now.")
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(.pane, radius: Theme.Radius.row)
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
