import Foundation

// The XPC boundary between the app and HalflitHelper. A wrong signature on a private call can crash
// the process that makes it, so the calls run in the helper and the app only sees replies.
// Every reply is JSON for a Codable type below. Empty data means the request was rejected.

/// The helper's XPC service name. Bundling the helper into the app as
/// Halflit.app/Contents/XPCServices/HalflitHelper.xpc (with its Info.plist and signature) is a later
/// manual step; until then the helper target only builds.
public let helperServiceName = "com.holyschmittstudios.Halflit.Helper"

@objc public protocol HelperProtocol {
    /// JSON `HelperConfig`. The helper keeps every feature off until it gets a valid one.
    func configure(_ config: Data, reply: @escaping (Bool) -> Void)
    /// Replies with JSON `ProbeResult`.
    func probe(feature: String, reply: @escaping (Data) -> Void)
    /// `on` is used by nightShift and trueTone; `level` (0 to 1) by nightShift (warmth),
    /// displayBrightness and keyboardBacklight. Replies with JSON `SetReply`.
    func set(feature: String, on: Bool, level: Double, reply: @escaping (Data) -> Void)
    /// Replies with JSON `SetReply`.
    func restore(feature: String, reply: @escaping (Data) -> Void)
}

public struct HelperConfig: Equatable, Codable, Sendable {
    public var switches: KillSwitches
    /// Originals the app remembers from a helper process that has since stopped.
    public var originals: [Feature: FeatureValue]

    public init(switches: KillSwitches, originals: [Feature: FeatureValue] = [:]) {
        self.switches = switches
        self.originals = originals
    }
}

public struct SetReply: Equatable, Codable, Sendable {
    public var outcome: Outcome
    /// The value the feature had before Halflit first changed it, while a restore is still owed.
    public var original: FeatureValue?
}

/// The object the helper exports. Validates everything that crosses XPC before the bridge sees it.
public final class HelperService: NSObject, HelperProtocol, @unchecked Sendable {
    /// Larger config payloads are rejected unread.
    static let maxConfigBytes = 4096

    private let lock = NSLock()
    private let bridge: PrivateBridge
    private let log: (String) -> Void

    /// - Parameter log: receives one line per set or restore: the feature name and its outcome, nothing else.
    public init(bridge: PrivateBridge, log: @escaping (String) -> Void = { _ in }) {
        self.bridge = bridge
        self.log = log
        bridge.switches = .allOff
    }

    public func configure(_ config: Data, reply: @escaping (Bool) -> Void) {
        guard config.count <= Self.maxConfigBytes, let config = try? JSONDecoder().decode(HelperConfig.self, from: config) else {
            return reply(false)
        }
        lock.withLock {
            bridge.switches = config.switches
            bridge.seedOriginals(config.originals) // drops values that are out of range or of the wrong kind
        }
        reply(true)
    }

    public func probe(feature: String, reply: @escaping (Data) -> Void) {
        guard let feature = Feature(rawValue: feature) else { return reply(Data()) }
        reply(encode(lock.withLock { bridge.probe(feature) }))
    }

    public func set(feature: String, on: Bool, level: Double, reply: @escaping (Data) -> Void) {
        guard let feature = Feature(rawValue: feature) else { return reply(Data()) }
        let value: FeatureValue = switch feature {
        case .nightShift: .nightShift(on: on, strength: level)
        case .trueTone: .toggle(on)
        case .displayBrightness, .keyboardBacklight: .level(level)
        }
        // The bridge rejects NaN, infinity and anything outside 0 to 1 before any call.
        finish(feature, reply) { bridge.set(feature, to: value) }
    }

    public func restore(feature: String, reply: @escaping (Data) -> Void) {
        guard let feature = Feature(rawValue: feature) else { return reply(Data()) }
        finish(feature, reply) { bridge.restore(feature) }
    }

    private func finish(_ feature: Feature, _ reply: (Data) -> Void, _ work: () -> Outcome) {
        let result = lock.withLock { SetReply(outcome: work(), original: bridge.originals[feature]) }
        log("\(feature.rawValue): \(result.outcome.reason)")
        reply(encode(result))
    }

    private func encode(_ value: some Encodable) -> Data { (try? JSONEncoder().encode(value)) ?? Data() }
}

/// Who may connect to the helper.
public enum HelperTrust {
    /// True when the connecting process's executable sits in Contents/MacOS of the app bundle that
    /// contains the helper (Halflit.app/Contents/XPCServices/HalflitHelper.xpc/Contents/MacOS/HalflitHelper).
    public static func peerIsOurApp(peerExecutable: String, helperExecutable: String) -> Bool {
        var contents = URL(fileURLWithPath: helperExecutable).standardizedFileURL
        for _ in 0..<5 { contents.deleteLastPathComponent() }
        guard contents.lastPathComponent == "Contents", contents.deletingLastPathComponent().pathExtension == "app" else {
            return false
        }
        let peer = URL(fileURLWithPath: peerExecutable).standardizedFileURL
        return peer.deletingLastPathComponent().path == contents.appendingPathComponent("MacOS").path
    }

    /// The code-signing requirement for peers once the helper is signed with a team ID: same team, Apple-issued
    /// certificate. Nil for an unsigned or ad-hoc build, or a team ID that is not plain letters and digits.
    public static func requirement(teamID: String?) -> String? {
        guard let teamID, !teamID.isEmpty, teamID.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return nil }
        return "anchor apple generic and certificate leaf[subject.OU] = \"\(teamID)\""
    }
}
