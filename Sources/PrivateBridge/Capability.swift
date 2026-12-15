import Foundation

/// The features that need a private framework. Nothing outside PrivateBridge touches one (docs/SPEC.md 2.4).
public enum Feature: String, Codable, CaseIterable, Sendable {
    case nightShift, trueTone, displayBrightness, keyboardBacklight
}

/// What a probe found.
public enum Capability: Equatable, Codable, Sendable {
    /// The classes and selectors are present, reads are in range, and this macOS build passed a hardware spike.
    case available
    case unavailable(reason: String)
    /// The classes and selectors are present and reads are in range, but this macOS build has not passed a spike.
    case untested
}

public struct ProbeResult: Equatable, Codable, Sendable {
    public var feature: Feature
    public var capability: Capability
    /// The macOS version and build string, for bug reports.
    public var macOSBuild: String
    /// Why the feature is degraded (a set did not stick, a read was out of range, or the helper kept stopping).
    public var degraded: String?

    public init(feature: Feature, capability: Capability, macOSBuild: String, degraded: String? = nil) {
        self.feature = feature
        self.capability = capability
        self.macOSBuild = macOSBuild
        self.degraded = degraded
    }
}

/// Per-feature kill switches. A disabled feature makes no private call at all, probes included.
public struct KillSwitches: Equatable, Codable, Sendable {
    public var disabled: Set<Feature>

    public init(disabled: Set<Feature> = []) { self.disabled = disabled }

    public static let allOff = KillSwitches(disabled: Set(Feature.allCases))

    public func allows(_ feature: Feature) -> Bool { !disabled.contains(feature) }
}

/// A feature's state. Levels and strength are 0 to 1.
public enum FeatureValue: Equatable, Codable, Sendable {
    /// True Tone.
    case toggle(Bool)
    /// Display brightness or keyboard backlight.
    case level(Double)
    case nightShift(on: Bool, strength: Double)

    /// How far a read-back level may sit from the level that was set (hardware steps are coarse).
    static let tolerance = 0.02

    /// Right kind of value for the feature, and in range. NaN and infinity fail.
    public func isValid(for feature: Feature) -> Bool {
        switch (feature, self) {
        case (.trueTone, .toggle): true
        case (.displayBrightness, .level(let level)), (.keyboardBacklight, .level(let level)): (0...1).contains(level)
        case (.nightShift, .nightShift(_, let strength)): (0...1).contains(strength)
        default: false
        }
    }

    func matches(_ other: FeatureValue) -> Bool {
        switch (self, other) {
        case let (.toggle(a), .toggle(b)): a == b
        case let (.level(a), .level(b)): abs(a - b) <= Self.tolerance
        case let (.nightShift(a, s), .nightShift(b, t)): a == b && abs(s - t) <= Self.tolerance
        default: false
        }
    }
}

/// The result of a set or restore. Only `verified` means the system now holds the value.
public enum Outcome: Error, Equatable, Codable, Sendable {
    /// The value was written and a read-back matched it.
    case verified
    /// Restore was asked for a feature Halflit never changed. Nothing was called.
    case unchanged
    /// The feature's kill switch is off. Nothing was called.
    case disabled
    /// The request was rejected before any call.
    case invalid(String)
    case unavailable(String)
    /// The value did not stick after a retry, or a read was out of range.
    case degraded(String)

    var reason: String {
        switch self {
        case .verified: "Verified"
        case .unchanged: "Nothing to restore"
        case .disabled: "Turned off in Settings"
        case .invalid(let reason), .unavailable(let reason), .degraded(let reason): reason
        }
    }
}
