import XCTest
@testable import SchedulerCore

final class PauseOverrideTests: XCTestCase {
    let morning = Rule(id: ruleID(1), name: "Morning", trigger: .fixed(time: time(7, 0)),
                       scene: Scene(appearance: .light, nightShift: .off, displayBrightness: 80))
    let evening = Rule(id: ruleID(2), name: "Evening", trigger: .solar(event: .sunset, offsetMinutes: -20, fallback: nil),
                       scene: Scene(appearance: .dark))
    let warm = Rule(id: ruleID(3), name: "Warm", trigger: .solar(event: .sunset, offsetMinutes: 30, fallback: nil),
                    scene: Scene(nightShift: .on(warmth: 0.6)))
    let dim = Rule(id: ruleID(4), name: "Dim", trigger: .fixed(time: time(21, 30)),
                   scene: Scene(displayBrightness: 40, rampSeconds: 600))
    var rules: [Rule] { [morning, evening, warm, dim] }

    func evaluate(_ rules: [Rule], at now: Date, tz: TimeZone = chicago, holds: [Hold] = []) -> DesiredState {
        DesiredState.evaluate(rules: rules, location: chicagoCoord, timeZone: tz, now: now, holds: holds)
    }

    func pause(_ length: PauseLength, at now: Date, tz: TimeZone = chicago, properties: Set<SceneProperty>? = nil) -> Hold? {
        Hold.pause(length, properties: properties, now: now, timeZone: tz, state: evaluate(rules, at: now, tz: tz))
    }

    // MARK: Pause for a duration

    func testPauseForOneHour() throws {
        let now = local(2026, 6, 21, 12, 0, chicago)
        let hold = try XCTUnwrap(pause(.oneHour, at: now))
        XCTAssertEqual(hold.until, local(2026, 6, 21, 13, 0, chicago))
        XCTAssertEqual(hold.reason, .paused)
        XCTAssertTrue(hold.isPause)
        XCTAssertEqual(evaluate(rules, at: local(2026, 6, 21, 12, 59, chicago), holds: [hold]).held, Set(SceneProperty.allCases))
        XCTAssertTrue(evaluate(rules, at: local(2026, 6, 21, 13, 0, chicago), holds: [hold]).held.isEmpty)
    }

    func testPauseForOneHourAcrossMidnight() throws {
        let hold = try XCTUnwrap(pause(.oneHour, at: local(2026, 6, 21, 23, 30, chicago)))
        let end = try XCTUnwrap(hold.until)
        XCTAssertEqual(end, local(2026, 6, 22, 0, 30, chicago))
        XCTAssertEqual(LocalDate(end, in: chicago), date(2026, 6, 22))
        XCTAssertTrue(hold.isActive(at: local(2026, 6, 22, 0, 15, chicago)))
        XCTAssertFalse(hold.isActive(at: end))
    }

    func testPauseForOneHourIsElapsedTimeAcrossDST() throws {
        // Fall back: 1:30 CDT plus one hour is 1:30 CST, the same wall time.
        let fallBack = try XCTUnwrap(pause(.oneHour, at: utc(2027, 11, 7, 6, 30)))
        XCTAssertEqual(fallBack.until, utc(2027, 11, 7, 7, 30))
        // Spring forward: 1:30 CST plus one hour is 3:30 CDT.
        let springForward = try XCTUnwrap(pause(.oneHour, at: local(2027, 3, 14, 1, 30, chicago)))
        XCTAssertEqual(springForward.until, utc(2027, 3, 14, 8, 30))
        XCTAssertEqual(springForward.until, local(2027, 3, 14, 3, 30, chicago))
    }

    func testInvalidDurationsPauseNothing() {
        let now = local(2026, 6, 21, 12, 0, chicago)
        for seconds in [0, -60, .infinity, .nan] as [TimeInterval] {
            XCTAssertNil(pause(.duration(seconds), at: now), "\(seconds)")
        }
    }

    // MARK: Pause until tomorrow

    func testPauseUntilTomorrowEndsAtNextLocalMidnight() throws {
        XCTAssertEqual(try XCTUnwrap(pause(.untilTomorrow, at: local(2026, 6, 21, 23, 30, chicago))).until,
                       local(2026, 6, 22, 0, 0, chicago))
        XCTAssertEqual(try XCTUnwrap(pause(.untilTomorrow, at: local(2026, 6, 21, 0, 0, chicago))).until,
                       local(2026, 6, 22, 0, 0, chicago), "Exactly midnight pauses the whole day")
        let sydney = tzNamed("Australia/Sydney")
        XCTAssertEqual(try XCTUnwrap(pause(.untilTomorrow, at: utc(2026, 6, 21, 12, 0), tz: sydney)).until,
                       utc(2026, 6, 21, 14, 0), "22:00 AEST pauses until 00:00 AEST")
    }

    func testPauseUntilTomorrowAcrossDST() throws {
        // Spring forward day is 23 hours long.
        XCTAssertEqual(try XCTUnwrap(pause(.untilTomorrow, at: local(2027, 3, 13, 22, 0, chicago))).until, utc(2027, 3, 14, 6, 0))
        XCTAssertEqual(try XCTUnwrap(pause(.untilTomorrow, at: local(2027, 3, 14, 12, 0, chicago))).until, utc(2027, 3, 15, 5, 0))
        // Fall back day is 25 hours long; a pause during the repeated hour still ends at the next midnight.
        XCTAssertEqual(try XCTUnwrap(pause(.untilTomorrow, at: local(2027, 11, 6, 22, 0, chicago))).until, utc(2027, 11, 7, 5, 0))
        XCTAssertEqual(try XCTUnwrap(pause(.untilTomorrow, at: utc(2027, 11, 7, 7, 15))).until, utc(2027, 11, 8, 6, 0), "1:15 CST")
    }

    // MARK: Pause indefinitely, hold, resume

    func testPauseIndefinitelyLastsUntilResume() throws {
        let now = local(2026, 6, 21, 12, 0, chicago)
        let hold = try XCTUnwrap(pause(.indefinitely, at: now))
        XCTAssertNil(hold.until)
        XCTAssertTrue(hold.isActive(at: local(2027, 6, 21, 12, 0, chicago)))

        let guardHold = Hold(reason: .guardSignal("Camera on"))
        let override = Hold(reason: .manualOverride, properties: [.appearance], until: local(2026, 6, 22, 7, 0, chicago))
        XCTAssertEqual([hold, guardHold, override].resumed(), [guardHold, override])
    }

    func testHoldUntilNextSwitchKeepsCurrentScene() throws {
        let now = local(2026, 6, 21, 12, 0, chicago)
        let state = evaluate(rules, at: now)
        let hold = try XCTUnwrap(pause(.untilNextSwitch, at: now))
        XCTAssertEqual(hold, state.pauseUntilNextSwitch())
        XCTAssertEqual(hold.until, state.next?.at)
        XCTAssertNil(pause(.untilNextSwitch, at: now, properties: [.rampSeconds]), "Nothing ever changes the ramp")
    }

    func testHoldUntilNextSwitchAcrossMidnightAndDST() throws {
        let night = Rule(id: ruleID(1), trigger: .fixed(time: time(1, 30)), scene: Scene(appearance: .dark))
        let day = Rule(id: ruleID(2), trigger: .fixed(time: time(8, 0)), scene: Scene(appearance: .light))
        let now = local(2027, 11, 6, 23, 0, chicago)
        let state = DesiredState.evaluate(rules: [night, day], location: nil, timeZone: chicago, now: now)
        let hold = try XCTUnwrap(Hold.pause(.untilNextSwitch, now: now, timeZone: chicago, state: state))
        XCTAssertEqual(hold.until, utc(2027, 11, 7, 6, 30), "The first 1:30, in CDT")
    }

    func testPausePerProperty() throws {
        let now = local(2026, 6, 21, 22, 0, chicago)
        let hold = try XCTUnwrap(pause(.oneHour, at: now, properties: [.nightShift]))
        let state = evaluate(rules, at: now.addingTimeInterval(60), holds: [hold])
        XCTAssertEqual(state.held, [.nightShift])
        XCTAssertNil(state.toApply.nightShift)
        XCTAssertEqual(state.toApply.appearance, .dark)
    }

    func testPrunedDropsEndedHolds() {
        let now = local(2026, 6, 21, 12, 0, chicago)
        let ended = Hold(reason: .paused, until: now)
        let running = Hold(reason: .paused, until: now.addingTimeInterval(1))
        let forever = Hold(reason: .paused)
        XCTAssertEqual([ended, running, forever].pruned(at: now), [running, forever])
    }

    // MARK: Manual override

    func testPickedSceneStaysUntilEachPropertysNextRule() throws {
        let now = local(2026, 6, 21, 12, 0, chicago)
        let picked = Scene(appearance: .dark, trueTone: true, displayBrightness: 30)
        let override = try XCTUnwrap(ManualOverride.picked(picked, rules: rules, location: chicagoCoord, timeZone: chicago, now: now))
        XCTAssertEqual(override.scene, Scene(appearance: .dark, displayBrightness: 30), "No rule sets True Tone, so it is not held")
        let state = evaluate(rules, at: now)
        XCTAssertEqual(override.until[.appearance], state.nextChange[.appearance])
        XCTAssertEqual(override.until[.displayBrightness], local(2026, 6, 21, 21, 30, chicago))
        XCTAssertEqual(override.holds.map(\.reason), [.manualOverride, .manualOverride])

        XCTAssertEqual(evaluate(rules, at: local(2026, 6, 21, 15, 0, chicago), holds: override.holds).held, [.appearance, .displayBrightness])
        let evening = evaluate(rules, at: local(2026, 6, 21, 20, 45, chicago), holds: override.holds)
        XCTAssertEqual(evening.held, [.displayBrightness])
        XCTAssertEqual(evening.toApply.appearance, .dark)
        XCTAssertTrue(override.isActive(at: local(2026, 6, 21, 21, 29, chicago)))
        XCTAssertFalse(override.isActive(at: local(2026, 6, 21, 21, 30, chicago)))
        XCTAssertTrue(evaluate(rules, at: local(2026, 6, 21, 21, 30, chicago), holds: override.holds).held.isEmpty)
    }

    func testOverrideEndsAtNextFiringEvenWhenValueDoesNotChange() throws {
        let dark = Rule(id: ruleID(1), trigger: .fixed(time: time(19, 0)), scene: Scene(appearance: .dark))
        let now = local(2026, 6, 21, 21, 0, chicago)
        let override = try XCTUnwrap(ManualOverride.detected(lastApplied: Scene(appearance: .dark), observed: Scene(appearance: .light),
                                                             rules: [dark], location: nil, timeZone: chicago, now: now))
        XCTAssertEqual(override.scene, Scene(appearance: .light))
        XCTAssertEqual(override.until, [.appearance: local(2026, 6, 22, 19, 0, chicago)])
        // Holds across midnight, ends at the next evening firing.
        XCTAssertTrue(override.isActive(at: local(2026, 6, 22, 2, 0, chicago)))
        XCTAssertFalse(override.isActive(at: local(2026, 6, 22, 19, 0, chicago)))
    }

    func testOverrideAcrossDST() throws {
        let night = Rule(id: ruleID(1), trigger: .fixed(time: time(2, 30)), scene: Scene(appearance: .dark))
        let springNow = local(2027, 3, 13, 23, 0, chicago)
        let spring = try XCTUnwrap(ManualOverride.picked(Scene(appearance: .light), rules: [night], location: nil, timeZone: chicago, now: springNow))
        XCTAssertEqual(spring.until[.appearance], utc(2027, 3, 14, 8, 30), "2:30 does not exist; the override ends at 3:30 CDT")

        let fallNow = local(2027, 11, 6, 23, 0, chicago)
        let fall = try XCTUnwrap(ManualOverride.picked(Scene(appearance: .light), rules: [night], location: nil, timeZone: chicago, now: fallNow))
        XCTAssertEqual(fall.until[.appearance], utc(2027, 11, 7, 8, 30), "2:30 CST")
    }

    func testDetectedIgnoresUnchangedAndUnreadable() {
        let now = local(2026, 6, 21, 21, 0, chicago)
        let applied = Scene(appearance: .dark, displayBrightness: 40)
        XCTAssertNil(ManualOverride.detected(lastApplied: applied, observed: applied, rules: rules, location: chicagoCoord, timeZone: chicago, now: now))
        XCTAssertNil(ManualOverride.detected(lastApplied: applied, observed: Scene(), rules: rules, location: chicagoCoord, timeZone: chicago, now: now),
                     "A property that cannot be read is not a manual change")
        XCTAssertNil(ManualOverride.detected(lastApplied: Scene(), observed: Scene(appearance: .light), rules: rules, location: chicagoCoord, timeZone: chicago, now: now),
                     "Halflit never set it, so the user's value is not an override")
    }

    func testPickedWithNoRulesHoldsNothing() {
        XCTAssertNil(ManualOverride.picked(Scene(appearance: .dark), rules: [], location: nil, timeZone: chicago, now: local(2026, 6, 21, 12, 0, chicago)))
    }
}
