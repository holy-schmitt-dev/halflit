import Foundation
import SchedulerCore

// The one grammar behind the halflit CLI, the halflit:// URL scheme, the CLI-to-app channel and the
// App Intents (docs/SPEC.md 6.7). Everything here is pure: no I/O, no clock, no system calls. Every
// input is treated as hostile: it is length-checked, allow-listed and rejected when anything is off.
// No verb can write a file, run a Shortcut by a name from the input, or change a kill switch.

/// Why an input was refused. Descriptions quote at most a short, cleaned-up preview of the input.
public enum HookError: Error, Hashable, Sendable, CustomStringConvertible {
    case empty
    case tooLong(limit: Int)
    case unknownVerb(String)
    case missingValue(String)
    case unexpectedValue(String)
    case invalidValue(name: String, reason: String)
    case unknownScene(String)
    case notAHalflitURL
    case rateLimited
    case appNotRunning

    public var description: String {
        switch self {
        case .empty: "Nothing to do. Run halflit help for the commands."
        case .tooLong(let limit): "Input is longer than \(limit) characters."
        case .unknownVerb(let verb): "Unknown command \"\(verb)\". Run halflit help for the commands."
        case .missingValue(let name): "Missing \(name)."
        case .unexpectedValue(let value): "Unexpected \"\(value)\"."
        case .invalidValue(let name, let reason): "Invalid \(name): \(reason)."
        case .unknownScene(let name): "No scene named \"\(name)\". Scenes are the ones listed in Halflit."
        case .notAHalflitURL: "Not a halflit:// link Halflit accepts."
        case .rateLimited: "Too many requests. Try again in a minute."
        case .appNotRunning: "Halflit is not running. Open Halflit and try again."
        }
    }
}

/// Input limits and the clean-up used when quoting input back.
public enum HookInput {
    /// Longest scene name accepted.
    public static let maxNameLength = 64
    /// Longest single CLI argument or IPC value.
    public static let maxValueLength = 256
    /// Longest whole URL.
    public static let maxURLLength = 1_024
    /// Most CLI arguments.
    public static let maxArguments = 8

    /// At most 32 characters of `text` with control and format characters replaced, safe to log or show.
    public static func preview(_ text: String) -> String {
        let cleaned = String(String.UnicodeScalarView(text.unicodeScalars.prefix(32).map { scalar in
            isUnsafe(scalar) ? "?" : scalar
        }))
        return text.unicodeScalars.count > 32 ? cleaned + "..." : cleaned
    }

    /// Control characters (C0, DEL, C1), line and paragraph separators, and invisible format characters
    /// such as bidirectional overrides and zero-width joiners.
    static func isUnsafe(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .control, .format, .lineSeparator, .paragraphSeparator, .surrogate, .privateUse, .unassigned: true
        default: false
        }
    }

    /// A scene name as typed: trimmed, 1 to `maxNameLength` characters, no control or format characters,
    /// no path separators and no leading dash or dot. The name must still match a configured scene.
    public static func sceneName(_ raw: String) throws(HookError) -> String {
        guard raw.unicodeScalars.count <= maxValueLength else { throw .tooLong(limit: maxValueLength) }
        let name = raw.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { throw .missingValue("scene name") }
        guard name.count <= maxNameLength else { throw .tooLong(limit: maxNameLength) }
        if name.unicodeScalars.contains(where: isUnsafe) {
            throw .invalidValue(name: "scene name", reason: "it has control or invisible characters")
        }
        if name.contains("/") || name.contains("\\") || name.contains(":") {
            throw .invalidValue(name: "scene name", reason: "it has a path character")
        }
        if name.hasPrefix("-") || name.hasPrefix(".") {
            throw .invalidValue(name: "scene name", reason: "it starts with \"\(name.prefix(1))\"")
        }
        return name
    }

    /// The configured name `requested` refers to: an exact match, else the only case-insensitive match.
    /// This is the allow-list: only names the user configured can ever be applied.
    public static func resolveScene(_ requested: String, among configured: [String]) throws(HookError) -> String {
        let name = try sceneName(requested)
        if configured.contains(name) { return name }
        let folded = configured.filter { $0.compare(name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
        guard folded.count == 1, let match = folded.first else { throw .unknownScene(preview(name)) }
        return match
    }
}

/// How long to pause. Text forms: "next" (until the next switch), "tomorrow" (until midnight),
/// "30m", "2h" or a bare number of minutes, from 1 minute to 24 hours.
public enum PauseRequest: Hashable, Sendable {
    case untilNextSwitch
    case untilTomorrow
    case minutes(Int)

    public static let maxMinutes = 24 * 60

    public static func parse(_ raw: String) throws(HookError) -> PauseRequest {
        guard raw.unicodeScalars.count <= 16 else { throw .invalidValue(name: "pause length", reason: "use next, tomorrow, 30m or 2h") }
        let text = raw.trimmingCharacters(in: .whitespaces).lowercased()
        switch text {
        case "next", "until-next", "untilnext": return .untilNextSwitch
        case "tomorrow": return .untilTomorrow
        default: break
        }
        var digits = Substring(text)
        var scale = 1
        if text.hasSuffix("m") { digits = digits.dropLast() } else if text.hasSuffix("h") { digits = digits.dropLast(); scale = 60 }
        // ASCII digits only, at most 4 of them, so "１０", "+5", "0x10" and overflow are all refused.
        guard (1...4).contains(digits.count), digits.allSatisfy({ ("0"..."9").contains($0) }), let value = Int(digits) else {
            throw .invalidValue(name: "pause length", reason: "use next, tomorrow, 30m or 2h")
        }
        let minutes = value * scale
        guard (1...maxMinutes).contains(minutes) else {
            throw .invalidValue(name: "pause length", reason: "pause for 1 minute to 24 hours")
        }
        return .minutes(minutes)
    }

    /// The canonical text form, which `parse` reads back to the same value.
    public var text: String {
        switch self {
        case .untilNextSwitch: "next"
        case .untilTomorrow: "tomorrow"
        case .minutes(let m): m % 60 == 0 ? "\(m / 60)h" : "\(m)m"
        }
    }

    public var length: PauseLength {
        switch self {
        case .untilNextSwitch: .untilNextSwitch
        case .untilTomorrow: .untilTomorrow
        case .minutes(let m): .duration(TimeInterval(m * 60))
        }
    }
}

/// One request, from any of the hooks.
public enum HookCommand: Hashable, Sendable {
    case status
    case next
    case doctor
    case resume
    case apply(scene: String)
    case pause(PauseRequest)

    public enum Verb: String, CaseIterable, Sendable {
        case status, next, doctor, resume, apply, pause
    }

    public var verb: Verb {
        switch self {
        case .status: .status
        case .next: .next
        case .doctor: .doctor
        case .resume: .resume
        case .apply: .apply
        case .pause: .pause
        }
    }

    /// The verb's one value in text form, if it has one.
    public var argument: String? {
        switch self {
        case .apply(let scene): scene
        case .pause(let request): request.text
        case .status, .next, .doctor, .resume: nil
        }
    }

    /// Status, next and doctor only read. They work from the saved files when the app is not running.
    public var isReadOnly: Bool {
        switch self {
        case .status, .next, .doctor: true
        case .resume, .apply, .pause: false
        }
    }

    /// Builds a command from a verb and its optional value, validating both.
    public static func make(verb rawVerb: String, argument: String?) throws(HookError) -> HookCommand {
        guard rawVerb.unicodeScalars.count <= 16, let verb = Verb(rawValue: rawVerb.lowercased()) else {
            throw .unknownVerb(HookInput.preview(rawVerb))
        }
        if let argument, argument.unicodeScalars.count > HookInput.maxValueLength {
            throw .tooLong(limit: HookInput.maxValueLength)
        }
        switch verb {
        case .apply:
            guard let argument else { throw .missingValue("scene name") }
            return .apply(scene: try HookInput.sceneName(argument))
        case .pause:
            guard let argument else { return .pause(.untilNextSwitch) }
            return .pause(try PauseRequest.parse(argument))
        case .status, .next, .doctor, .resume:
            if let argument { throw .unexpectedValue(HookInput.preview(argument)) }
            switch verb {
            case .status: return .status
            case .next: return .next
            case .doctor: return .doctor
            default: return .resume
            }
        }
    }
}

// MARK: - CLI

/// What the halflit command line asked for.
public struct CLIInvocation: Hashable, Sendable {
    public enum Action: Hashable, Sendable {
        case help
        case run(HookCommand)
    }

    public var action: Action
    /// Print JSON instead of text.
    public var json: Bool

    public static let usage = """
        Usage: halflit <command> [--json]

        Commands:
          status            The scene now, whether Halflit is paused or holding, and the next switch.
          next              The next scheduled switch.
          apply <scene>     Apply one of your scenes now. It stays until the next switch.
          pause [length]    Pause switching: next (until the next switch, the default), tomorrow,
                            30m or 2h (1 minute to 24 hours).
          resume            End a pause.
          doctor            The macOS version and each feature's check, for bug reports.
          help              This text.

        status, next and doctor work from your saved settings when Halflit is not running.
        Exit codes: 0 done, 1 Halflit refused the request, 2 the command was not understood,
        3 Halflit is not running.
        """

    /// Parses the arguments after the program name.
    public static func parse(_ arguments: [String]) throws(HookError) -> CLIInvocation {
        guard arguments.count <= HookInput.maxArguments else { throw .tooLong(limit: HookInput.maxArguments) }
        var json = false
        var words: [String] = []
        for argument in arguments {
            guard argument.unicodeScalars.count <= HookInput.maxValueLength else { throw .tooLong(limit: HookInput.maxValueLength) }
            switch argument {
            case "--json": json = true
            case "-h", "--help", "help": return CLIInvocation(action: .help, json: json)
            default: words.append(argument)
            }
        }
        guard let verb = words.first else { throw .empty }
        if verb.hasPrefix("-") { throw .unknownVerb(HookInput.preview(verb)) }
        let rest = words.dropFirst()
        // "halflit apply Late Night" and "halflit apply 'Late Night'" both name the scene "Late Night".
        let argument = rest.isEmpty ? nil : rest.joined(separator: " ")
        return CLIInvocation(action: .run(try HookCommand.make(verb: verb, argument: argument)), json: json)
    }
}

// MARK: - URL scheme

/// The halflit:// URL scheme: halflit://status, halflit://next, halflit://doctor, halflit://resume,
/// halflit://apply?scene=Evening, halflit://pause, halflit://pause?for=30m, halflit://pause?until=next.
/// Anything else is refused: another scheme, a user, password, port, path or fragment, an unknown or
/// repeated parameter, or a bad value. Callback parameters such as x-success are refused too, because
/// Halflit never opens a URL on its own.
public enum HookURL {
    public static let scheme = "halflit"

    public static func parse(_ string: String) throws(HookError) -> HookCommand {
        guard string.unicodeScalars.count <= HookInput.maxURLLength else { throw .tooLong(limit: HookInput.maxURLLength) }
        guard let parts = URLComponents(string: string), parts.scheme?.lowercased() == scheme,
              parts.user == nil, parts.password == nil, parts.port == nil, parts.fragment == nil,
              parts.percentEncodedPath.isEmpty || parts.percentEncodedPath == "/",
              let host = parts.host, !host.isEmpty
        else { throw .notAHalflitURL }

        var values: [String: String] = [:]
        for item in parts.queryItems ?? [] {
            guard values[item.name] == nil else { throw .invalidValue(name: HookInput.preview(item.name), reason: "it is repeated") }
            values[item.name] = item.value ?? ""
        }
        let allowed: Set<String> = switch HookCommand.Verb(rawValue: host.lowercased()) {
        case .apply: ["scene"]
        case .pause: ["for", "until"]
        default: []
        }
        if let unknown = values.keys.sorted().first(where: { !allowed.contains($0) }) {
            throw .unexpectedValue(HookInput.preview(unknown))
        }

        var argument: String?
        switch (values["for"], values["until"]) {
        case (.some, .some): throw .invalidValue(name: "pause", reason: "use for or until, not both")
        case (.some(let length), nil): argument = length
        case (nil, .some(let until)):
            guard ["next", "tomorrow"].contains(until.lowercased()) else {
                throw .invalidValue(name: "until", reason: "use next or tomorrow")
            }
            argument = until
        case (nil, nil): argument = values["scene"]
        }
        if HookCommand.Verb(rawValue: host.lowercased()) == .apply, argument == nil { throw .missingValue("scene") }
        return try HookCommand.make(verb: host, argument: argument)
    }
}

// MARK: - Rate limit

/// Allows at most `limit` events in any `window` seconds. Pure: the caller passes the time.
public struct RateLimiter: Sendable {
    public let limit: Int
    public let window: TimeInterval
    private var recent: [Date] = []

    public init(limit: Int, window: TimeInterval) {
        self.limit = limit
        self.window = window
    }

    /// Records an event at `now` and returns whether it is allowed. Refused events are not recorded.
    public mutating func allow(at now: Date) -> Bool {
        recent.removeAll { now.timeIntervalSince($0) >= window || $0 > now }
        guard recent.count < limit else { return false }
        recent.append(now)
        return true
    }
}
