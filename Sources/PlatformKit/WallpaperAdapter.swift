import AppKit
import ImageIO
import SchedulerCore

/// The desktop picture of each connected display, keyed by a persistent display UUID string.
@MainActor public protocol WallpaperAdapter {
    var screenIDs: [String] { get }
    func currentImage(for screenID: String) -> URL?
    func setImage(_ url: URL, for screenID: String) throws
}

/// NSWorkspace desktop pictures. Applies to each screen's current Space only (docs/SPEC.md 6.2).
// UNVERIFIED ON HARDWARE: behavior across Spaces and with two displays (spike S3).
@MainActor public final class WorkspaceWallpaperAdapter: WallpaperAdapter {
    public init() {}

    public var screenIDs: [String] { NSScreen.screens.compactMap(Self.id) }

    public func currentImage(for screenID: String) -> URL? {
        screen(screenID).flatMap { NSWorkspace.shared.desktopImageURL(for: $0) }
    }

    public func setImage(_ url: URL, for screenID: String) throws {
        guard let screen = screen(screenID) else { throw PlatformError("Display \(screenID) is not connected") }
        // Keep the user's scaling and fill color.
        let options = NSWorkspace.shared.desktopImageOptions(for: screen) ?? [:]
        try NSWorkspace.shared.setDesktopImageURL(url, for: screen, options: options)
    }

    private func screen(_ id: String) -> NSScreen? { NSScreen.screens.first { Self.id($0) == id } }

    private static func id(_ screen: NSScreen) -> String? {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              let uuid = CGDisplayCreateUUIDFromDisplayID(number.uint32Value)?.takeRetainedValue() else { return nil }
        return CFUUIDCreateString(nil, uuid) as String
    }
}

/// Applies a light and dark wallpaper pair to every display, remembers each display's original
/// picture the first time it is changed, and puts it back on restore.
@MainActor public final class WallpaperController {
    private let adapter: any WallpaperAdapter
    /// Each display's picture before Halflit first changed it. The app can persist this for restore
    /// after a relaunch.
    public var originals: [String: URL] = [:]

    public init(adapter: any WallpaperAdapter, originals: [String: URL] = [:]) {
        self.adapter = adapter
        self.originals = originals
    }

    /// Sets the pair's image for `appearance` on every display. A missing or unreadable image keeps
    /// the current wallpaper and reports the problem.
    public func apply(_ pair: WallpaperPair, appearance: Appearance?) -> FeatureResult {
        guard let appearance else { return .failed("Current appearance is unknown") }
        guard let path = appearance == .light ? pair.lightImagePath : pair.darkImagePath else {
            return .skipped("No \(appearance.rawValue) wallpaper is set")
        }
        let image = URL(fileURLWithPath: path).standardizedFileURL
        if let problem = Self.problem(with: image) { return .failed(problem) }
        let screens = adapter.screenIDs
        guard !screens.isEmpty else { return .unavailable("No displays found") }

        var changed = false
        var errors: [String] = []
        for screen in screens {
            let current = adapter.currentImage(for: screen)
            if current?.standardizedFileURL == image { continue }
            do {
                try adapter.setImage(image, for: screen)
                if originals[screen] == nil, let current { originals[screen] = current }
                changed = true
            } catch {
                errors.append("Display \(screen): \(error)")
            }
        }
        if !errors.isEmpty { return .failed(errors.joined(separator: "; ")) }
        return changed ? .applied : .skipped("Wallpaper already set")
    }

    /// Puts back the original picture on every connected display Halflit changed. Displays that are
    /// not connected stay remembered for a later restore.
    public func restore() throws {
        let connected = Set(adapter.screenIDs)
        var errors: [String] = []
        for (screen, original) in originals.sorted(by: { $0.key < $1.key }) where connected.contains(screen) {
            do {
                if let problem = Self.problem(with: original) { throw PlatformError(problem) }
                if adapter.currentImage(for: screen)?.standardizedFileURL != original.standardizedFileURL {
                    try adapter.setImage(original, for: screen)
                }
                originals[screen] = nil
            } catch {
                errors.append("Display \(screen): \(error)")
            }
        }
        if !errors.isEmpty { throw PlatformError(errors.joined(separator: "; ")) }
    }

    /// Why `url` cannot be used as a wallpaper, or nil if it is an existing image file.
    public static func problem(with url: URL) -> String? {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue else {
            return "Image not found: \(url.path)"
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetType(source) != nil, CGImageSourceGetCount(source) > 0 else {
            return "Not an image: \(url.path)"
        }
        return nil
    }
}
