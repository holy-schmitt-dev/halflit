import HalflitHooks
import SchedulerCore
import SwiftUI

/// The popover's content (docs/DESIGN.md "One loud thing"): the next switch is the headline, everything
/// else is quiet. It is opened often, so it barely animates.
struct SchedulePopover: View {
    let status: PopoverStatus
    let strip: DayStripModel
    let notices: [String]
    let quickScenes: [QuickScene]
    let setPaused: (Bool) -> Void
    let pick: (QuickScene) -> Void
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

            ForEach(notices, id: \.self) { notice in
                Label(notice, systemImage: "exclamationmark.triangle")
                    .quietText()
                    .accessibilityLabel("Notice: \(notice)")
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
