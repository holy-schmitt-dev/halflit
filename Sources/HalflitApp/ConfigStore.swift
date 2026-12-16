import Foundation
import HalflitHooks
import PlatformKit
import SchedulerCore

/// A scene the popover offers as a one-click button.
struct QuickScene: Codable, Hashable, Sendable, Identifiable {
    var name: String
    var scene: Scene
    var id: String { name }
}

/// The user's settings (docs/SPEC.md 4.3): one versioned, human-readable JSON file the user can read,
/// diff and sync. Keys missing from a hand-edited file fall back to their defaults.
struct AppConfig: Codable, Hashable, Sendable {
    static let currentVersion = 1
    static let defaultQuickScenes = [
        QuickScene(name: "Light", scene: Scene(appearance: .light)),
        QuickScene(name: "Dark", scene: Scene(appearance: .dark))
    ]

    var version: Int
    var schedule: Schedule
    var quickScenes: [QuickScene]
    var guardSettings: GuardSettings
    var guardPolicy: GuardPolicy
    /// Treat a change made outside Halflit as "keep until the next switch" (docs/SPEC.md 5.2).
    var detectsManualChanges: Bool
    /// Private features the user turned off, by name: nightShift, trueTone, displayBrightness, keyboardBacklight.
    var disabledPrivateFeatures: Set<String>

    init(schedule: Schedule = Schedule(), quickScenes: [QuickScene] = AppConfig.defaultQuickScenes,
         guardSettings: GuardSettings = GuardSettings(), guardPolicy: GuardPolicy = GuardPolicy(),
         detectsManualChanges: Bool = true, disabledPrivateFeatures: Set<String> = []) {
        self.version = Self.currentVersion
        self.schedule = schedule
        self.quickScenes = quickScenes
        self.guardSettings = guardSettings
        self.guardPolicy = guardPolicy
        self.detectsManualChanges = detectsManualChanges
        self.disabledPrivateFeatures = disabledPrivateFeatures
    }

    private enum CodingKeys: String, CodingKey {
        case version, schedule, quickScenes, guardSettings, guardPolicy, detectsManualChanges, disabledPrivateFeatures
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = AppConfig()
        version = try c.decode(Int.self, forKey: .version)
        schedule = try c.decodeIfPresent(Schedule.self, forKey: .schedule) ?? defaults.schedule
        quickScenes = try c.decodeIfPresent([QuickScene].self, forKey: .quickScenes) ?? defaults.quickScenes
        guardSettings = try c.decodeIfPresent(GuardSettings.self, forKey: .guardSettings) ?? defaults.guardSettings
        guardPolicy = try c.decodeIfPresent(GuardPolicy.self, forKey: .guardPolicy) ?? defaults.guardPolicy
        detectsManualChanges = try c.decodeIfPresent(Bool.self, forKey: .detectsManualChanges) ?? defaults.detectsManualChanges
        disabledPrivateFeatures = try c.decodeIfPresent(Set<String>.self, forKey: .disabledPrivateFeatures) ?? []
        for quick in quickScenes { try quick.scene.validate() }
    }
}

/// What each adapter changed first, so it can be put back after a relaunch.
struct Originals: Codable, Hashable, Sendable {
    /// Each display's picture before Halflit first changed it, by display UUID.
    var wallpapers: [String: URL] = [:]
    var terminalProfile: String?
    var xcode: [String: KeySnapshot] = [:]
    /// Editor settings snapshots by app (vsCode, cursor).
    var editors: [String: [String: KeySnapshot]] = [:]
}

/// Engine state that is not a setting (docs/SPEC.md 4.3): pauses, overrides, the guard's clock,
/// what Halflit last applied and the originals it took over.
struct RuntimeState: Codable, Hashable, Sendable {
    static let currentVersion = 1

    var version = RuntimeState.currentVersion
    var pauses: [Hold] = []
    var overrides: [ManualOverride] = []
    var guardState = GuardState()
    /// The values Halflit last applied and saw take effect, per property.
    var lastApplied = Scene()
    var originals = Originals()
    /// When the last approximate location fix arrived.
    var lastLocationFix: Date?
}

enum ConfigStoreError: Error, Equatable, CustomStringConvertible {
    /// The file could not be read or parsed. It was moved to `keptAs` and defaults are in use.
    case unreadable(file: String, keptAs: String?, reason: String)
    /// The file was written by a newer Halflit. It was moved to `keptAs` and defaults are in use.
    case newerVersion(file: String, found: Int, keptAs: String?)
    /// Saving was refused because an unreadable file could not be moved aside.
    case wouldOverwrite(file: String)

    var description: String {
        switch self {
        case .unreadable(let file, let kept, let reason):
            "\(file) could not be read (\(reason)). " + Self.keptNote(kept)
        case .newerVersion(let file, let found, let kept):
            "\(file) was saved by a newer version of Halflit (version \(found)). " + Self.keptNote(kept)
        case .wouldOverwrite(let file):
            "\(file) was not saved, so the unreadable copy on disk is not overwritten. Move it away and try again."
        }
    }

    /// The same problem for the app's windows: no paths, and no file name except the kept-aside copy,
    /// so the user can find it.
    var message: String {
        switch self {
        case .unreadable(let file, let kept, let reason):
            "\(Self.subject(file)) could not be read (\(reason)). " + Self.keptMessage(kept)
        case .newerVersion(let file, _, let kept):
            "\(Self.subject(file)) came from a newer version of Halflit. " + Self.keptMessage(kept)
        case .wouldOverwrite(let file):
            "\(Self.subject(file)) could not be saved, so the unreadable copy is not overwritten."
        }
    }

    private static func subject(_ file: String) -> String {
        file.hasPrefix("config") ? "Your settings" : "Halflit's saved state"
    }

    private static func keptMessage(_ kept: String?) -> String {
        kept.map { "The old copy was kept as \($0) and Halflit is using default settings." } ?? "The old copy was left in place."
    }

    private static func keptNote(_ kept: String?) -> String {
        kept.map { "It was kept as \($0) and Halflit is using default settings." }
            ?? "It was left in place and will not be overwritten."
    }
}

/// Loads and saves the config and runtime-state files in one directory (normally
/// ~/Library/Application Support/Halflit/; tests pass a temporary directory).
/// A file that is corrupt or from a newer version is moved aside, never overwritten.
@MainActor final class ConfigStore {
    static let configName = "config.json"
    static let stateName = "state.json"

    let directory: URL
    private let now: () -> Date
    /// Files that could not be moved aside; saving them is refused.
    private var protected: Set<String> = []

    init(directory: URL, now: @escaping () -> Date) {
        self.directory = directory
        self.now = now
    }

    /// The same folder the halflit CLI reads.
    static func defaultDirectory() -> URL { SavedFiles.defaultDirectory() }

    struct Loaded<Value> {
        var value: Value
        var error: ConfigStoreError?
    }

    func loadConfig() -> Loaded<AppConfig> {
        load(Self.configName, currentVersion: AppConfig.currentVersion, default: AppConfig())
    }

    func loadState() -> Loaded<RuntimeState> {
        load(Self.stateName, currentVersion: RuntimeState.currentVersion, default: RuntimeState())
    }

    func saveConfig(_ config: AppConfig) throws { try save(config, as: Self.configName) }

    func saveState(_ state: RuntimeState) throws { try save(state, as: Self.stateName) }

    // MARK: - Files

    private struct VersionProbe: Decodable { var version: Int? }

    private func load<Value: Decodable>(_ name: String, currentVersion: Int, default value: Value) -> Loaded<Value> {
        let url = directory.appending(path: name)
        guard FileManager.default.fileExists(atPath: url.path) else { return Loaded(value: value) }
        do {
            let data = try Data(contentsOf: url)
            let decoder = Self.decoder()
            if let found = (try? decoder.decode(VersionProbe.self, from: data))?.version, found > currentVersion {
                return Loaded(value: value, error: .newerVersion(file: name, found: found, keptAs: keepAside(name, tag: "newer")))
            }
            return Loaded(value: try decoder.decode(Value.self, from: data))
        } catch ValidationError.unsupportedSchemaVersion(let found) where found > 0 {
            return Loaded(value: value, error: .newerVersion(file: name, found: found, keptAs: keepAside(name, tag: "newer")))
        } catch {
            return Loaded(value: value, error: .unreadable(file: name, keptAs: keepAside(name, tag: "unreadable"),
                                                           reason: Self.reason(error)))
        }
    }

    /// Renames `name` to name.<tag>-<seconds>[-n].json. Returns the new name, or nil if the move failed,
    /// in which case later saves of `name` are refused.
    private func keepAside(_ name: String, tag: String) -> String? {
        let base = (name as NSString).deletingPathExtension
        let stamp = Int(now().timeIntervalSince1970)
        for attempt in 0..<100 {
            let kept = "\(base).\(tag)-\(stamp)\(attempt == 0 ? "" : "-\(attempt)").json"
            let target = directory.appending(path: kept)
            if FileManager.default.fileExists(atPath: target.path) { continue }
            do {
                try FileManager.default.moveItem(at: directory.appending(path: name), to: target)
                return kept
            } catch {
                break
            }
        }
        protected.insert(name)
        return nil
    }

    private func save(_ value: some Encodable, as name: String) throws {
        guard !protected.contains(name) else { throw ConfigStoreError.wouldOverwrite(file: name) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try Self.encoder().encode(value)
        try data.write(to: directory.appending(path: name), options: .atomic)
    }

    // MARK: - Coding

    /// Dates are ISO 8601 with milliseconds, in UTC, so the files stay readable.
    nonisolated static let dateStyle = Date.ISO8601FormatStyle(includingFractionalSeconds: true)

    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var c = encoder.singleValueContainer()
            try c.encode(date.formatted(dateStyle))
        }
        return encoder
    }

    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let c = try decoder.singleValueContainer()
            return try dateStyle.parse(try c.decode(String.self))
        }
        return decoder
    }

    private static func reason(_ error: any Error) -> String {
        switch error {
        case DecodingError.dataCorrupted: "not valid JSON or a value is out of range"
        case DecodingError.keyNotFound(let key, _): "missing \(key.stringValue)"
        case DecodingError.typeMismatch(_, let context), DecodingError.valueNotFound(_, let context):
            "wrong value at \(context.codingPath.map(\.stringValue).joined(separator: "."))"
        case let error as ValidationError: "invalid value: \(error)"
        default: error.localizedDescription
        }
    }
}
