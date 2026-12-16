import AppKit

/// An adapter error with a message fit to show the user.
public struct PlatformError: Error, Hashable, Sendable, CustomStringConvertible {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var description: String { message }

    /// macOS refused an Apple event because Automation access for Halflit is off. The app matches it to
    /// offer a button that opens the Automation settings.
    public static let automationDenied = PlatformError(
        "macOS did not let Halflit control this app. Allow it in System Settings > Privacy & Security > Automation.")
}

// MARK: - AppleScript

/// Runs AppleScript source and returns the result as text. Tests use a fake.
@MainActor public protocol AppleScriptRunner {
    func run(_ source: String) throws -> String
}

/// Runs scripts in process with NSAppleScript. Needs the Automation permission for each app it talks to.
@MainActor public final class NSAppleScriptRunner: AppleScriptRunner {
    public init() {}

    public func run(_ source: String) throws -> String {
        guard let script = NSAppleScript(source: source) else { throw PlatformError("Could not build the AppleScript") }
        var error: NSDictionary?
        let result = script.executeAndReturnError(&error)
        if let error {
            // UNVERIFIED ON HARDWARE: a denied Automation permission reports errAEEventNotPermitted (-1743) (spike S4).
            if (error[NSAppleScript.errorNumber] as? NSNumber)?.intValue == -1743 { throw PlatformError.automationDenied }
            throw PlatformError(error[NSAppleScript.errorMessage] as? String ?? "AppleScript failed")
        }
        return result.stringValue ?? ""
    }
}

/// `text` as a quoted AppleScript string literal. Rejects control characters so a name from a URL,
/// the CLI or a config file can never end the string and add script statements.
func appleScriptLiteral(_ text: String) throws -> String {
    guard !text.isEmpty, !text.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) else {
        throw PlatformError("Name is empty or has control characters")
    }
    return "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
}

// MARK: - Defaults

/// Reads and writes preference values in a defaults domain. Tests use a fake.
@MainActor public protocol DefaultsStore {
    func string(forKey key: String, domain: String) -> String?
    func bool(forKey key: String, domain: String) -> Bool?
    /// Writes a value. Nil removes the key.
    func setString(_ value: String?, forKey key: String, domain: String) throws
    /// Writes a true or false value. Nil removes the key.
    func setBool(_ value: Bool?, forKey key: String, domain: String) throws
}

/// The current user's preferences through CFPreferences, so cfprefsd stays the source of truth.
/// `UserDefaults.globalDomain` maps to the global domain.
@MainActor public final class SystemDefaultsStore: DefaultsStore {
    public init() {}

    private func app(_ domain: String) -> CFString {
        domain == UserDefaults.globalDomain ? kCFPreferencesAnyApplication : domain as CFString
    }

    private func value(_ key: String, _ domain: String) -> CFPropertyList? {
        CFPreferencesAppSynchronize(app(domain))
        return CFPreferencesCopyValue(key as CFString, app(domain), kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
    }

    public func string(forKey key: String, domain: String) -> String? { value(key, domain) as? String }

    public func bool(forKey key: String, domain: String) -> Bool? { value(key, domain) as? Bool }

    public func setString(_ value: String?, forKey key: String, domain: String) throws {
        CFPreferencesSetValue(key as CFString, value as CFString?, app(domain), kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        guard CFPreferencesSynchronize(app(domain), kCFPreferencesCurrentUser, kCFPreferencesAnyHost) else {
            throw PlatformError("Could not save the \(domain) setting \(key)")
        }
    }

    public func setBool(_ value: Bool?, forKey key: String, domain: String) throws {
        let flag: CFBoolean? = value.map { $0 ? kCFBooleanTrue : kCFBooleanFalse }
        CFPreferencesSetValue(key as CFString, flag, app(domain), kCFPreferencesCurrentUser, kCFPreferencesAnyHost)
        guard CFPreferencesSynchronize(app(domain), kCFPreferencesCurrentUser, kCFPreferencesAnyHost) else {
            throw PlatformError("Could not save the \(domain) setting \(key)")
        }
    }
}

// MARK: - Apps

/// Whether other apps are installed or running. Tests use a fake.
@MainActor public protocol AppEnvironment {
    func isRunning(bundleID: String) -> Bool
    func isInstalled(bundleID: String) -> Bool
}

@MainActor public final class WorkspaceAppEnvironment: AppEnvironment {
    public init() {}

    public func isRunning(bundleID: String) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    public func isInstalled(bundleID: String) -> Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil
    }
}
