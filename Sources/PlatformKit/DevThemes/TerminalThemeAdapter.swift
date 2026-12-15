import Foundation
import SchedulerCore

/// Terminal.app: sets the default profile and every open tab to a named profile through AppleScript.
/// Only talks to Terminal when it is already running, because scripting an app launches it.
// UNVERIFIED ON HARDWARE: the script on macOS 27 and the Automation prompt for Terminal (spike S6).
@MainActor public final class TerminalThemeAdapter: DevThemeAdapter {
    public static let bundleID = "com.apple.Terminal"
    public let app = DevApp.terminal

    private let scripts: any AppleScriptRunner
    private let apps: any AppEnvironment
    /// Terminal's default profile before Halflit first changed it. The app can persist this.
    public var originalProfile: String?

    public init(scripts: any AppleScriptRunner, apps: any AppEnvironment, originalProfile: String? = nil) {
        self.scripts = scripts
        self.apps = apps
        self.originalProfile = originalProfile
    }

    public func apply(theme: String, appearance: Appearance?) -> FeatureResult {
        guard apps.isRunning(bundleID: Self.bundleID) else { return .unavailable("Terminal is not running") }
        do {
            guard let previous = try switchProfile(to: theme) else { return .skipped("Terminal profile already set") }
            if originalProfile == nil { originalProfile = previous }
            return .applied
        } catch {
            return .failed("Terminal: \(error)")
        }
    }

    public func restore() throws {
        guard let original = originalProfile else { return }
        guard apps.isRunning(bundleID: Self.bundleID) else { throw PlatformError("Terminal is not running") }
        _ = try switchProfile(to: original)
        originalProfile = nil
    }

    /// Returns the previous default profile name if anything changed, nil if all was already set.
    private func switchProfile(to name: String) throws -> String? {
        let result = try scripts.run(Self.script(profile: name))
        if result == "unchanged" { return nil }
        guard result.hasPrefix("changed:") else { throw PlatformError("Unexpected reply from Terminal: \(result)") }
        return String(result.dropFirst("changed:".count))
    }

    static func script(profile: String) throws -> String {
        let name = try appleScriptLiteral(profile)
        return """
        tell application id "\(bundleID)"
        \tset wantedSet to settings set \(name)
        \tset oldName to name of default settings
        \tset didChange to false
        \tif oldName is not \(name) then
        \t\tset default settings to wantedSet
        \t\tset didChange to true
        \tend if
        \trepeat with w in windows
        \t\trepeat with t in tabs of w
        \t\t\tif name of current settings of t is not \(name) then
        \t\t\t\tset current settings of t to wantedSet
        \t\t\t\tset didChange to true
        \t\t\tend if
        \t\tend repeat
        \tend repeat
        \tif didChange then return "changed:" & oldName
        \treturn "unchanged"
        end tell
        """
    }
}
