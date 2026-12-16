import AppKit
import SchedulerCore
import SwiftUI

/// The menu bar popover (docs/SPEC.md 4.1): connects the model to `EdgePopover`.
struct MenuPopover: View {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        TimelineView(.everyMinute) { _ in
            EdgePopover(
                model: model,
                openSchedule: { openWindow(id: ScheduleWindow.id) },
                quit: { NSApplication.shared.terminate(nil) }
            )
        }
        // An outcome belongs to this opening of the popover.
        .onDisappear { model.clearOutcome() }
        .edgeNoSystemFocusEffect()
    }
}

/// The menu bar item's label, kept in step with the model.
struct MenuBarLabel: View {
    let model: AppModel

    var body: some View {
        EdgeMenuBarGlyph(glyph: model.menuGlyph)
    }
}
