import AppKit
import SchedulerCore
import SwiftUI

/// The menu bar popover (docs/SPEC.md 4.1): connects the model to `SchedulePopover`.
struct MenuPopover: View {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        TimelineView(.everyMinute) { _ in
            SchedulePopover(
                status: model.status(),
                strip: model.dayStrip(),
                notices: model.notices,
                outcome: model.outcome,
                showsFirstRun: !model.hasRules,
                quickScenes: model.config.quickScenes,
                setPaused: { model.setPaused($0) },
                pick: { model.pick($0) },
                setUpSchedule: { model.addStarterRules() },
                openSettings: { $0.open() },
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
