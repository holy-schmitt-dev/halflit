import Foundation

/// Built-in display brightness through the DisplayServices framework's C functions (dlopen and dlsym).
/// Other displays are not handled yet.
struct DisplayBrightnessDriver: FeatureDriver {
    static let framework = "DisplayServices"
    static let getter = "DisplayServicesGetBrightness"
    static let setter = "DisplayServicesSetBrightness"

    private func display(_ runtime: PrivateRuntime) throws(Outcome) -> UInt32 {
        guard runtime.load(framework: Self.framework) else { throw .unavailable("\(Self.framework) did not load") }
        for symbol in [Self.getter, Self.setter] where !runtime.hasFunction(symbol, framework: Self.framework) {
            throw .unavailable("\(symbol) is missing")
        }
        guard let display = runtime.builtInDisplayID() else { throw .unavailable("This Mac has no built-in display") }
        return display
    }

    func check(_ runtime: PrivateRuntime) throws(Outcome) { _ = try display(runtime) }

    // UNVERIFIED ON HARDWARE
    func read(_ runtime: PrivateRuntime) throws(Outcome) -> FeatureValue {
        let display = try display(runtime)
        guard let result = runtime.getFloat(Self.getter, framework: Self.framework, display: display), result.status == 0 else {
            throw .degraded("Display brightness could not be read")
        }
        guard (0...1).contains(result.value) else { throw .degraded("Display brightness is out of range") }
        return .level(Double(result.value))
    }

    // UNVERIFIED ON HARDWARE
    func write(_ value: FeatureValue, _ runtime: PrivateRuntime) throws(Outcome) {
        guard case .level(let level) = value, value.isValid(for: .displayBrightness) else {
            throw .invalid("Not a brightness value")
        }
        let display = try display(runtime)
        // The status is ignored on purpose: only the read-back decides whether the change took.
        _ = runtime.setFloat(Self.setter, framework: Self.framework, display: display, value: Float(level))
    }
}
