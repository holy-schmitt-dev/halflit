import Foundation

/// One private feature: check the symbols, read the state, write a state.
protocol FeatureDriver {
    /// Loads the framework and checks every class, selector and function the feature uses.
    /// Throws `.unavailable` when one is missing.
    func check(_ runtime: PrivateRuntime) throws(Outcome)
    /// Reads the current state. Throws `.degraded` when a value is out of range.
    func read(_ runtime: PrivateRuntime) throws(Outcome) -> FeatureValue
    /// Writes a state. Success is decided by the caller's read-back, never here.
    func write(_ value: FeatureValue, _ runtime: PrivateRuntime) throws(Outcome)
}

/// Probes, sets and restores the private features, with kill switches, range checks and read-back
/// verification. Runs inside the helper process. Not thread-safe: the helper serializes access.
public final class PrivateBridge {
    /// Read-back polls: 10 reads, 0.1 s apart, so up to one second per write.
    static let pollCount = 10
    static let pollInterval: TimeInterval = 0.1

    private let runtime: PrivateRuntime
    private let verifiedBuilds: [Feature: Set<String>]
    private let sleep: (TimeInterval) -> Void

    public var switches: KillSwitches
    /// Each feature's value from just before Halflit first changed it.
    public private(set) var originals: [Feature: FeatureValue] = [:]
    public private(set) var degraded: [Feature: String] = [:]

    /// - Parameter verifiedBuilds: macOS build strings on which a feature passed its hardware spike
    ///   (docs/spikes.md). Empty until a spike passes, so probes report `untested` at best.
    public init(runtime: PrivateRuntime, switches: KillSwitches = KillSwitches(),
                verifiedBuilds: [Feature: Set<String>] = [:],
                sleep: @escaping (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) }) {
        self.runtime = runtime
        self.switches = switches
        self.verifiedBuilds = verifiedBuilds
        self.sleep = sleep
    }

    private func driver(for feature: Feature) -> FeatureDriver {
        switch feature {
        case .nightShift: NightShiftDriver()
        case .trueTone: TrueToneDriver()
        case .displayBrightness: DisplayBrightnessDriver()
        case .keyboardBacklight: KeyboardBacklightDriver()
        }
    }

    public func probe(_ feature: Feature) -> ProbeResult {
        let build = runtime.osBuild
        guard switches.allows(feature) else {
            return ProbeResult(feature: feature, capability: .unavailable(reason: Outcome.disabled.reason), macOSBuild: build)
        }
        let capability: Capability
        do {
            let driver = driver(for: feature)
            try driver.check(runtime)
            _ = try driver.read(runtime)
            capability = verifiedBuilds[feature]?.contains(build) == true ? .available : .untested
        } catch {
            capability = .unavailable(reason: note(feature, error).reason)
        }
        return ProbeResult(feature: feature, capability: capability, macOSBuild: build, degraded: degraded[feature])
    }

    /// Sets a feature and returns `.verified` only after a read-back matched.
    public func set(_ feature: Feature, to value: FeatureValue) -> Outcome {
        guard switches.allows(feature) else { return .disabled }
        guard value.isValid(for: feature) else { return .invalid("Value is out of range for \(feature.rawValue)") }
        do {
            let driver = driver(for: feature)
            try driver.check(runtime)
            let current = try driver.read(runtime)
            if originals[feature] == nil { originals[feature] = current }
            try apply(value, to: feature, driver)
            return .verified
        } catch {
            return note(feature, error)
        }
    }

    /// Puts back the value the feature had before Halflit first changed it.
    public func restore(_ feature: Feature) -> Outcome {
        guard switches.allows(feature) else { return .disabled }
        guard let original = originals[feature] else { return .unchanged }
        do {
            let driver = driver(for: feature)
            try driver.check(runtime)
            try apply(original, to: feature, driver)
            originals[feature] = nil
            return .verified
        } catch {
            return note(feature, error)
        }
    }

    /// Takes over originals recorded by an earlier helper process. Never replaces one this process recorded.
    public func seedOriginals(_ seed: [Feature: FeatureValue]) {
        for (feature, value) in seed where originals[feature] == nil && value.isValid(for: feature) {
            originals[feature] = value
        }
    }

    /// Write, poll the read-back for up to a second, retry once, then give up as degraded.
    private func apply(_ value: FeatureValue, to feature: Feature, _ driver: FeatureDriver) throws(Outcome) {
        for _ in 0..<2 {
            try driver.write(value, runtime)
            for _ in 0..<Self.pollCount {
                if try driver.read(runtime).matches(value) {
                    degraded[feature] = nil
                    return
                }
                sleep(Self.pollInterval)
            }
        }
        throw .degraded("\(feature.rawValue) did not keep the new value")
    }

    private func note(_ feature: Feature, _ outcome: Outcome) -> Outcome {
        if case .degraded(let reason) = outcome { degraded[feature] = reason }
        return outcome
    }
}
