import Foundation

/// True Tone on/off through CBTrueToneClient in CoreBrightness. The setting is global: on macOS 27 it
/// also affects some external displays.
struct TrueToneDriver: FeatureDriver {
    static let className = "CBTrueToneClient"
    static let selectors = ["supported", "available", "enabled", "setEnabled:"]

    func check(_ runtime: PrivateRuntime) throws(Outcome) {
        _ = try runtime.client(Self.className, selectors: Self.selectors)
    }

    // UNVERIFIED ON HARDWARE
    func read(_ runtime: PrivateRuntime) throws(Outcome) -> FeatureValue {
        let client = try runtime.client(Self.className, selectors: Self.selectors)
        guard case .bool(true)? = client.call("supported", .getBool) else {
            throw .unavailable("This Mac has no True Tone display")
        }
        guard case .bool(true)? = client.call("available", .getBool) else {
            throw .unavailable("True Tone is not available right now")
        }
        guard case .bool(let on)? = client.call("enabled", .getBool) else {
            throw .degraded("True Tone state could not be read")
        }
        return .toggle(on)
    }

    // UNVERIFIED ON HARDWARE
    func write(_ value: FeatureValue, _ runtime: PrivateRuntime) throws(Outcome) {
        guard case .toggle(let on) = value else { throw .invalid("Not a True Tone value") }
        let client = try runtime.client(Self.className, selectors: Self.selectors)
        // The daemon applies the change a moment later; only the read-back decides whether it took.
        _ = client.call("setEnabled:", .setBool(on))
    }
}
