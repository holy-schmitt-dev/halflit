import AppKit
import SchedulerCore
import SwiftUI

/// The menu bar popover (docs/SPEC.md 4.1): connects the model to `SchedulePopover`.
struct MenuPopover: View {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        TimelineView(.everyMinute) { _ in
            var notices = model.problemsToShow + model.applyProblems
            let status = model.status()
            if let banner = status.banner { notices.insert(banner, at: 0) }
            return SchedulePopover(
                status: status,
                strip: model.dayStrip(),
                notices: notices,
                quickScenes: model.config.quickScenes,
                setPaused: { model.setPaused($0) },
                pick: { model.pick($0) },
                openSchedule: { openWindow(id: ScheduleWindow.id) },
                quit: { NSApplication.shared.terminate(nil) }
            )
        }
    }
}

/// The menu bar item's label, kept in step with the model.
struct MenuBarLabel: View {
    let model: AppModel

    var body: some View {
        MenuBarGlyph(glyph: model.menuGlyph)
    }
}
