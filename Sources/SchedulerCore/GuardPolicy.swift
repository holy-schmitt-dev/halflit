import Foundation

/// Something that says "don't interrupt now" (docs/SPEC.md 6.6). PlatformKit reads them; this file
/// only decides what to do with them.
public enum GuardSignal: String, Codable, CaseIterable, Comparable, Sendable {
    /// An app is fullscreen on the active space.
    case fullscreen
    /// A presentation or call app keeps the display awake.
    case presenting
    /// A known screen sharing process is running.
    case screenSharing
    /// A camera is in use by some app.
    case camera
    /// A microphone is in use while a call app is running.
    case microphone

    public var displayName: String {
        switch self {
        case .fullscreen: "Fullscreen app"
        case .presenting: "Presenting"
        case .screenSharing: "Screen sharing"
        case .camera: "Camera on"
        case .microphone: "Call"
        }
    }

    public static func < (lhs: GuardSignal, rhs: GuardSignal) -> Bool {
        allCases.firstIndex(of: lhs)! < allCases.firstIndex(of: rhs)!
    }
}

/// What the guard tells the engine to do with the changes it wants to make.
public enum GuardDecision: Hashable, Sendable {
    /// Nothing differs from what the system shows.
    case nothingPending
    /// Apply these changes now.
    case apply(Scene)
    /// Do not apply yet. Check the signals again at `retryAt`. `deadline` is when the switch applies
    /// anyway (nil for no limit).
    case deferred(signals: Set<GuardSignal>, retryAt: Date, deadline: Date?)
    /// The maximum deferral passed, or the user chose "apply anyway": apply these changes even though
    /// a signal is still on.
    case applyAnyway(Scene)

    /// The changes to make now, if any.
    public var toApply: Scene? {
        switch self {
        case .apply(let scene), .applyAnyway(let scene): scene
        case .nothingPending, .deferred: nil
        }
    }

    /// A hold describing a deferral, for display ("Held: Camera on"). Nil when not deferred.
    public var hold: Hold? {
        guard case .deferred(let signals, _, _) = self else { return nil }
        return Hold(reason: .guardSignal(signals.sorted().map(\.displayName).joined(separator: ", ")))
    }
}

/// When the guard started holding a switch back. Persist it with the rest of the engine state so a
/// relaunch keeps counting toward the maximum deferral.
public struct GuardState: Codable, Hashable, Sendable {
    /// Nil when nothing is deferred.
    public var deferredSince: Date?

    public init(deferredSince: Date? = nil) { self.deferredSince = deferredSince }
}

/// Defers a pending switch while any guard signal is on, checks again every `retryInterval`, applies
/// as soon as the signals clear, and applies anyway once a switch has waited `maxDeferral`.
///
/// A deferral that spans several rule firings applies only the latest desired state, because the
/// caller passes the changes wanted at the moment of each check.
public struct GuardPolicy: Codable, Hashable, Sendable {
    public static let retryInterval: TimeInterval = 60
    public static let defaultMaxDeferral: TimeInterval = 2 * 3_600

    /// The longest a switch waits; nil waits as long as a signal is on.
    public var maxDeferral: TimeInterval?

    public init(maxDeferral: TimeInterval? = GuardPolicy.defaultMaxDeferral) {
        self.maxDeferral = maxDeferral
    }

    private enum CodingKeys: String, CodingKey { case maxDeferral }

    /// A missing `maxDeferral` (an older or hand-edited file) means the 2-hour default; `null` means no limit.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if !c.contains(.maxDeferral) {
            maxDeferral = Self.defaultMaxDeferral
        } else if try c.decodeNil(forKey: .maxDeferral) {
            maxDeferral = nil
        } else {
            maxDeferral = try c.decode(TimeInterval.self, forKey: .maxDeferral)
        }
    }

    /// Writes `null` for no limit so it is not read back as the default.
    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        if let maxDeferral { try c.encode(maxDeferral, forKey: .maxDeferral) } else { try c.encodeNil(forKey: .maxDeferral) }
    }

    /// - Parameters:
    ///   - pending: the changes the engine wants to make now (see `Scene.differences(from:)`).
    ///   - signals: the guard signals that are on now.
    ///   - force: the user pressed "apply anyway".
    public func decide(pending: Scene, signals: Set<GuardSignal>, now: Date, force: Bool = false, state: inout GuardState) -> GuardDecision {
        if pending.isEmpty {
            state.deferredSince = nil
            return .nothingPending
        }
        if signals.isEmpty {
            state.deferredSince = nil
            return .apply(pending)
        }
        if force {
            state.deferredSince = nil
            return .applyAnyway(pending)
        }
        // A clock set backward past the start counts as a fresh start rather than a negative wait.
        let since = state.deferredSince.flatMap { $0 <= now ? $0 : nil } ?? now
        let deadline = maxDeferral.map { since.addingTimeInterval(max(0, $0)) }
        if let deadline, now >= deadline {
            state.deferredSince = nil
            return .applyAnyway(pending)
        }
        state.deferredSince = since
        let retry = now.addingTimeInterval(Self.retryInterval)
        return .deferred(signals: signals, retryAt: deadline.map { min(retry, $0) } ?? retry, deadline: deadline)
    }
}
