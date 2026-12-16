import Foundation
import SchedulerCore

/// Reads and switches the system light or dark appearance.
@MainActor public protocol AppearanceAdapter {
    func current() throws -> Appearance
    /// Switches the appearance and throws unless the switch is confirmed.
    func set(_ appearance: Appearance) throws
    /// True when System Settings > Appearance is on Auto, so macOS switches by itself at sunrise and
    /// sunset. Halflit warns instead of fighting it (docs/SPEC.md 5.2).
    func macOSAutoIsOn() -> Bool
    /// Turns off System Settings > Appearance Auto, so Halflit can switch. Only called when the user
    /// chooses Allow on the Appearance permission card; never on its own. Throws unless Auto reads back as off.
    func turnOffMacOSAuto() throws
}

/// Switches through the public System Events scripting interface ("set dark mode") and reads state
/// from the global defaults domain, which needs no permission.
@MainActor public final class SystemAppearanceAdapter: AppearanceAdapter {
    static let styleKey = "AppleInterfaceStyle"
    static let autoKey = "AppleInterfaceStyleSwitchesAutomatically"

    private let scripts: any AppleScriptRunner
    private let defaults: any DefaultsStore

    public init(scripts: any AppleScriptRunner, defaults: any DefaultsStore) {
        self.scripts = scripts
        self.defaults = defaults
    }

    // UNVERIFIED ON HARDWARE: AppleInterfaceStyle is "Dark" in dark mode and absent in light mode,
    // including while macOS Auto is on (spike S4).
    public func current() -> Appearance {
        defaults.string(forKey: Self.styleKey, domain: UserDefaults.globalDomain) == "Dark" ? .dark : .light
    }

    // UNVERIFIED ON HARDWARE: System Events "set dark mode" on macOS 27, and the Automation prompt it
    // triggers from a menu bar app (spike S4).
    public func set(_ appearance: Appearance) throws {
        let result = try scripts.run(Self.setScript(appearance))
        guard result == appearance.rawValue else {
            throw PlatformError("System Events reported \(result.isEmpty ? "nothing" : result) after switching to \(appearance.rawValue)")
        }
    }

    // UNVERIFIED ON HARDWARE: the Auto setting is stored as this global default (spike S4).
    public func macOSAutoIsOn() -> Bool {
        defaults.bool(forKey: Self.autoKey, domain: UserDefaults.globalDomain) ?? false
    }

    // UNVERIFIED ON HARDWARE: that writing the global default turns Auto off and that macOS picks the
    // change up without a logout (spike S4).
    public func turnOffMacOSAuto() throws {
        try defaults.setBool(false, forKey: Self.autoKey, domain: UserDefaults.globalDomain)
        guard !macOSAutoIsOn() else {
            throw PlatformError("macOS still reports Appearance as Auto after turning it off")
        }
    }

    /// Sets dark mode and returns the value System Events reads back, as "light" or "dark".
    static func setScript(_ appearance: Appearance) -> String {
        """
        tell application "System Events"
        \ttell appearance preferences
        \t\tset dark mode to \(appearance == .dark)
        \t\tif dark mode then return "dark"
        \t\treturn "light"
        \tend tell
        end tell
        """
    }
}
