import XCTest
@testable import PrivateBridge

final class PrivateBridgeTests: XCTestCase {
    let runtime = FakeRuntime()
    let slept = Box<TimeInterval>(0)

    func bridge(switches: KillSwitches = KillSwitches(), verified: [Feature: Set<String>] = [:]) -> PrivateBridge {
        let slept = slept
        return PrivateBridge(runtime: runtime, switches: switches, verifiedBuilds: verified) { slept.value += $0 }
    }

    override func tearDown() {
        XCTAssertEqual(runtime.unguarded, [], "a selector was called without responds(to:) being true")
    }

    // MARK: Probes

    func testProbeReportsUntestedWithBuildWhenNoSpikeHasPassed() {
        for feature in Feature.allCases {
            let result = bridge().probe(feature)
            XCTAssertEqual(result, ProbeResult(feature: feature, capability: .untested, macOSBuild: "Version 27.3 (Build 27D100)"))
        }
        XCTAssertEqual(runtime.writes, [], "a probe never writes")
    }

    func testProbeReportsAvailableOnlyOnAVerifiedBuild() {
        let bridge = bridge(verified: [.trueTone: [runtime.osBuild]])
        XCTAssertEqual(bridge.probe(.trueTone).capability, .available)
        XCTAssertEqual(bridge.probe(.nightShift).capability, .untested)
        runtime.osBuild = "Version 27.4 (Build 27E1)"
        XCTAssertEqual(bridge.probe(.trueTone).capability, .untested)
    }

    func testMissingFrameworkIsUnavailableAndNothingIsCalled() {
        runtime.frameworks = []
        for feature in Feature.allCases {
            guard case .unavailable(let reason) = bridge().probe(feature).capability else { return XCTFail("\(feature)") }
            XCTAssertTrue(reason.contains("did not load"), reason)
            XCTAssertEqual(bridge().set(feature, to: Self.target(feature)), .unavailable(reason))
        }
        XCTAssertEqual(runtime.reads + runtime.writes, [])
    }

    func testMissingClassIsUnavailableAndNothingIsCalled() {
        runtime.missingClasses = ["CBBlueLightClient", "CBTrueToneClient", "BrightnessSystemClient"]
        runtime.missingFunctions = ["DisplayServicesSetBrightness"]
        let reasons: [Feature: String] = [
            .nightShift: "CBBlueLightClient is missing", .trueTone: "CBTrueToneClient is missing",
            .displayBrightness: "DisplayServicesSetBrightness is missing", .keyboardBacklight: "BrightnessSystemClient is missing"
        ]
        for feature in Feature.allCases {
            XCTAssertEqual(bridge().probe(feature).capability, .unavailable(reason: reasons[feature]!))
            XCTAssertEqual(bridge().set(feature, to: Self.target(feature)), .unavailable(reasons[feature]!))
        }
        XCTAssertEqual(runtime.reads + runtime.writes, [])
    }

    func testMissingSelectorIsUnavailableAndNothingIsCalled() {
        let cases: [(Feature, String)] = [
            (.nightShift, "setStrength:commit:"), (.nightShift, "getBlueLightStatus:"), (.trueTone, "setEnabled:"),
            (.trueTone, "supported"), (.keyboardBacklight, "setProperty:withKey:keyboardID:"),
            (.keyboardBacklight, "copyKeyboardBacklightIDs")
        ]
        for (feature, selector) in cases {
            runtime.missingSelectors = [selector]
            guard case .unavailable(let reason) = bridge().probe(feature).capability else { return XCTFail(selector) }
            XCTAssertTrue(reason.hasSuffix("does not respond to \(selector)"), reason)
            XCTAssertEqual(bridge().set(feature, to: Self.target(feature)), .unavailable(reason))
        }
        XCTAssertEqual(runtime.reads + runtime.writes, [])
    }

    func testHardwareWithoutTheFeatureIsUnavailable() {
        runtime.trueToneSupported = false
        runtime.keyboardIDs = []
        runtime.builtIn = nil
        XCTAssertEqual(bridge().probe(.trueTone).capability, .unavailable(reason: "This Mac has no True Tone display"))
        XCTAssertEqual(bridge().probe(.keyboardBacklight).capability, .unavailable(reason: "This Mac has no backlit built-in keyboard"))
        XCTAssertEqual(bridge().probe(.displayBrightness).capability, .unavailable(reason: "This Mac has no built-in display"))
        XCTAssertEqual(bridge().set(.trueTone, to: .toggle(false)), .unavailable("This Mac has no True Tone display"))
        XCTAssertEqual(runtime.writes, [])
    }

    // MARK: Kill switches

    func testKillSwitchStopsEveryCallIncludingProbes() {
        let bridge = bridge(switches: .allOff)
        for feature in Feature.allCases {
            XCTAssertEqual(bridge.probe(feature).capability, .unavailable(reason: "Turned off in Settings"))
            XCTAssertEqual(bridge.set(feature, to: Self.target(feature)), .disabled)
            XCTAssertEqual(bridge.restore(feature), .disabled)
        }
        XCTAssertFalse(runtime.touched)
    }

    func testKillSwitchIsPerFeature() {
        let bridge = bridge(switches: KillSwitches(disabled: [.nightShift]))
        XCTAssertEqual(bridge.set(.nightShift, to: .nightShift(on: true, strength: 1)), .disabled)
        XCTAssertEqual(bridge.set(.trueTone, to: .toggle(false)), .verified)
        XCTAssertFalse(runtime.nightShiftOn)
    }

    func testKillSwitchesRoundTripAsCodable() throws {
        let switches = KillSwitches(disabled: [.keyboardBacklight, .trueTone])
        XCTAssertEqual(try JSONDecoder().decode(KillSwitches.self, from: JSONEncoder().encode(switches)), switches)
    }

    // MARK: Set and read-back

    static func target(_ feature: Feature) -> FeatureValue {
        switch feature {
        case .nightShift: .nightShift(on: true, strength: 0.9)
        case .trueTone: .toggle(false)
        case .displayBrightness: .level(0.3)
        case .keyboardBacklight: .level(0.1)
        }
    }

    func testSetIsVerifiedByReadBackForEveryFeature() {
        let bridge = bridge()
        for feature in Feature.allCases {
            XCTAssertEqual(bridge.set(feature, to: Self.target(feature)), .verified, "\(feature)")
        }
        XCTAssertTrue(runtime.nightShiftOn)
        XCTAssertEqual(runtime.strength, 0.9)
        XCTAssertFalse(runtime.trueToneOn)
        XCTAssertEqual(runtime.brightness, 0.3)
        XCTAssertEqual(runtime.keyboard, 0.1)
        XCTAssertTrue(runtime.writes.contains("setProperty:withKey:keyboardID: KeyboardBacklightBrightness 7"))
        XCTAssertEqual(slept.value, 0)
        XCTAssertEqual(bridge.degraded, [:])
    }

    func testLateChangeIsFoundByPolling() {
        runtime.lag = 4
        XCTAssertEqual(bridge().set(.displayBrightness, to: .level(0.3)), .verified)
        XCTAssertEqual(runtime.writes.count, 1)
        XCTAssertLessThanOrEqual(slept.value, 1.0)
        XCTAssertGreaterThan(slept.value, 0)
    }

    func testReadBackMismatchRetriesOnceThenDegrades() {
        runtime.dropWrites = .max
        let bridge = bridge()
        XCTAssertEqual(bridge.set(.displayBrightness, to: .level(0.3)), .degraded("displayBrightness did not keep the new value"))
        XCTAssertEqual(runtime.writes.count, 2, "one write and one retry")
        XCTAssertEqual(slept.value, 2.0, accuracy: 0.001, "one second of polling per write")
        XCTAssertEqual(runtime.brightness, 0.8)
        XCTAssertEqual(bridge.probe(.displayBrightness).degraded, "displayBrightness did not keep the new value")
    }

    func testMismatchDegradesEveryFeature() {
        for feature in Feature.allCases {
            runtime.dropWrites = .max
            XCTAssertEqual(bridge().set(feature, to: Self.target(feature)), .degraded("\(feature.rawValue) did not keep the new value"))
        }
    }

    func testRetryThatSticksIsVerifiedAndClearsDegraded() {
        let bridge = bridge()
        runtime.dropWrites = .max
        _ = bridge.set(.trueTone, to: .toggle(false))
        XCTAssertNotNil(bridge.degraded[.trueTone])

        runtime.dropWrites = 1
        runtime.writes = []
        XCTAssertEqual(bridge.set(.trueTone, to: .toggle(false)), .verified)
        XCTAssertEqual(runtime.writes.count, 2)
        XCTAssertNil(bridge.degraded[.trueTone])
    }

    // MARK: Range checks

    func testOutOfRangeReadsAreRejectedAsDegradedBeforeAnyWrite() {
        let faults: [(Feature, (FakeRuntime) -> Void)] = [
            (.displayBrightness, { $0.brightness = 1.5 }), (.displayBrightness, { $0.brightness = .nan }),
            (.displayBrightness, { $0.brightness = -0.01 }), (.keyboardBacklight, { $0.keyboard = 3 }),
            (.nightShift, { $0.strength = 2 }), (.nightShift, { $0.strength = .infinity }),
            (.nightShift, { $0.fromHour = 24 }), (.nightShift, { $0.fromHour = -1 })
        ]
        for (feature, fault) in faults {
            let runtime = FakeRuntime()
            fault(runtime)
            let bridge = PrivateBridge(runtime: runtime) { _ in }
            guard case .degraded(let reason) = bridge.set(feature, to: Self.target(feature)) else { return XCTFail("\(feature)") }
            XCTAssertTrue(reason.hasSuffix("is out of range"), reason)
            XCTAssertEqual(runtime.writes, [])
            XCTAssertEqual(bridge.originals, [:], "an out-of-range value is never kept as the original")
            XCTAssertEqual(bridge.probe(feature).capability, .unavailable(reason: reason))
            XCTAssertEqual(bridge.probe(feature).degraded, reason)
        }
    }

    func testOutOfRangeReadBackIsDegradedNotVerified() {
        // The write is dropped, and the value read back after the first wait is out of range.
        let runtime = runtime
        runtime.dropWrites = .max
        let bridge = PrivateBridge(runtime: runtime) { _ in runtime.brightness = 7 }
        XCTAssertEqual(bridge.set(.displayBrightness, to: .level(0.3)), .degraded("Display brightness is out of range"))
        XCTAssertEqual(runtime.writes.count, 1, "no retry after an out-of-range read")
    }

    func testInvalidRequestsAreRejectedBeforeAnyCall() {
        let bad: [(Feature, FeatureValue)] = [
            (.displayBrightness, .level(1.01)), (.displayBrightness, .level(-0.1)), (.displayBrightness, .level(.nan)),
            (.keyboardBacklight, .level(.infinity)), (.keyboardBacklight, .toggle(true)),
            (.nightShift, .nightShift(on: true, strength: 1.5)), (.nightShift, .level(0.5)), (.trueTone, .level(1))
        ]
        for (feature, value) in bad {
            guard case .invalid = bridge().set(feature, to: value) else { return XCTFail("\(feature) \(value)") }
        }
        XCTAssertFalse(runtime.touched)
    }

    // MARK: Snapshot and restore

    func testOriginalIsRecordedOnFirstChangeOnlyAndRestored() {
        let bridge = bridge()
        XCTAssertEqual(bridge.restore(.displayBrightness), .unchanged)
        XCTAssertFalse(runtime.touched)

        XCTAssertEqual(bridge.set(.displayBrightness, to: .level(0.5)), .verified)
        XCTAssertEqual(bridge.set(.displayBrightness, to: .level(0.2)), .verified)
        XCTAssertEqual(bridge.set(.nightShift, to: .nightShift(on: true, strength: 1)), .verified)
        XCTAssertEqual(bridge.originals[.displayBrightness]?.matches(.level(0.8)), true)
        XCTAssertEqual(bridge.originals[.nightShift], .nightShift(on: false, strength: 0.5))

        XCTAssertEqual(bridge.restore(.displayBrightness), .verified)
        XCTAssertEqual(bridge.restore(.nightShift), .verified)
        XCTAssertEqual(runtime.brightness, 0.8, accuracy: 0.001)
        XCTAssertFalse(runtime.nightShiftOn)
        XCTAssertEqual(runtime.strength, 0.5)
        XCTAssertEqual(bridge.originals, [:])
    }

    func testRestoreThatDoesNotStickKeepsTheOriginalForLater() {
        let bridge = bridge()
        XCTAssertEqual(bridge.set(.keyboardBacklight, to: .level(0)), .verified)
        runtime.dropWrites = .max
        XCTAssertEqual(bridge.restore(.keyboardBacklight), .degraded("keyboardBacklight did not keep the new value"))
        XCTAssertNotNil(bridge.originals[.keyboardBacklight])
        runtime.dropWrites = 0
        XCTAssertEqual(bridge.restore(.keyboardBacklight), .verified)
        XCTAssertEqual(runtime.keyboard, 0.6, accuracy: 0.001)
    }

    func testSeededOriginalsAreValidatedAndNeverReplaceRecordedOnes() {
        let bridge = bridge()
        XCTAssertEqual(bridge.set(.trueTone, to: .toggle(false)), .verified)
        bridge.seedOriginals([.trueTone: .toggle(false), .displayBrightness: .level(9), .keyboardBacklight: .level(0.4),
                              .nightShift: .toggle(true)])
        XCTAssertEqual(bridge.originals, [.trueTone: .toggle(true), .keyboardBacklight: .level(0.4)])
    }

    // MARK: Parsing

    func testInt32ReadsLittleEndian() {
        XCTAssertEqual(int32([0, 0x17, 0, 0, 0], at: 1), 23)
        XCTAssertEqual(int32([0xFF, 0xFF, 0xFF, 0xFF], at: 0), -1)
    }
}
