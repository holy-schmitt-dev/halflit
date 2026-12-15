import Foundation
import os

/// Runs a Shortcut the user named in one of their scenes, for example one with a "Set Focus" action
/// (docs/SPEC.md 6.5). Tests use a fake.
@MainActor public protocol ShortcutsRunning: AnyObject {
    /// Starts the Shortcut and returns once it is running. Throws when the name is refused or it could not start.
    func run(_ name: String) throws
}

public enum ShortcutName {
    public static let maxLength = 128

    /// A Shortcut name as configured, checked before it is passed to /usr/bin/shortcuts: 1 to 128
    /// characters, no control characters, and no leading dash, so it can never be read as an option.
    public static func validated(_ name: String) throws -> String {
        guard !name.isEmpty, name.count <= maxLength else {
            throw PlatformError("A Shortcut name must be 1 to \(maxLength) characters")
        }
        if name.unicodeScalars.contains(where: { $0.properties.generalCategory == .control || $0.properties.generalCategory == .format }) {
            throw PlatformError("The Shortcut name has control characters")
        }
        if name.hasPrefix("-") { throw PlatformError("A Shortcut name cannot start with \"-\"") }
        return name
    }
}

/// Runs a Shortcut with /usr/bin/shortcuts as a child process. The name goes in as one item of the
/// argument array; no shell is involved, so quotes, semicolons and the like are just characters of the
/// name. Shortcuts itself asks the user for permission the first time a Shortcut runs.
@MainActor public final class ProcessShortcutsRunner: ShortcutsRunning {
    static let tool = URL(fileURLWithPath: "/usr/bin/shortcuts")
    nonisolated private static let log = Logger(subsystem: "com.holyschmittstudios.Halflit", category: "shortcuts")

    public init() {}

    /// The arguments for running `name`.
    public static func arguments(for name: String) throws -> [String] { ["run", try ShortcutName.validated(name)] }

    public func run(_ name: String) throws {
        let process = Process()
        process.executableURL = Self.tool
        process.arguments = try Self.arguments(for: name)
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { finished in
            let status = finished.terminationStatus
            if status == 0 {
                Self.log.info("Shortcut finished")
            } else {
                Self.log.error("Shortcut ended with status \(status, privacy: .public)")
            }
        }
        try process.run()
        Self.log.info("Started Shortcut \(name, privacy: .private)")
    }
}
