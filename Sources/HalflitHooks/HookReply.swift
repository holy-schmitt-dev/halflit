import Foundation
import SchedulerCore

/// The scene now and the next switch, as the CLI and the Get Status intent report it.
public struct HookStatus: Codable, Hashable, Sendable {
    /// False when this was worked out from the saved files because Halflit is not running.
    public var appRunning: Bool
    /// "Dark, Night Shift on".
    public var scene: String
    /// "light" or "dark", when the schedule sets one.
    public var appearance: String?
    public var paused: Bool
    /// "Paused", "Held: Camera on" or "Your change stays until the next switch".
    public var hold: String?
    /// "Light in 9 hours (sunrise)".
    public var next: String
    public var nextAt: Date?
    /// The scene names apply accepts.
    public var scenes: [String]

    public init(appRunning: Bool, scene: String, appearance: String?, paused: Bool, hold: String?, next: String,
                nextAt: Date?, scenes: [String]) {
        self.appRunning = appRunning
        self.scene = scene
        self.appearance = appearance
        self.paused = paused
        self.hold = hold
        self.next = next
        self.nextAt = nextAt
        self.scenes = scenes
    }
}

/// One feature's check in the doctor report.
public struct FeatureCheck: Codable, Hashable, Sendable {
    /// The kill switch name: nightShift, trueTone, displayBrightness, keyboardBacklight.
    public var key: String
    public var name: String
    /// "available", "unavailable: ...", "turned off in Settings" and so on.
    public var state: String

    public init(key: String, name: String, state: String) {
        self.key = key
        self.name = name
        self.state = state
    }
}

/// What halflit doctor prints, for bug reports (docs/SPEC.md 2.4 item 3). Holds no personal data:
/// no location, no file paths, no scene or Shortcut names.
public struct DoctorReport: Codable, Hashable, Sendable {
    /// "Version 27.3 (Build 25D60)".
    public var macOS: String
    public var appRunning: Bool
    public var features: [FeatureCheck]
    public var notes: [String]

    /// The private features, by kill switch key and display name, in the order the app lists them.
    public static let privateFeatures: [(key: String, name: String)] = [
        ("nightShift", "Night Shift"), ("trueTone", "True Tone"),
        ("displayBrightness", "Display brightness"), ("keyboardBacklight", "Keyboard backlight")
    ]

    public init(macOS: String, appRunning: Bool, features: [FeatureCheck], notes: [String]) {
        self.macOS = macOS
        self.appRunning = appRunning
        self.features = features
        self.notes = notes
    }
}

/// The answer to one hook request.
public struct HookReply: Codable, Hashable, Sendable {
    public var ok: Bool
    public var message: String
    public var status: HookStatus?
    public var doctor: DoctorReport?

    public init(ok: Bool, message: String, status: HookStatus? = nil, doctor: DoctorReport? = nil) {
        self.ok = ok
        self.message = message
        self.status = status
        self.doctor = doctor
    }

    public static func refused(_ error: HookError) -> HookReply { HookReply(ok: false, message: error.description) }

    // MARK: JSON

    /// Largest reply the CLI reads.
    public static let maxBytes = 64 * 1024

    public func json() -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return (try? encoder.encode(self)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }

    public static func decode(json: String) -> HookReply? {
        guard json.utf8.count <= maxBytes else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(HookReply.self, from: Data(json.utf8))
    }

    // MARK: Text

    /// The reply as plain text for the terminal.
    public func text(for verb: HookCommand.Verb) -> String {
        var lines: [String] = []
        switch verb {
        case .status:
            if let status {
                lines.append("Scene: \(status.scene)")
                if let hold = status.hold { lines.append(hold) }
                lines.append("Next: \(status.next)")
                if !status.scenes.isEmpty { lines.append("Scenes: \(status.scenes.joined(separator: ", "))") }
                if !status.appRunning { lines.append("Halflit is not running; this is from your saved settings.") }
            } else {
                lines.append(message)
            }
        case .next:
            if let status {
                lines.append(status.next)
                if !status.appRunning { lines.append("Halflit is not running; this is from your saved settings.") }
            } else {
                lines.append(message)
            }
        case .doctor:
            if let doctor {
                lines.append("macOS: \(doctor.macOS)")
                lines.append("Halflit running: \(doctor.appRunning ? "yes" : "no")")
                for feature in doctor.features { lines.append("\(feature.name): \(feature.state)") }
                lines += doctor.notes
            } else {
                lines.append(message)
            }
        case .apply, .pause, .resume:
            lines.append(message)
        }
        return lines.joined(separator: "\n")
    }
}

// MARK: - CLI to app channel

/// The local channel between the halflit CLI and the running app: macOS distributed notifications,
/// delivered by the system within this login session. No sockets, no TCP, nothing on the network.
/// Any process in the session can post one, so the app validates every request exactly like a URL.
public enum IPCChannel {
    public static let request = "com.holyschmittstudios.Halflit.hooks.request"
    public static let reply = "com.holyschmittstudios.Halflit.hooks.reply"
    /// How long the CLI waits for the app before treating it as not running.
    public static let timeout: TimeInterval = 1.5

    /// The notification's user info when every key and value is a string and there are at most
    /// four entries; nil otherwise.
    public static func strings(_ userInfo: [AnyHashable: Any]?) -> [String: String]? {
        guard let userInfo, userInfo.count <= 4 else { return nil }
        var result: [String: String] = [:]
        for (key, value) in userInfo {
            guard let key = key.base as? String, let value = value as? String else { return nil }
            result[key] = value
        }
        return result
    }
}

/// A request from the CLI: an id to match the reply, a verb and its optional value.
public struct IPCRequest: Hashable, Sendable {
    public var id: UUID
    public var command: HookCommand

    public init(id: UUID, command: HookCommand) {
        self.id = id
        self.command = command
    }

    public var userInfo: [String: String] {
        var info = ["id": id.uuidString, "verb": command.verb.rawValue]
        if let argument = command.argument { info["arg"] = argument }
        return info
    }

    /// The request id alone, so a refusal can still be answered.
    public static func id(in info: [String: String]?) -> UUID? {
        info?["id"].flatMap { $0.count == 36 ? UUID(uuidString: $0) : nil }
    }

    /// Validates a request from another process: only the keys id, verb and arg, a UUID id, and a
    /// verb and value that pass the same checks as the CLI.
    public static func decode(_ info: [String: String]?) throws(HookError) -> IPCRequest {
        guard let info, Set(info.keys).isSubset(of: ["id", "verb", "arg"]), let id = id(in: info), let verb = info["verb"] else {
            throw .invalidValue(name: "request", reason: "it is not a Halflit request")
        }
        return IPCRequest(id: id, command: try HookCommand.make(verb: verb, argument: info["arg"]))
    }
}

/// The app's answer, matched to the request by id.
public enum IPCReply {
    public static func userInfo(id: UUID, reply: HookReply) -> [String: String] {
        ["id": id.uuidString, "reply": reply.json()]
    }

    /// The reply for `id`, or nil if this notification answers another request or is not a reply.
    public static func decode(_ info: [String: String]?, expecting id: UUID) -> HookReply? {
        guard let info, IPCRequest.id(in: info) == id, let json = info["reply"] else { return nil }
        return HookReply.decode(json: json)
    }
}

// MARK: - Saved files, read only

/// The parts of config.json the CLI needs when the app is not running. Read only: unlike the app's
/// ConfigStore, this never moves, rewrites or creates a file.
public struct SavedConfig: Decodable, Hashable, Sendable {
    /// The app's default quick scenes, used when config.json has none.
    public static let defaultSceneNames = ["Light", "Dark"]

    public var schedule: Schedule
    public var sceneNames: [String]
    public var disabledPrivateFeatures: Set<String>

    public init(schedule: Schedule = Schedule(), sceneNames: [String] = SavedConfig.defaultSceneNames,
                disabledPrivateFeatures: Set<String> = []) {
        self.schedule = schedule
        self.sceneNames = sceneNames
        self.disabledPrivateFeatures = disabledPrivateFeatures
    }

    private struct Named: Decodable { var name: String }
    private enum CodingKeys: String, CodingKey { case version, schedule, quickScenes, disabledPrivateFeatures }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let version = try c.decode(Int.self, forKey: .version)
        guard version == SavedFiles.configVersion else { throw ValidationError.unsupportedSchemaVersion(version) }
        schedule = try c.decodeIfPresent(Schedule.self, forKey: .schedule) ?? Schedule()
        sceneNames = try c.decodeIfPresent([Named].self, forKey: .quickScenes)?.map(\.name) ?? Self.defaultSceneNames
        disabledPrivateFeatures = try c.decodeIfPresent(Set<String>.self, forKey: .disabledPrivateFeatures) ?? []
    }
}

/// The parts of state.json the CLI needs: pauses and manual overrides.
public struct SavedState: Decodable, Hashable, Sendable {
    public var pauses: [Hold]
    public var overrides: [ManualOverride]

    public init(pauses: [Hold] = [], overrides: [ManualOverride] = []) {
        self.pauses = pauses
        self.overrides = overrides
    }

    private enum CodingKeys: String, CodingKey { case version, pauses, overrides }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let version = try c.decode(Int.self, forKey: .version)
        guard version == SavedFiles.stateVersion else { throw ValidationError.unsupportedSchemaVersion(version) }
        pauses = try c.decodeIfPresent([Hold].self, forKey: .pauses) ?? []
        overrides = try c.decodeIfPresent([ManualOverride].self, forKey: .overrides) ?? []
    }
}

/// Reads the app's saved files for the CLI. A missing file means defaults; an unreadable one is
/// reported in `problems` and defaults are used.
public struct SavedFiles: Hashable, Sendable {
    public static let configName = "config.json"
    public static let stateName = "state.json"
    public static let configVersion = 1
    public static let stateVersion = 1
    /// Larger files are not read.
    public static let maxBytes = 4 * 1024 * 1024

    public var config: SavedConfig
    public var state: SavedState
    public var problems: [String]

    public init(config: SavedConfig = SavedConfig(), state: SavedState = SavedState(), problems: [String] = []) {
        self.config = config
        self.state = state
        self.problems = problems
    }

    /// ~/Library/Application Support/Halflit/, where the app keeps its files.
    public static func defaultDirectory() -> URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "Halflit", directoryHint: .isDirectory)
    }

    public static func load(directory: URL) -> SavedFiles {
        var files = SavedFiles()
        if let config: SavedConfig = read(configName, in: directory, problems: &files.problems) { files.config = config }
        if let state: SavedState = read(stateName, in: directory, problems: &files.problems) { files.state = state }
        return files
    }

    private static func read<Value: Decodable>(_ name: String, in directory: URL, problems: inout [String]) -> Value? {
        let url = directory.appending(path: name)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        do {
            let size = try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int ?? 0
            guard size <= maxBytes else {
                problems.append("\(name) is larger than \(maxBytes / 1024 / 1024) MB and was not read.")
                return nil
            }
            return try decoder().decode(Value.self, from: Data(contentsOf: url))
        } catch ValidationError.unsupportedSchemaVersion(let found) {
            problems.append("\(name) is version \(found), which this halflit does not read.")
        } catch {
            problems.append("\(name) could not be read.")
        }
        return nil
    }

    /// Dates as the app writes them: ISO 8601 with milliseconds.
    public static func decoder() -> JSONDecoder {
        let style = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let c = try decoder.singleValueContainer()
            return try style.parse(try c.decode(String.self))
        }
        return decoder
    }
}

// MARK: - Answers without the app

/// Answers the read-only commands from the saved files when Halflit is not running. Pure.
public enum OfflineReply {
    public static func reply(for command: HookCommand, files: SavedFiles, now: Date, timeZone: TimeZone,
                             macOS: String) -> HookReply {
        switch command {
        case .status, .next:
            let status = status(files: files, now: now, timeZone: timeZone)
            return HookReply(ok: true, message: status.next, status: status)
        case .doctor:
            return HookReply(ok: true, message: "Doctor", doctor: doctor(files: files, macOS: macOS))
        case .apply, .pause, .resume:
            return .refused(.appNotRunning)
        }
    }

    public static func status(files: SavedFiles, now: Date, timeZone: TimeZone) -> HookStatus {
        let controls = ScheduleControls(pauses: files.state.pauses, overrides: files.state.overrides)
        let schedule = files.config.schedule
        let desired = schedule.desiredState(now: now, timeZone: timeZone, holds: controls.holds(at: now))
        let paused = !files.state.pauses.pruned(at: now).isEmpty
        let overridden = files.state.overrides.contains { $0.isActive(at: now) }
        return HookStatus(appRunning: false, scene: StatusText.summary(desired.scene),
                          appearance: desired.scene.appearance?.rawValue, paused: paused,
                          hold: paused ? "Paused" : overridden ? "Your change stays until the next switch" : nil,
                          next: StatusText.next(desired.next, rules: schedule.rules, now: now),
                          nextAt: desired.next?.at, scenes: files.config.sceneNames)
    }

    public static func doctor(files: SavedFiles, macOS: String) -> DoctorReport {
        let features = DoctorReport.privateFeatures.map { feature in
            FeatureCheck(key: feature.key, name: feature.name,
                         state: files.config.disabledPrivateFeatures.contains(feature.key)
                            ? "turned off in Settings" : "not checked (Halflit is not running)")
        }
        return DoctorReport(macOS: macOS, appRunning: false, features: features,
                            notes: files.problems + ["Open Halflit and run halflit doctor again to check each feature."])
    }
}
