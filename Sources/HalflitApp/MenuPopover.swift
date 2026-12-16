import AppKit
import SchedulerCore
import SwiftUI

/// The menu bar popover (docs/SPEC.md 4.1): connects the model to `SchedulePopover`.
struct MenuPopover: View {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        TimelineView(.everyMinute) { _ in
            let next = model.nextSwitch
            SchedulePopover(
                nowLine: model.nowLine,
                symbol: model.currentAppearance == .dark ? "moon" : "sun.horizon",
                nextHeadline: next.headline,
                nextDetail: next.detail,
                isPaused: model.status().isPaused,
                strip: model.dayStrip(),
                notices: model.notices,
                outcome: model.outcome,
                showsFirstRun: !model.hasRules,
                appearanceMode: model.appearanceMode,
                otherScenes: model.otherQuickScenes,
                setAppearance: { model.setAppearanceMode($0) },
                pause: { model.pause(choice: $0) },
                resume: { model.setPaused(false) },
                pick: { model.pick($0) },
                setUpSchedule: { model.addStarterRules() },
                fix: { model.perform($0) },
                openSchedule: { openWindow(id: ScheduleWindow.id) },
                quit: { NSApplication.shared.terminate(nil) }
            )
        }
        // An outcome belongs to this opening of the popover.
        .onDisappear { model.clearOutcome() }
    }
}

/// The menu bar item's label, kept in step with the model.
struct MenuBarLabel: View {
    let model: AppModel

    var body: some View {
        MenuBarGlyph(glyph: model.menuGlyph)
    }
}
