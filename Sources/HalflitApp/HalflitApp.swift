import AppKit
import HalflitHooks
import SwiftUI

/// Owns the model and the automation hooks, and starts them once AppKit has finished launching.
@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    let model: AppModel
    private let hooks: HookExecutor
    private let links: URLHandler
    private let cli: IPCServer

    override init() {
        model = AppModel.live()
        let hooks = HookExecutor(model: model, macOS: ProcessInfo.processInfo.operatingSystemVersionString)
        self.hooks = hooks
        links = URLHandler(now: { Date() }, execute: { hooks.run($0) })
        cli = IPCServer(center: DistributedHookCenter(), now: { Date() }, execute: { hooks.run($0) })
        super.init()
        IntentHooks.executor = hooks
    }

    /// halflit:// links. Each is rate limited and validated by URLHandler.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls { links.handle(url) }
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        // Accessory: a menu bar item and no Dock icon (docs/SPEC.md 4.1). The bundled app will also set
        // LSUIElement in its Info.plist, a later manual step. DockPresence switches to regular while the
        // Schedule window is open.
        NSApplication.shared.setActivationPolicy(.accessory)
        // Focus rings only after keyboard input, never after a click.
        FocusInput.shared.start()
        // The bundled Space Grotesk and Geist faces, for this process only.
        AppFonts.registerBundled()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        model.start(workspace: NSWorkspace.shared.notificationCenter, local: .default)
        cli.start()
    }
}

@main
struct HalflitApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            MenuPopover(model: delegate.model)
        } label: {
            MenuBarLabel(model: delegate.model)
        }
        .menuBarExtraStyle(.window)

        Window("Halflit Schedule", id: ScheduleWindow.id) {
            ScheduleWindow(model: delegate.model)
        }
        .defaultSize(width: 1120, height: 980)
        .defaultLaunchBehavior(.suppressed)
    }
}
