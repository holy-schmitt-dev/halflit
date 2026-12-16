import AppKit
import Observation
import SwiftUI

/// Whether the latest input came from the keyboard. Focus rings are for keyboard navigation
/// (Tab with Full Keyboard Access, arrow keys), so a click or tap never draws one.
@MainActor @Observable
final class FocusInput {
    static let shared = FocusInput()
    private(set) var keyboard = false
    @ObservationIgnored private var monitor: Any?

    private init() {}

    /// Starts watching this app's events once.
    func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(
            matching: [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] event in
            MainActor.assumeIsolated { self?.note(keyboard: event.type == .keyDown) }
            return event
        }
    }

    func note(keyboard: Bool) {
        if self.keyboard != keyboard { self.keyboard = keyboard }
    }
}

extension View {
    /// Turns off the system focus effect on this view and everything inside it; Halflit's own
    /// rings (EdgeFocusRing) show keyboard focus instead.
    func edgeNoSystemFocusEffect() -> some View {
        focusEffectDisabled()
    }
}
