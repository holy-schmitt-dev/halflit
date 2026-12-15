import Foundation

/// Night Shift on/off and warmth through CBBlueLightClient in CoreBrightness.
struct NightShiftDriver: FeatureDriver {
    static let className = "CBBlueLightClient"
    static let selectors = ["getBlueLightStatus:", "getStrength:", "setEnabled:", "setStrength:commit:"]

    func check(_ runtime: PrivateRuntime) throws(Outcome) {
        _ = try runtime.client(Self.className, selectors: Self.selectors)
    }

    // UNVERIFIED ON HARDWARE
    func read(_ runtime: PrivateRuntime) throws(Outcome) -> FeatureValue {
        let client = try runtime.client(Self.className, selectors: Self.selectors)

        // Our own reading of the status struct, by byte offset (little-endian, arm64 alignment):
        //   0 active (BOOL)   1 enabled (BOOL)   2 sun schedule permitted (BOOL)   4 mode (int, 0 to 2)
        //   8 from hour   12 from minute   16 to hour   20 to minute (ints)
        //   24 disable flags (64-bit)   32 available (BOOL)
        guard case .bytes(true, let status)? = client.call("getBlueLightStatus:", .fill(byteCount: 40)), status.count == 40 else {
            throw .degraded("Night Shift status could not be read")
        }
        let flags = [status[0], status[1], status[2], status[32]]
        guard flags.allSatisfy({ $0 <= 1 }),
              (0...2).contains(int32(status, at: 4)),
              (0...23).contains(int32(status, at: 8)), (0...59).contains(int32(status, at: 12)),
              (0...23).contains(int32(status, at: 16)), (0...59).contains(int32(status, at: 20)) else {
            throw .degraded("Night Shift status is out of range")
        }

        guard case .bytes(true, let raw)? = client.call("getStrength:", .fill(byteCount: 4)), raw.count == 4 else {
            throw .degraded("Night Shift strength could not be read")
        }
        let strength = Float(bitPattern: UInt32(bitPattern: int32(raw, at: 0)))
        guard (0...1).contains(strength) else { throw .degraded("Night Shift strength is out of range") }

        return .nightShift(on: status[1] == 1, strength: Double(strength))
    }

    // UNVERIFIED ON HARDWARE
    func write(_ value: FeatureValue, _ runtime: PrivateRuntime) throws(Outcome) {
        guard case .nightShift(let on, let strength) = value, value.isValid(for: .nightShift) else {
            throw .invalid("Not a Night Shift value")
        }
        let client = try runtime.client(Self.className, selectors: Self.selectors)
        // Results are ignored on purpose: only the read-back decides whether the change took.
        _ = client.call("setStrength:commit:", .setFloatBool(Float(strength), true))
        _ = client.call("setEnabled:", .setBool(on))
    }
}

/// A little-endian 32-bit integer from a byte buffer.
func int32(_ bytes: [UInt8], at offset: Int) -> Int32 {
    Int32(bitPattern: bytes[offset..<offset + 4].reversed().reduce(UInt32(0)) { $0 << 8 | UInt32($1) })
}
