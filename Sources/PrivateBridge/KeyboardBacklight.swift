import Foundation

/// Built-in keyboard backlight. Experimental: the working write path has changed between macOS versions
/// (docs/SPEC.md 2.2), so the level is read through KeyboardBrightnessClient and written as the
/// "KeyboardBacklightBrightness" property on BrightnessSystemClient, and every write is read back.
struct KeyboardBacklightDriver: FeatureDriver {
    static let readerClass = "KeyboardBrightnessClient"
    static let readerSelectors = ["copyKeyboardBacklightIDs", "brightnessForKeyboard:"]
    static let writerClass = "BrightnessSystemClient"
    static let writerSelectors = ["setProperty:withKey:keyboardID:"]
    static let propertyKey = "KeyboardBacklightBrightness"

    func check(_ runtime: PrivateRuntime) throws(Outcome) {
        _ = try runtime.client(Self.readerClass, selectors: Self.readerSelectors)
        _ = try runtime.client(Self.writerClass, selectors: Self.writerSelectors)
    }

    // UNVERIFIED ON HARDWARE
    private func keyboard(_ runtime: PrivateRuntime) throws(Outcome) -> (reader: PrivateReceiver, id: UInt64) {
        let reader = try runtime.client(Self.readerClass, selectors: Self.readerSelectors)
        guard case .object(let list)? = reader.call("copyKeyboardBacklightIDs", .getObject),
              let id = (list as? [NSNumber])?.first else {
            throw .unavailable("This Mac has no backlit built-in keyboard")
        }
        return (reader, id.uint64Value)
    }

    // UNVERIFIED ON HARDWARE
    func read(_ runtime: PrivateRuntime) throws(Outcome) -> FeatureValue {
        let (reader, id) = try keyboard(runtime)
        guard case .float(let level)? = reader.call("brightnessForKeyboard:", .floatForID(id)) else {
            throw .degraded("Keyboard backlight could not be read")
        }
        guard (0...1).contains(level) else { throw .degraded("Keyboard backlight is out of range") }
        return .level(Double(level))
    }

    // UNVERIFIED ON HARDWARE
    func write(_ value: FeatureValue, _ runtime: PrivateRuntime) throws(Outcome) {
        guard case .level(let level) = value, value.isValid(for: .keyboardBacklight) else {
            throw .invalid("Not a backlight value")
        }
        let id = try keyboard(runtime).id
        let writer = try runtime.client(Self.writerClass, selectors: Self.writerSelectors)
        // Some write paths report success and are dropped, so the result is ignored: only the read-back counts.
        _ = writer.call("setProperty:withKey:keyboardID:", .setProperty(NSNumber(value: Float(level)), Self.propertyKey, id))
    }
}
