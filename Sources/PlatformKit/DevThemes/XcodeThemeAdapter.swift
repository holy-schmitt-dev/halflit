import Foundation
import SchedulerCore

/// Xcode: sets its light or dark editor theme default in com.apple.dt.Xcode (docs/SPEC.md 6.3).
// UNVERIFIED ON HARDWARE: the key names, and whether a running Xcode picks up the change without a
// relaunch (spike S6). The app should keep this adapter off until the spike passes.
@MainActor public final class XcodeThemeAdapter: DevThemeAdapter {
    public static let bundleID = "com.apple.dt.Xcode"
    static let domain = bundleID
    public let app = DevApp.xcode

    static func key(_ appearance: Appearance) -> String {
        appearance == .light ? "XCFontAndColorCurrentTheme" : "XCFontAndColorCurrentDarkTheme"
    }

    private let defaults: any DefaultsStore
    private let apps: any AppEnvironment
    /// Keys Halflit changed, for restore. The app can persist this.
    public var snapshots: [String: KeySnapshot]

    public init(defaults: any DefaultsStore, apps: any AppEnvironment, snapshots: [String: KeySnapshot] = [:]) {
        self.defaults = defaults
        self.apps = apps
        self.snapshots = snapshots
    }

    public func apply(theme: String, appearance: Appearance?) -> FeatureResult {
        guard let appearance else { return .failed("Current appearance is unknown") }
        guard apps.isInstalled(bundleID: Self.bundleID) else { return .unavailable("Xcode is not installed") }
        let key = Self.key(appearance)
        let value = theme.hasSuffix(".xccolortheme") ? theme : theme + ".xccolortheme"
        let current = defaults.string(forKey: key, domain: Self.domain)
        if current == value { return .skipped("Xcode theme already set") }
        do {
            try defaults.setString(value, forKey: key, domain: Self.domain)
            guard defaults.string(forKey: key, domain: Self.domain) == value else {
                return .failed("Xcode: the theme setting did not stick")
            }
            let original = snapshots[key] == nil ? current : snapshots[key]?.original
            snapshots[key] = KeySnapshot(original: original, written: value)
            return .applied
        } catch {
            return .failed("Xcode: \(error)")
        }
    }

    /// Puts back each key Halflit changed, unless it was changed since. A key Halflit added is removed.
    public func restore() throws {
        for (key, snapshot) in snapshots.sorted(by: { $0.key < $1.key }) {
            if defaults.string(forKey: key, domain: Self.domain) == snapshot.written {
                try defaults.setString(snapshot.original, forKey: key, domain: Self.domain)
            }
            snapshots[key] = nil
        }
    }
}
