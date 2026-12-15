import AppKit
import SwiftUI

/// Owns the model and starts it once AppKit has finished launching.
@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    let model: AppModel

    override init() {
        model = AppModel.live()
        super.init()
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        // Accessory: a menu bar item and no Dock icon (docs/SPEC.md 4.1). The bundled app will also set
        // LSUIElement in its Info.plist, a later manual step. DockPresence switches to regular while the
        // Schedule window is open.
        NSApplication.shared.setActivationPolicy(.accessory)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        model.start(workspace: NSWorkspace.shared.notificationCenter, local: .default)
    }
}

@main
struct HalflitApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            MenuPopover(model: delegate.model)
        } label: {
            Image(systemName: "circle.lefthalf.filled")
                .accessibilityLabel("Halflit")
        }
        .menuBarExtraStyle(.window)

        Window("Halflit Schedule", id: ScheduleWindow.id) {
            ScheduleWindow(model: delegate.model)
        }
        .defaultLaunchBehavior(.suppressed)
    }
}
