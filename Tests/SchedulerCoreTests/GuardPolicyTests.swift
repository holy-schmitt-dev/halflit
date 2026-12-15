import XCTest
@testable import SchedulerCore

final class GuardPolicyTests: XCTestCase {
    let start = local(2026, 6, 21, 20, 0, chicago)
    let pending = Scene(appearance: .dark)

    func testDefaults() {
        XCTAssertEqual(GuardPolicy().maxDeferral, 2 * 3_600)
        XCTAssertEqual(GuardPolicy.retryInterval, 60)
    }

    func testNothingPendingAndNoSignalsApply() {
        var state = GuardState(deferredSince: start)
        XCTAssertEqual(GuardPolicy().decide(pending: Scene(), signals: [.camera], now: start, state: &state), .nothingPending)
        XCTAssertNil(state.deferredSince)
        XCTAssertEqual(GuardPolicy().decide(pending: pending, signals: [], now: start, state: &state), .apply(pending))
        XCTAssertNil(state.deferredSince)
    }

    func testSignalDefersAndRetriesEveryMinute() throws {
        var state = GuardState()
        let decision = GuardPolicy().decide(pending: pending, signals: [.camera, .fullscreen], now: start, state: &state)
        XCTAssertEqual(decision, .deferred(signals: [.camera, .fullscreen], retryAt: start.addingTimeInterval(60),
                                           deadline: start.addingTimeInterval(7_200)))
        XCTAssertNil(decision.toApply)
        XCTAssertEqual(state.deferredSince, start)
        XCTAssertEqual(try XCTUnwrap(decision.hold).reason, .guardSignal("Fullscreen app, Camera on"))
        XCTAssertNil(GuardDecision.apply(pending).hold)
    }

    /// Simulates the engine: check, and when deferred, check again at the retry time.
    func run(policy: GuardPolicy, signalsOn: (Date) -> Set<GuardSignal>, limit: Int = 1_000) -> (decision: GuardDecision, at: Date, checks: Int) {
        var state = GuardState()
        var now = start
        for checks in 1...limit {
            let decision = policy.decide(pending: pending, signals: signalsOn(now), now: now, state: &state)
            guard case .deferred(_, let retry, _) = decision else {
                XCTAssertNil(state.deferredSince)
                return (decision, now, checks)
            }
            XCTAssertEqual(state.deferredSince, start, "The deferral keeps its first start")
            XCTAssertGreaterThan(retry, now)
            XCTAssertLessThanOrEqual(retry.timeIntervalSince(now), 60)
            now = retry
        }
        return (.nothingPending, now, limit)
    }

    func testAppliesOnceSignalsClear() {
        let callEnds = start.addingTimeInterval(10 * 60 + 30)
        let result = run(policy: GuardPolicy()) { $0 < callEnds ? [.microphone] : [] }
        XCTAssertEqual(result.decision, .apply(pending))
        XCTAssertEqual(result.at, start.addingTimeInterval(11 * 60), "First retry after the call ends")
        XCTAssertEqual(result.checks, 12)
    }

    func testAppliesAnywayAfterMaxDeferral() {
        let result = run(policy: GuardPolicy()) { _ in [.presenting] }
        XCTAssertEqual(result.decision, .applyAnyway(pending))
        XCTAssertEqual(result.decision.toApply, pending)
        XCTAssertEqual(result.at, start.addingTimeInterval(2 * 3_600))
        XCTAssertEqual(result.checks, 121)
    }

    func testRetryNeverOvershootsTheDeadline() {
        let policy = GuardPolicy(maxDeferral: 90)
        let result = run(policy: policy) { _ in [.fullscreen] }
        XCTAssertEqual(result.decision, .applyAnyway(pending))
        XCTAssertEqual(result.at, start.addingTimeInterval(90))
        XCTAssertEqual(result.checks, 3)
    }

    func testNoLimitWaitsForTheSignal() {
        let result = run(policy: GuardPolicy(maxDeferral: nil), signalsOn: { _ in [.screenSharing] }, limit: 300)
        XCTAssertEqual(result.decision, .nothingPending, "Still deferred after five hours")
        var state = GuardState()
        guard case .deferred(_, _, let deadline) = GuardPolicy(maxDeferral: nil).decide(pending: pending, signals: [.camera], now: start, state: &state) else {
            return XCTFail("expected deferred")
        }
        XCTAssertNil(deadline)
    }

    func testApplyAnywayButton() {
        var state = GuardState(deferredSince: start)
        let decision = GuardPolicy().decide(pending: pending, signals: [.camera], now: start.addingTimeInterval(300), force: true, state: &state)
        XCTAssertEqual(decision, .applyAnyway(pending))
        XCTAssertNil(state.deferredSince)
    }

    func testClockSetBackwardStartsAFreshDeferral() {
        var state = GuardState(deferredSince: start.addingTimeInterval(3_600))
        _ = GuardPolicy().decide(pending: pending, signals: [.camera], now: start, state: &state)
        XCTAssertEqual(state.deferredSince, start)
    }

    // MARK: Wired into the engine

    let dark = Rule(id: ruleID(1), trigger: .fixed(time: time(20, 0)), scene: Scene(appearance: .dark))
    let warm = Rule(id: ruleID(2), trigger: .fixed(time: time(20, 30)), scene: Scene(nightShift: .on(warmth: 0.5)))
    let light = Rule(id: ruleID(3), trigger: .fixed(time: time(7, 0)), scene: Scene(appearance: .light, nightShift: .off))

    func testHeldEveningSwitchLandsWhenCallEndsWithTheLatestState() {
        var controls = ScheduleControls()
        let rules = [light, dark, warm]
        var current = Scene(appearance: .light, nightShift: .off)
        func step(_ h: Int, _ m: Int, _ signals: Set<GuardSignal>) -> EngineStep {
            let result = controls.step(rules: rules, location: nil, timeZone: chicago, now: local(2026, 6, 21, h, m, chicago),
                                       current: current, signals: signals)
            if let changes = result.decision.toApply { current = current.merging(changes) }
            return result
        }
        XCTAssertEqual(step(19, 55, [.camera]).decision, .nothingPending)
        let atSwitch = step(20, 0, [.camera])
        XCTAssertEqual(atSwitch.wakeAt, local(2026, 6, 21, 20, 1, chicago), "Retry in a minute")
        XCTAssertEqual(atSwitch.decision.hold?.reason, .guardSignal("Camera on"))
        guard case .deferred = step(20, 30, [.camera]).decision else { return XCTFail("still deferred") }
        XCTAssertEqual(controls.guardState.deferredSince, local(2026, 6, 21, 20, 0, chicago))
        let released = step(20, 45, [])
        XCTAssertEqual(released.decision, .apply(Scene(appearance: .dark, nightShift: .on(warmth: 0.5))))
        XCTAssertEqual(released.wakeAt, local(2026, 6, 22, 7, 0, chicago))
        XCTAssertEqual(step(20, 46, []).decision, .nothingPending)
    }

    func testPauseAndOverrideComposeWithTheGuard() throws {
        var controls = ScheduleControls()
        let rules = [light, dark, warm]
        let now = local(2026, 6, 21, 19, 0, chicago)
        let state = DesiredState.evaluate(rules: rules, location: nil, timeZone: chicago, now: now)
        XCTAssertTrue(controls.pause(.oneHour, properties: [.nightShift], now: now, timeZone: chicago, state: state))
        XCTAssertFalse(controls.pause(.duration(0), now: now, timeZone: chicago, state: state))
        controls.add(try XCTUnwrap(ManualOverride.picked(Scene(appearance: .light), rules: rules, location: nil, timeZone: chicago, now: now)))
        XCTAssertTrue(controls.isPaused)

        // 19:30: the appearance override and the Night Shift pause both run until 20:00.
        let step = controls.step(rules: rules, location: nil, timeZone: chicago, now: local(2026, 6, 21, 19, 30, chicago),
                                 current: Scene(appearance: .light, nightShift: .off), signals: [])
        XCTAssertEqual(step.decision, .nothingPending)
        XCTAssertEqual(step.state.held, [.appearance, .nightShift])
        XCTAssertEqual(step.wakeAt, local(2026, 6, 21, 20, 0, chicago))

        let later = controls.step(rules: rules, location: nil, timeZone: chicago, now: local(2026, 6, 21, 20, 30, chicago),
                                  current: Scene(appearance: .light, nightShift: .off), signals: [])
        XCTAssertEqual(later.decision, .apply(Scene(appearance: .dark, nightShift: .on(warmth: 0.5))))
        XCTAssertFalse(controls.isPaused, "Ended pauses are pruned")
        XCTAssertTrue(controls.overrides.isEmpty, "Ended overrides are pruned")
    }

    func testResumeAndOverrideReplacement() throws {
        var controls = ScheduleControls()
        let rules = [light, dark, warm]
        let now = local(2026, 6, 21, 12, 0, chicago)
        let state = DesiredState.evaluate(rules: rules, location: nil, timeZone: chicago, now: now)
        controls.pause(.indefinitely, now: now, timeZone: chicago, state: state)
        controls.add(try XCTUnwrap(ManualOverride.picked(Scene(appearance: .dark, nightShift: .off), rules: rules, location: nil, timeZone: chicago, now: now)))
        controls.add(try XCTUnwrap(ManualOverride.picked(Scene(appearance: .light), rules: rules, location: nil, timeZone: chicago, now: now)))
        XCTAssertEqual(controls.overrides.count, 2)
        XCTAssertEqual(controls.overrides[0].scene, Scene(nightShift: .off))
        XCTAssertEqual(controls.overrides[1].scene, Scene(appearance: .light))

        controls.resume()
        XCTAssertFalse(controls.isPaused)
        XCTAssertEqual(controls.holds(at: now).map(\.reason), [.manualOverride, .manualOverride])
    }

    func testManualChangeDetectionCanBeTurnedOff() {
        let rules = [light, dark]
        let now = local(2026, 6, 21, 21, 0, chicago)
        var controls = ScheduleControls(detectsManualChanges: false)
        controls.noticeManualChanges(lastApplied: Scene(appearance: .dark), observed: Scene(appearance: .light),
                                     rules: rules, location: nil, timeZone: chicago, now: now)
        XCTAssertTrue(controls.overrides.isEmpty)
        controls.detectsManualChanges = true
        controls.noticeManualChanges(lastApplied: Scene(appearance: .dark), observed: Scene(appearance: .light),
                                     rules: rules, location: nil, timeZone: chicago, now: now)
        XCTAssertEqual(controls.overrides.first?.until, [.appearance: local(2026, 6, 22, 7, 0, chicago)],
                       "Held until the next rule that sets appearance: tomorrow's 7:00 light rule")
    }

    func testControlsRoundTripThroughCodable() throws {
        var controls = ScheduleControls(guardPolicy: GuardPolicy(maxDeferral: nil), guardState: GuardState(deferredSince: start))
        controls.pauses = [Hold(reason: .paused, properties: [.nightShift], until: start)]
        let data = try JSONEncoder().encode(controls)
        XCTAssertEqual(try JSONDecoder().decode(ScheduleControls.self, from: data), controls)
    }
}
