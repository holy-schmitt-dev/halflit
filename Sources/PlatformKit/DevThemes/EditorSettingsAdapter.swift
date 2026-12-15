import Foundation
import SchedulerCore

/// What one settings key held before Halflit first changed it, and what Halflit last wrote.
public struct KeySnapshot: Codable, Hashable, Sendable {
    /// Raw JSON value, or nil if the key was absent.
    public var original: String?
    public var written: String
}

/// VS Code and Cursor: writes window.autoDetectColorScheme = true and the preferred light or dark
/// color theme into the user's settings.json, so the editor follows the system appearance by itself
/// (docs/SPEC.md 6.3). The edit keeps comments and formatting, is atomic, makes a one-time backup and
/// refuses a file it cannot parse. Other settings are never removed.
// UNVERIFIED ON HARDWARE: the running editor picks up the edit without a reload (spike S6).
@MainActor public final class EditorSettingsAdapter: DevThemeAdapter {
    static let autoDetectKey = "window.autoDetectColorScheme"

    static func themeKey(_ appearance: Appearance) -> String {
        appearance == .light ? "workbench.preferredLightColorTheme" : "workbench.preferredDarkColorTheme"
    }

    public let app: DevApp
    public let settingsURL: URL
    /// Keys Halflit changed, for restore. The app can persist this across launches.
    public var snapshots: [String: KeySnapshot]

    public init(app: DevApp, settingsURL: URL, snapshots: [String: KeySnapshot] = [:]) {
        self.app = app
        self.settingsURL = settingsURL
        self.snapshots = snapshots
    }

    /// The default settings.json location for VS Code or Cursor under `home`.
    public static func defaultSettingsURL(for app: DevApp, home: URL) -> URL? {
        let folder: String
        switch app {
        case .vsCode: folder = "Code"
        case .cursor: folder = "Cursor"
        default: return nil
        }
        return home.appending(path: "Library/Application Support/\(folder)/User/settings.json")
    }

    /// The real file, following a symlink (for settings kept in a dotfiles folder).
    private var fileURL: URL { settingsURL.resolvingSymlinksInPath() }

    /// The one-time copy of settings.json taken before Halflit's first edit.
    public var backupURL: URL { fileURL.appendingPathExtension("halflit-backup") }

    public func apply(theme: String, appearance: Appearance?) -> FeatureResult {
        guard let appearance else { return .failed("Current appearance is unknown") }
        guard FileManager.default.fileExists(atPath: fileURL.deletingLastPathComponent().path) else {
            return .unavailable("\(app.displayName) settings folder not found")
        }
        do {
            let changed = try edit { doc, snapshots in
                for (key, value) in [(Self.autoDetectKey, try JSONCDocument.literal(true)),
                                     (Self.themeKey(appearance), try JSONCDocument.literal(theme))] {
                    let current = doc.rawValue(of: key)
                    guard current != value else { continue }
                    // Keep the value from before Halflit's first change to this key.
                    let original = snapshots[key] == nil ? current : snapshots[key]?.original
                    snapshots[key] = KeySnapshot(original: original, written: value)
                    try doc.set(key, rawValue: value)
                }
            }
            return changed ? .applied : .skipped("\(app.displayName) theme already set")
        } catch {
            return .failed("\(app.displayName): \(error)")
        }
    }

    /// Puts back each key Halflit changed, unless the user has changed it since. Keys Halflit added
    /// are taken out again.
    public func restore() throws {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            snapshots = [:]
            return
        }
        _ = try edit { doc, snapshots in
            for (key, snapshot) in snapshots.sorted(by: { $0.key < $1.key }) {
                if doc.rawValue(of: key) == snapshot.written {
                    if let original = snapshot.original { try doc.set(key, rawValue: original) } else { try doc.remove(key) }
                }
                snapshots[key] = nil
            }
        }
    }

    /// Reads the file, applies `change`, and writes the result atomically only if bytes changed,
    /// taking the backup first. Snapshots are saved only after a successful write.
    private func edit(_ change: (inout JSONCDocument, inout [String: KeySnapshot]) throws -> Void) throws -> Bool {
        let file = fileURL
        let exists = FileManager.default.fileExists(atPath: file.path)
        let original = exists ? [UInt8](try Data(contentsOf: file)) : []
        var doc = try JSONCDocument(original)
        var pending = snapshots
        try change(&doc, &pending)
        guard doc.bytes != original else {
            snapshots = pending
            return false
        }
        if exists, !FileManager.default.fileExists(atPath: backupURL.path) {
            try FileManager.default.copyItem(at: file, to: backupURL)
        }
        try Data(doc.bytes).write(to: file, options: .atomic)
        snapshots = pending
        return true
    }
}
