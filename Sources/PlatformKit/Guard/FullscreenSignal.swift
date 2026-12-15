import AppKit
import CoreGraphics

/// Whether an app is fullscreen on the active space. Tests use a fake.
@MainActor public protocol FullscreenProbe {
    func isFullscreenAppOnActiveSpace() -> Bool
}

/// The parts of a window-list entry the heuristic uses. Deliberately no title or contents.
public struct WindowSummary: Hashable, Sendable {
    public var ownerPID: Int32
    public var ownerName: String
    public var layer: Int
    public var bounds: CGRect

    public init(ownerPID: Int32, ownerName: String, layer: Int, bounds: CGRect) {
        self.ownerPID = ownerPID
        self.ownerName = ownerName
        self.layer = layer
        self.bounds = bounds
    }
}

public enum FullscreenHeuristic {
    /// Owners whose display-sized windows are not a fullscreen app (docs/SPEC.md 6.6).
    public static let ignoredOwners: Set<String> = ["Finder", "Dock", "Window Server"]

    /// True when an ordinary (layer 0) window from another process exactly covers a display.
    public static func hasFullscreenWindow(_ windows: [WindowSummary], displays: [CGRect], ownPID: Int32) -> Bool {
        windows.contains { w in
            w.layer == 0 && w.ownerPID != ownPID && !ignoredOwners.contains(w.ownerName)
                && displays.contains { $0.integral == w.bounds.integral }
        }
    }
}

/// Reads the on-screen window list (owner, layer and bounds only), captured displays and the system
/// presentation options. Window titles, window contents and screen pixels are never read, so no
/// Screen Recording permission is involved.
// UNVERIFIED ON HARDWARE: docs/spikes.md S2.
@MainActor public final class WindowServerFullscreenProbe: FullscreenProbe {
    public init() {}

    public func isFullscreenAppOnActiveSpace() -> Bool {
        if NSApp?.currentSystemPresentationOptions.contains(.fullScreen) == true { return true }
        // CGDisplayIsCaptured (docs/SPEC.md 6.6) is unavailable in the current SDK, so captured displays
        // are not checked separately.
        return FullscreenHeuristic.hasFullscreenWindow(onScreenWindows(), displays: activeDisplays().map(CGDisplayBounds),
                                                       ownPID: ProcessInfo.processInfo.processIdentifier)
    }

    private func activeDisplays() -> [CGDirectDisplayID] {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0, count <= 64 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &ids, &count) == .success else { return [] }
        return Array(ids.prefix(Int(count)))
    }

    private func onScreenWindows() -> [WindowSummary] {
        // On-screen only, so windows on other spaces are not listed.
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return []
        }
        return list.compactMap { entry in
            // Only these four keys are read. The window title key is never read (GuardSignalsTests checks).
            guard let pid = entry[kCGWindowOwnerPID as String] as? Int32,
                  let layer = entry[kCGWindowLayer as String] as? Int,
                  let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict as CFDictionary)
            else { return nil }
            let owner = entry[kCGWindowOwnerName as String] as? String ?? ""
            return WindowSummary(ownerPID: pid, ownerName: owner, layer: layer, bounds: bounds)
        }
    }
}
