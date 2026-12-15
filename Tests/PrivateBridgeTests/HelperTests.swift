import XCTest
@testable import PrivateBridge

final class HelperServiceTests: XCTestCase {
    let runtime = FakeRuntime()

    func service() -> (HelperService, Box<[String]>) {
        let lines = Box<[String]>([])
        return (HelperService(bridge: PrivateBridge(runtime: runtime) { _ in }) { lines.value.append($0) }, lines)
    }

    func configure(_ service: HelperService, _ config: HelperConfig = HelperConfig(switches: KillSwitches())) throws {
        let accepted = Box(false)
        service.configure(try JSONEncoder().encode(config)) { accepted.value = $0 }
        XCTAssertTrue(accepted.value)
    }

    func reply(_ call: (@escaping (Data) -> Void) -> Void) throws -> SetReply {
        let data = Box(Data())
        call { data.value = $0 }
        return try JSONDecoder().decode(SetReply.self, from: data.value)
    }

    func testEveryFeatureIsOffUntilConfigured() throws {
        let (service, _) = service()
        for feature in Feature.allCases {
            XCTAssertEqual(try reply { service.set(feature: feature.rawValue, on: true, level: 0.5, reply: $0) }.outcome, .disabled)
        }
        XCTAssertFalse(runtime.touched)
    }

    func testBadConfigIsRejectedAndFeaturesStayOff() throws {
        let (service, _) = service()
        let oversized = Data(repeating: 0x20, count: 5000) + (try JSONEncoder().encode(HelperConfig(switches: KillSwitches())))
        for bad in [Data(), Data("{\"switches\":7}".utf8), oversized] {
            let accepted = Box(true)
            service.configure(bad) { accepted.value = $0 }
            XCTAssertFalse(accepted.value)
        }
        XCTAssertEqual(try reply { service.set(feature: "trueTone", on: false, level: 0, reply: $0) }.outcome, .disabled)
        XCTAssertFalse(runtime.touched)
    }

    func testUnknownFeatureNamesAreRejectedWithoutACall() throws {
        let (service, _) = service()
        try configure(service)
        for name in ["", "brightness", "nightShift ", "../trueTone", String(repeating: "x", count: 10_000)] {
            let data = Box(Data([1]))
            service.probe(feature: name) { data.value = $0 }
            XCTAssertEqual(data.value, Data())
            service.set(feature: name, on: true, level: 0.5) { data.value.append($0) }
            service.restore(feature: name) { data.value.append($0) }
            XCTAssertEqual(data.value, Data())
        }
        XCTAssertFalse(runtime.touched)
    }

    func testOutOfRangeLevelsAreRejectedWithoutACall() throws {
        let (service, _) = service()
        try configure(service)
        for level in [-0.01, 1.01, .nan, .infinity, -.infinity] {
            for feature in ["nightShift", "displayBrightness", "keyboardBacklight"] {
                guard case .invalid = try reply({ service.set(feature: feature, on: true, level: level, reply: $0) }).outcome else {
                    return XCTFail("\(feature) \(level)")
                }
            }
        }
        XCTAssertFalse(runtime.touched)
    }

    func testSetRestoreAndProbeThroughTheService() throws {
        let (service, lines) = service()
        try configure(service)
        let set = try reply { service.set(feature: "nightShift", on: true, level: 0.75, reply: $0) }
        XCTAssertEqual(set, SetReply(outcome: .verified, original: .nightShift(on: false, strength: 0.5)))
        XCTAssertTrue(runtime.nightShiftOn)

        let data = Box(Data())
        service.probe(feature: "nightShift") { data.value = $0 }
        XCTAssertEqual(try JSONDecoder().decode(ProbeResult.self, from: data.value).capability, .untested)

        XCTAssertEqual(try reply { service.restore(feature: "nightShift", reply: $0) }, SetReply(outcome: .verified, original: nil))
        XCTAssertFalse(runtime.nightShiftOn)
        XCTAssertEqual(lines.value, ["nightShift: Verified", "nightShift: Verified"], "only the feature and its outcome are logged")
    }

    func testConfigSeedsOnlyValidOriginals() throws {
        let (service, _) = service()
        try configure(service, HelperConfig(switches: KillSwitches(), originals: [.displayBrightness: .level(0.6), .keyboardBacklight: .level(4)]))
        runtime.brightness = 0.2
        XCTAssertEqual(try reply { service.restore(feature: "displayBrightness", reply: $0) }.outcome, .verified)
        XCTAssertEqual(runtime.brightness, 0.6)
        XCTAssertEqual(try reply { service.restore(feature: "keyboardBacklight", reply: $0) }.outcome, .unchanged)
    }
}

final class HelperTrustTests: XCTestCase {
    let helper = "/Applications/Halflit.app/Contents/XPCServices/HalflitHelper.xpc/Contents/MacOS/HalflitHelper"

    func testOnlyTheEnclosingAppMayConnect() {
        XCTAssertTrue(HelperTrust.peerIsOurApp(peerExecutable: "/Applications/Halflit.app/Contents/MacOS/Halflit", helperExecutable: helper))
        let strangers = [
            "/Applications/Other.app/Contents/MacOS/Halflit", "/usr/bin/python3", "/tmp/Halflit.app/Contents/MacOS/Halflit",
            "/Applications/Halflit.app/Contents/MacOS/../../../Other.app/Contents/MacOS/Other",
            "/Applications/Halflit.app/Contents/Resources/tool", "/Applications/Halflit.app/Contents/MacOS/sub/tool", ""
        ]
        for peer in strangers {
            XCTAssertFalse(HelperTrust.peerIsOurApp(peerExecutable: peer, helperExecutable: helper), peer)
        }
    }

    func testAHelperOutsideAnAppBundleAcceptsNoOne() {
        for loose in ["/tmp/wt/.build/debug/HalflitHelper", "/HalflitHelper", "/a/b/Contents/XPCServices/H.xpc/Contents/MacOS/H"] {
            XCTAssertFalse(HelperTrust.peerIsOurApp(peerExecutable: "/tmp/wt/.build/debug/Halflit", helperExecutable: loose), loose)
        }
    }

    func testSigningRequirementNeedsAPlainTeamID() {
        XCTAssertEqual(HelperTrust.requirement(teamID: "AB12CD34EF"), "anchor apple generic and certificate leaf[subject.OU] = \"AB12CD34EF\"")
        for bad in [nil, "", "AB12\" or anchor trusted", "AB 12", "ÄB12"] {
            XCTAssertNil(HelperTrust.requirement(teamID: bad))
        }
    }
}

final class HelperClientTests: XCTestCase {
    let runtime = FakeRuntime()
    let plan = Plan()
    let clock = Box(Date(timeIntervalSince1970: 1_800_000_000))

    func client(switches: KillSwitches = KillSwitches()) -> HelperClient {
        let (runtime, plan, clock) = (runtime, plan, clock)
        return HelperClient(switches: switches, now: { clock.value }) {
            FakeTransport(plan: plan, service: HelperService(bridge: PrivateBridge(runtime: runtime) { _ in }))
        }
    }

    func set(_ client: HelperClient, _ feature: Feature, _ value: FeatureValue) -> Outcome? {
        let outcome = Box<Outcome?>(nil)
        client.set(feature, to: value) { outcome.value = $0 }
        return outcome.value
    }

    func testCrashTrackerDegradesAtThreeCrashesInTenMinutes() {
        var tracker = CrashTracker()
        let start = clock.value
        tracker.record(.trueTone, at: start)
        tracker.record(.trueTone, at: start + 300)
        tracker.record(.nightShift, at: start + 300)
        XCTAssertEqual(tracker.degraded, [])
        tracker.record(.trueTone, at: start + 599)
        XCTAssertEqual(tracker.degraded, [.trueTone])
        tracker.reset(.trueTone)
        XCTAssertEqual(tracker.degraded, [])
    }

    func testCrashTrackerIgnoresCrashesSpreadOverMoreThanTenMinutes() {
        var tracker = CrashTracker()
        let start = clock.value
        for offset in [0, 301, 602, 903, 1204] { tracker.record(.trueTone, at: start + TimeInterval(offset)) }
        XCTAssertEqual(tracker.degraded, [])
    }

    func testCallsReachTheHelperAndAreConfiguredFirst() {
        let client = client(switches: KillSwitches(disabled: [.trueTone]))
        XCTAssertEqual(set(client, .displayBrightness, .level(0.4)), .verified)
        XCTAssertEqual(runtime.brightness, 0.4)
        XCTAssertEqual(set(client, .trueTone, .toggle(false)), .disabled)
        XCTAssertTrue(runtime.trueToneOn)
        XCTAssertEqual(plan.transports, 1, "one connection is reused")

        let probe = Box<ProbeResult?>(nil)
        client.probe(.displayBrightness) { probe.value = $0 }
        XCTAssertEqual(probe.value?.capability, .untested)
        client.probe(.trueTone) { probe.value = $0 }
        XCTAssertEqual(probe.value?.capability, .unavailable(reason: "Turned off in Settings"))
    }

    func testInvalidValuesNeverLeaveTheApp() {
        let client = client()
        guard case .invalid? = set(client, .displayBrightness, .level(2)) else { return XCTFail() }
        XCTAssertEqual(plan.transports, 0)
    }

    func testHelperRestartsAfterACrashAndKeepsTheOriginals() {
        let client = client()
        XCTAssertEqual(set(client, .displayBrightness, .level(0.4)), .verified)
        XCTAssertEqual(client.rememberedOriginals[.displayBrightness]?.matches(.level(0.8)), true)

        plan.crashing = ["nightShift"]
        guard case .unavailable? = set(client, .nightShift, .nightShift(on: true, strength: 1)) else { return XCTFail() }
        XCTAssertEqual(plan.invalidated, 1, "the broken connection is dropped")
        XCTAssertEqual(client.crashDegraded, [])

        // The next call opens a new connection to a new helper, which is told the kill switches and originals again.
        let restored = Box<Outcome?>(nil)
        client.restore(.displayBrightness) { restored.value = $0 }
        XCTAssertEqual(restored.value, .verified)
        XCTAssertEqual(plan.transports, 2)
        XCTAssertEqual(runtime.brightness, 0.8, accuracy: 0.001)
        XCTAssertEqual(client.rememberedOriginals, [:])
    }

    func testThreeCrashesInTenMinutesDegradeOnlyThatFeature() {
        let client = client()
        plan.crashing = ["keyboardBacklight"]
        for _ in 0..<2 {
            guard case .unavailable? = set(client, .keyboardBacklight, .level(0.1)) else { return XCTFail() }
            clock.value += 60
        }
        guard case .degraded? = set(client, .keyboardBacklight, .level(0.1)) else { return XCTFail() }
        XCTAssertEqual(client.crashDegraded, [.keyboardBacklight])
        XCTAssertEqual(plan.transports, 3)

        // A degraded feature is left alone: no new connection, no call.
        plan.crashing = []
        guard case .degraded? = set(client, .keyboardBacklight, .level(0.1)) else { return XCTFail() }
        let probe = Box<ProbeResult?>(nil)
        client.probe(.keyboardBacklight) { probe.value = $0 }
        XCTAssertNotNil(probe.value?.degraded)
        XCTAssertEqual(plan.transports, 3)
        XCTAssertEqual(runtime.keyboard, 0.6)

        // Other features keep working, and a reset lets the feature try again.
        XCTAssertEqual(set(client, .trueTone, .toggle(false)), .verified)
        client.resetCrashes(for: .keyboardBacklight)
        XCTAssertEqual(set(client, .keyboardBacklight, .level(0.1)), .verified)
    }

    func testCrashesMoreThanTenMinutesApartDoNotDegrade() {
        let client = client()
        plan.crashing = ["trueTone"]
        for _ in 0..<5 {
            guard case .unavailable? = set(client, .trueTone, .toggle(false)) else { return XCTFail() }
            clock.value += 301
        }
        XCTAssertEqual(client.crashDegraded, [])
    }

    func testNewKillSwitchesReachTheHelper() {
        let client = client()
        XCTAssertEqual(set(client, .trueTone, .toggle(false)), .verified)
        client.update(switches: KillSwitches(disabled: [.trueTone]))
        XCTAssertEqual(set(client, .trueTone, .toggle(true)), .disabled)
        client.update(switches: KillSwitches())
        XCTAssertEqual(set(client, .trueTone, .toggle(true)), .verified)
    }
}
