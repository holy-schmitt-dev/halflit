import Foundation

/// Counts helper crashes per feature. Three within ten minutes mark the feature degraded until `reset`.
public struct CrashTracker: Sendable {
    public static let limit = 3
    public static let window: TimeInterval = 600

    private var crashes: [Feature: [Date]] = [:]
    public private(set) var degraded: Set<Feature> = []

    public init() {}

    public mutating func record(_ feature: Feature, at now: Date) {
        let recent = crashes[feature, default: []].filter { now.timeIntervalSince($0) < Self.window } + [now]
        crashes[feature] = recent
        if recent.count >= Self.limit { degraded.insert(feature) }
    }

    public mutating func reset(_ feature: Feature) {
        crashes[feature] = nil
        degraded.remove(feature)
    }
}

/// A connection to the helper. Tests use a fake.
public protocol HelperTransport: AnyObject {
    /// The helper's proxy. `onError` runs instead of the reply when the helper stops or the connection breaks.
    func proxy(onError: @escaping @Sendable (Error) -> Void) -> HelperProtocol?
    func invalidate()
}

/// The real connection to the bundled XPC service. launchd starts the helper on the first message.
public final class XPCTransport: HelperTransport {
    private let connection: NSXPCConnection

    public init(serviceName: String = helperServiceName) {
        connection = NSXPCConnection(serviceName: serviceName)
        connection.remoteObjectInterface = NSXPCInterface(with: HelperProtocol.self)
        connection.resume()
    }

    public func proxy(onError: @escaping @Sendable (Error) -> Void) -> HelperProtocol? {
        connection.remoteObjectProxyWithErrorHandler(onError) as? HelperProtocol
    }

    public func invalidate() { connection.invalidate() }
}

/// The app's side of the helper. A helper crash never reaches the scheduler: the call that was in flight
/// fails, the connection is dropped, and the next call opens a new one, which starts a fresh helper.
/// A feature whose calls crash the helper three times in ten minutes is marked degraded and left alone.
public final class HelperClient: @unchecked Sendable {
    private let lock = NSLock()
    private let makeTransport: () -> HelperTransport
    private let now: () -> Date
    private var transport: HelperTransport?
    private var generation = 0
    private var tracker = CrashTracker()
    private var switches: KillSwitches
    private var originals: [Feature: FeatureValue] = [:]

    public init(switches: KillSwitches, now: @escaping () -> Date = Date.init,
                makeTransport: @escaping () -> HelperTransport = { XPCTransport() }) {
        self.switches = switches
        self.now = now
        self.makeTransport = makeTransport
    }

    /// The originals the helper last reported, so a new helper can still restore them.
    public var rememberedOriginals: [Feature: FeatureValue] { lock.withLock { originals } }

    public var crashDegraded: Set<Feature> { lock.withLock { tracker.degraded } }

    /// Applies new kill switches. The next call opens a new connection configured with them.
    public func update(switches: KillSwitches) {
        lock.withLock {
            self.switches = switches
            dropTransport()
        }
    }

    /// Clears a feature's crash count, for when the user turns it back on.
    public func resetCrashes(for feature: Feature) { lock.withLock { tracker.reset(feature) } }

    public func probe(_ feature: Feature, completion: @escaping @Sendable (ProbeResult) -> Void) {
        send(feature, ProbeResult.self, { $0.probe(feature: feature.rawValue, reply: $1) }) { result in
            switch result {
            case .success(let probe) where probe.feature == feature: completion(probe)
            case .success: completion(Self.failedProbe(feature, .degraded(Self.badReply)))
            case .failure(let outcome): completion(Self.failedProbe(feature, outcome))
            }
        }
    }

    public func set(_ feature: Feature, to value: FeatureValue, completion: @escaping @Sendable (Outcome) -> Void) {
        guard value.isValid(for: feature) else { return completion(.invalid("Value is out of range for \(feature.rawValue)")) }
        let (on, level): (Bool, Double) = switch value {
        case .toggle(let on): (on, 0)
        case .level(let level): (true, level)
        case .nightShift(let on, let strength): (on, strength)
        }
        change(feature, { $0.set(feature: feature.rawValue, on: on, level: level, reply: $1) }, completion)
    }

    public func restore(_ feature: Feature, completion: @escaping @Sendable (Outcome) -> Void) {
        change(feature, { $0.restore(feature: feature.rawValue, reply: $1) }, completion)
    }

    private func change(_ feature: Feature, _ body: (HelperProtocol, @escaping (Data) -> Void) -> Void,
                        _ completion: @escaping @Sendable (Outcome) -> Void) {
        send(feature, SetReply.self, body) { [self] result in
            switch result {
            case .success(let reply):
                // The helper's reply is input too: keep an original only if it is valid for the feature.
                lock.withLock { originals[feature] = reply.original.flatMap { $0.isValid(for: feature) ? $0 : nil } }
                completion(reply.outcome)
            case .failure(let outcome):
                completion(outcome)
            }
        }
    }

    private static let badReply = "The helper sent a reply Halflit could not read"

    private static func failedProbe(_ feature: Feature, _ outcome: Outcome) -> ProbeResult {
        var degraded: String?
        if case .degraded(let reason) = outcome { degraded = reason }
        return ProbeResult(feature: feature, capability: .unavailable(reason: outcome.reason),
                           macOSBuild: ProcessInfo.processInfo.operatingSystemVersionString, degraded: degraded)
    }

    private func send<Reply: Decodable & Sendable>(
        _ feature: Feature, _ type: Reply.Type,
        _ body: (HelperProtocol, @escaping (Data) -> Void) -> Void,
        completion: @escaping @Sendable (Result<Reply, Outcome>) -> Void
    ) {
        lock.lock()
        guard switches.allows(feature) else {
            lock.unlock()
            return completion(.failure(.disabled))
        }
        guard !tracker.degraded.contains(feature) else {
            lock.unlock()
            return completion(.failure(.degraded("The helper stopped \(CrashTracker.limit) times in 10 minutes during \(feature.rawValue) calls")))
        }
        let isNew = transport == nil
        let current = transport ?? makeTransport()
        transport = current
        if isNew { generation += 1 }
        let generation = generation
        let config = try? JSONEncoder().encode(HelperConfig(switches: switches, originals: originals))
        lock.unlock()

        // Messages on one connection arrive in order, so the helper is configured before the call below.
        // If this message is lost the helper keeps every feature off, and the call's own handler reports it.
        if isNew, let config {
            current.proxy(onError: { _ in })?.configure(config) { _ in }
        }
        let onError: @Sendable (Error) -> Void = { [self] _ in
            let degraded = lock.withLock {
                tracker.record(feature, at: now())
                if self.generation == generation { dropTransport() }
                return tracker.degraded.contains(feature)
            }
            completion(.failure(degraded
                ? .degraded("The helper stopped \(CrashTracker.limit) times in 10 minutes during \(feature.rawValue) calls")
                : .unavailable("The helper stopped during a \(feature.rawValue) call. It starts again on the next change.")))
        }
        guard let helper = current.proxy(onError: onError) else {
            return completion(.failure(.unavailable("The helper could not be reached")))
        }
        body(helper) { data in
            if let reply = try? JSONDecoder().decode(Reply.self, from: data) {
                completion(.success(reply))
            } else {
                completion(.failure(.degraded(Self.badReply)))
            }
        }
    }

    /// Call with the lock held.
    private func dropTransport() {
        transport?.invalidate()
        transport = nil
    }
}
