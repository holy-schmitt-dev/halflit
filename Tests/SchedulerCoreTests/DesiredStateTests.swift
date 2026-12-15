import XCTest
@testable import SchedulerCore

final class DesiredStateTests: XCTestCase {
    let morning = Rule(id: ruleID(1), name: "Morning", trigger: .fixed(time: time(7, 0)),
                       scene: Scene(appearance: .light, nightShift: .off, displayBrightness: 80))
    let evening = Rule(id: ruleID(2), name: "Evening", trigger: .solar(event: .sunset, offsetMinutes: -20, fallback: nil),
                       scene: Scene(appearance: .dark))
    let warm = Rule(id: ruleID(3), name: "Warm", trigger: .solar(event: .sunset, offsetMinutes: 30, fallback: nil),
                    scene: Scene(nightShift: .on(warmth: 0.6)))
    let dim = Rule(id: ruleID(4), name: "Dim", trigger: .fixed(time: time(21, 30)),
                   scene: Scene(displayBrightness: 40, rampSeconds: 600))
    var rules: [Rule] { [morning, evening, warm, dim] }

    func evaluate(_ rules: [Rule], at now: Date, tz: TimeZone = chicago, location: Coordinate? = chicagoCoord, holds: [Hold] = []) -> DesiredState {
        DesiredState.evaluate(rules: rules, location: location, timeZone: tz, now: now, holds: holds)
    }

    func assertNear(_ actual: Date?, _ expected: Date, minutes: Double = 2, file: StaticString = #filePath, line: UInt = #line) {
        guard let actual else { return XCTFail("nil date", file: file, line: line) }
        XCTAssertLessThanOrEqual(abs(actual.timeIntervalSince(expected)), minutes * 60, "\(actual) vs \(expected)", file: file, line: line)
    }

    // MARK: Per-property rhythm

    func testMiddayStateMergesEachPropertyFromItsOwnLatestRule() throws {
        let state = evaluate(rules, at: local(2026, 6, 21, 12, 0, chicago))
        XCTAssertEqual(state.scene, Scene(appearance: .light, nightShift: .off, displayBrightness: 80, rampSeconds: 600))
        XCTAssertEqual(state.sources[.appearance], morning.id)
        XCTAssertEqual(state.sources[.rampSeconds], dim.id)
        XCTAssertEqual(state.latest?.ruleID, morning.id)
        XCTAssertEqual(state.latest?.at, local(2026, 6, 21, 7, 0, chicago))
        XCTAssertEqual(state.toApply, state.scene)

        let next = try XCTUnwrap(state.next)
        // Sunset on Jun 21 2026 in Chicago is about 20:29 CDT, so sunset minus 20 is about 20:09.
        assertNear(next.at, local(2026, 6, 21, 20, 9, chicago))
        XCTAssertEqual(next.changedProperties, [.appearance])
        XCTAssertEqual(next.ruleIDs, [evening.id])
        XCTAssertEqual(next.scene.appearance, .dark)
        assertNear(state.nextChange[.nightShift], local(2026, 6, 21, 20, 59, chicago))
        XCTAssertEqual(state.nextChange[.displayBrightness], local(2026, 6, 21, 21, 30, chicago))
        XCTAssertNil(state.nextChange[.rampSeconds], "No rule ever changes the ramp, so it has no next change")
    }

    func testLateEveningState() throws {
        let state = evaluate(rules, at: local(2026, 6, 21, 23, 0, chicago))
        XCTAssertEqual(state.scene, Scene(appearance: .dark, nightShift: .on(warmth: 0.6), displayBrightness: 40, rampSeconds: 600))
        let next = try XCTUnwrap(state.next)
        XCTAssertEqual(next.at, local(2026, 6, 22, 7, 0, chicago))
        XCTAssertEqual(next.changedProperties, [.appearance, .nightShift, .displayBrightness])
    }

    func testRuleFiringExactlyNowIsActive() {
        let state = evaluate(rules, at: local(2026, 6, 21, 21, 30, chicago))
        XCTAssertEqual(state.scene.displayBrightness, 40)
        XCTAssertEqual(state.latest?.ruleID, dim.id)
    }

    func testSameInstantLaterRuleWins() {
        let a = Rule(id: ruleID(1), trigger: .fixed(time: time(7, 0)), scene: Scene(appearance: .light, trueTone: true))
        let b = Rule(id: ruleID(2), trigger: .fixed(time: time(7, 0)), scene: Scene(appearance: .dark))
        let state = evaluate([a, b], at: local(2026, 6, 21, 8, 0, chicago))
        XCTAssertEqual(state.scene, Scene(appearance: .dark, trueTone: true))
        XCTAssertEqual(state.sources[.appearance], b.id)
        XCTAssertEqual(state.sources[.trueTone], a.id)
        XCTAssertEqual(evaluate([b, a], at: local(2026, 6, 21, 8, 0, chicago)).scene.appearance, .light)
    }

    func testNoChangeRulesAreNotTransitions() throws {
        let a = Rule(id: ruleID(1), trigger: .fixed(time: time(7, 0)), scene: Scene(appearance: .light))
        let b = Rule(id: ruleID(2), trigger: .fixed(time: time(9, 0)), scene: Scene(appearance: .light))
        let c = Rule(id: ruleID(3), trigger: .fixed(time: time(19, 0)), scene: Scene(appearance: .dark))
        let next = try XCTUnwrap(evaluate([a, b, c], at: local(2026, 6, 21, 8, 0, chicago)).next)
        XCTAssertEqual(next.at, local(2026, 6, 21, 19, 0, chicago))
    }

    func testIsPureAndDeterministic() {
        let now = local(2026, 6, 21, 15, 0, chicago)
        XCTAssertEqual(evaluate(rules, at: now), evaluate(rules, at: now))
    }

    func testDisabledAndEmptyRulesAreIgnored() {
        var off = Rule(id: ruleID(9), trigger: .fixed(time: time(8, 0)), scene: Scene(appearance: .dark))
        off.isEnabled = false
        let empty = Rule(id: ruleID(10), trigger: .fixed(time: time(8, 30)), scene: Scene())
        let state = evaluate([morning, off, empty], at: local(2026, 6, 21, 9, 0, chicago))
        XCTAssertEqual(state.scene.appearance, .light)
        XCTAssertEqual(state.latest?.ruleID, morning.id)
    }

    func testEmptyScheduleTouchesNothing() {
        let state = evaluate([], at: local(2026, 6, 21, 9, 0, chicago))
        XCTAssertTrue(state.scene.isEmpty)
        XCTAssertNil(state.latest)
        XCTAssertNil(state.next)
    }

    // MARK: Weekdays

    func testWeekdayAndWeekendSchedules() {
        XCTAssertEqual(date(2026, 6, 20).weekday, 7, "Jun 20 2026 is a Saturday")
        let weekday = Rule(id: ruleID(1), trigger: .fixed(time: time(7, 0)), days: .weekdays, scene: Scene(appearance: .light))
        let weekend = Rule(id: ruleID(2), trigger: .fixed(time: time(9, 0)), days: .weekends, scene: Scene(appearance: .light))
        let night = Rule(id: ruleID(3), trigger: .fixed(time: time(20, 0)), scene: Scene(appearance: .dark))
        let all = [weekday, weekend, night]
        XCTAssertEqual(evaluate(all, at: local(2026, 6, 20, 8, 0, chicago)).scene.appearance, .dark)
        XCTAssertEqual(evaluate(all, at: local(2026, 6, 20, 9, 30, chicago)).sources[.appearance], weekend.id)
        XCTAssertEqual(evaluate(all, at: local(2026, 6, 22, 7, 30, chicago)).sources[.appearance], weekday.id)
    }

    func testOneDayRuleIsFoundDaysLater() {
        XCTAssertEqual(date(2026, 6, 15).weekday, 2, "Jun 15 2026 is a Monday")
        let mondays = Rule(id: ruleID(1), trigger: .fixed(time: time(9, 0)), days: .monday, scene: Scene(keyboardBacklight: 0))
        let state = evaluate([mondays], at: local(2026, 6, 21, 23, 0, chicago))
        XCTAssertEqual(state.sources[.keyboardBacklight], mondays.id)
        XCTAssertEqual(state.next?.at, nil, "Same value next Monday, so no change")
    }

    // MARK: Sun offsets across midnight

    func testSunsetOffsetPastMidnightKeepsItsAnchorDay() throws {
        XCTAssertEqual(date(2026, 6, 19).weekday, 6, "Jun 19 2026 is a Friday")
        let base = Rule(id: ruleID(1), trigger: .fixed(time: time(18, 0)), scene: Scene(appearance: .light))
        let late = Rule(id: ruleID(2), trigger: .solar(event: .sunset, offsetMinutes: 240, fallback: nil), days: .friday,
                        scene: Scene(appearance: .dark))
        let (occurrences, _) = DesiredState.occurrences(rules: [late], location: chicagoCoord, timeZone: chicago, around: local(2026, 6, 20, 0, 0, chicago))
        let friday = try XCTUnwrap(occurrences.first { $0.anchor == date(2026, 6, 19) })
        XCTAssertEqual(LocalDate(friday.at, in: chicago), date(2026, 6, 20))
        assertNear(friday.at, local(2026, 6, 20, 0, 28, chicago))

        XCTAssertEqual(evaluate([base, late], at: local(2026, 6, 20, 0, 10, chicago)).scene.appearance, .light)
        XCTAssertEqual(evaluate([base, late], at: local(2026, 6, 20, 0, 45, chicago)).scene.appearance, .dark)
        // Saturday's sunset is not a Friday anchor, so early Sunday stays light.
        XCTAssertEqual(evaluate([base, late], at: local(2026, 6, 21, 0, 45, chicago)).scene.appearance, .light)
    }

    func testSunriseOffsetBeforeMidnightFiresThePreviousEvening() throws {
        let early = Rule(id: ruleID(1), trigger: .solar(event: .sunrise, offsetMinutes: -360, fallback: nil), days: .saturday,
                         scene: Scene(trueTone: false))
        let (occurrences, _) = DesiredState.occurrences(rules: [early], location: chicagoCoord, timeZone: chicago, around: local(2026, 6, 20, 0, 0, chicago))
        let saturday = try XCTUnwrap(occurrences.first { $0.anchor == date(2026, 6, 20) })
        XCTAssertEqual(LocalDate(saturday.at, in: chicago), date(2026, 6, 19))
        assertNear(saturday.at, local(2026, 6, 19, 23, 15, chicago))
    }

    // MARK: DST (Chicago springs forward Mar 14 2027 and falls back Nov 7 2027)

    func occurrencesByLocalDay(_ rule: Rule, around now: Date) -> [LocalDate: [Date]] {
        let (all, _) = DesiredState.occurrences(rules: [rule], location: nil, timeZone: chicago, around: now)
        return Dictionary(grouping: all.map(\.at), by: { LocalDate($0, in: chicago) })
    }

    func testSkippedTimeFiresOnceOnSpringForwardDay() {
        XCTAssertEqual(date(2027, 3, 14).weekday, 1)
        let rule = Rule(id: ruleID(1), trigger: .fixed(time: time(2, 30)), scene: Scene(appearance: .dark))
        let byDay = occurrencesByLocalDay(rule, around: utc(2027, 3, 14, 12, 0))
        XCTAssertEqual(byDay[date(2027, 3, 14)], [utc(2027, 3, 14, 8, 30)], "2:30 does not exist; fires once at 3:30 CDT")
        XCTAssertTrue(byDay.values.allSatisfy { $0.count == 1 })
        XCTAssertEqual(byDay[date(2027, 3, 13)], [utc(2027, 3, 13, 8, 30)], "2:30 CST the day before")
        XCTAssertEqual(byDay[date(2027, 3, 15)], [utc(2027, 3, 15, 7, 30)], "2:30 CDT the day after")

        let state = evaluate([rule], at: utc(2027, 3, 14, 8, 0), location: nil)
        XCTAssertEqual(state.next?.at, nil, "Same value every night, so no change")
        XCTAssertEqual(state.latest?.at, utc(2027, 3, 13, 8, 30))
        XCTAssertEqual(evaluate([rule], at: utc(2027, 3, 14, 8, 30), location: nil).latest?.at, utc(2027, 3, 14, 8, 30))
    }

    func testRepeatedTimeFiresOnceOnFallBackDay() {
        XCTAssertEqual(date(2027, 11, 7).weekday, 1)
        let repeated = Rule(id: ruleID(1), trigger: .fixed(time: time(1, 30)), scene: Scene(appearance: .dark))
        let byDay = occurrencesByLocalDay(repeated, around: utc(2027, 11, 7, 12, 0))
        XCTAssertEqual(byDay[date(2027, 11, 7)], [utc(2027, 11, 7, 6, 30)], "First 1:30 (CDT) only")
        XCTAssertTrue(byDay.values.allSatisfy { $0.count == 1 })

        let twoThirty = Rule(id: ruleID(2), trigger: .fixed(time: time(2, 30)), scene: Scene(appearance: .dark))
        XCTAssertEqual(occurrencesByLocalDay(twoThirty, around: utc(2027, 11, 7, 12, 0))[date(2027, 11, 7)], [utc(2027, 11, 7, 8, 30)])
    }

    func testFallBackSecondPassDoesNotRefireOrRevert() throws {
        let midnight = Rule(id: ruleID(1), trigger: .fixed(time: time(0, 0)), scene: Scene(appearance: .light))
        let repeated = Rule(id: ruleID(2), trigger: .fixed(time: time(1, 30)), scene: Scene(appearance: .dark))
        let all = [midnight, repeated]
        XCTAssertEqual(evaluate(all, at: utc(2027, 11, 7, 6, 15), location: nil).scene.appearance, .light, "1:15 CDT")
        XCTAssertEqual(evaluate(all, at: utc(2027, 11, 7, 6, 45), location: nil).scene.appearance, .dark, "1:45 CDT")
        let secondPass = evaluate(all, at: utc(2027, 11, 7, 7, 15), location: nil)  // 1:15 CST
        XCTAssertEqual(secondPass.scene.appearance, .dark)
        XCTAssertEqual(secondPass.latest?.at, utc(2027, 11, 7, 6, 30))
        XCTAssertEqual(try XCTUnwrap(secondPass.next).at, utc(2027, 11, 8, 6, 0), "Next is midnight CST")
    }

    // MARK: Time zones

    func testSameInstantInThreeTimeZones() throws {
        let day = Rule(id: ruleID(1), trigger: .fixed(time: time(7, 0)), scene: Scene(appearance: .light))
        let night = Rule(id: ruleID(2), trigger: .fixed(time: time(19, 0)), scene: Scene(appearance: .dark))
        let now = utc(2026, 6, 21, 12, 0)

        let inChicago = evaluate([day, night], at: now, tz: chicago, location: nil)  // 07:00 CDT
        XCTAssertEqual(inChicago.scene.appearance, .light)
        XCTAssertEqual(try XCTUnwrap(inChicago.next).at, utc(2026, 6, 22, 0, 0))

        let inSydney = evaluate([day, night], at: now, tz: tzNamed("Australia/Sydney"), location: nil)  // 22:00 AEST
        XCTAssertEqual(inSydney.scene.appearance, .dark)
        XCTAssertEqual(try XCTUnwrap(inSydney.next).at, utc(2026, 6, 21, 21, 0))

        let inKathmandu = evaluate([day, night], at: now, tz: tzNamed("Asia/Kathmandu"), location: nil)  // 17:45 NPT
        XCTAssertEqual(inKathmandu.scene.appearance, .light)
        XCTAssertEqual(try XCTUnwrap(inKathmandu.next).at, utc(2026, 6, 21, 13, 15))
    }

    func testSolarRuleFollowsTheLocalSunInEachZone() throws {
        let rule = Rule(id: ruleID(1), trigger: .solar(event: .sunset, offsetMinutes: 0, fallback: nil), scene: Scene(appearance: .dark))
        let sydney = tzNamed("Australia/Sydney"), sydneyCoord = coord(-33.87, 151.21)
        let state = evaluate([rule], at: local(2026, 12, 21, 12, 0, sydney), tz: sydney, location: sydneyCoord)
        assertNear(state.latest?.at, local(2026, 12, 20, 20, 5, sydney))
    }

    // MARK: Polar and missing location

    func testPolarNightUsesFallbackOrSkipsWithNotice() throws {
        let oslo = tzNamed("Europe/Oslo"), tromso = coord(69.65, 18.96)
        let withFallback = Rule(id: ruleID(1), trigger: .solar(event: .sunrise, offsetMinutes: 0, fallback: time(9, 0)), scene: Scene(appearance: .light))
        let without = Rule(id: ruleID(2), trigger: .solar(event: .sunset, offsetMinutes: 0, fallback: nil), scene: Scene(appearance: .dark))
        let state = evaluate([withFallback, without], at: local(2026, 12, 21, 12, 0, oslo), tz: oslo, location: tromso)
        XCTAssertEqual(state.scene.appearance, .light)
        let latest = try XCTUnwrap(state.latest)
        XCTAssertEqual(latest.at, local(2026, 12, 21, 9, 0, oslo))
        XCTAssertTrue(latest.usedFallback)
        XCTAssertEqual(state.notices, [.noSolarEvent(without.id)])
    }

    func testSolarRuleWithoutLocationIsSkippedWithNotice() {
        let state = evaluate([morning, evening], at: local(2026, 6, 21, 22, 0, chicago), location: nil)
        XCTAssertEqual(state.scene.appearance, .light)
        XCTAssertEqual(state.notices, [.needsLocation(evening.id)])
    }

    // MARK: Holds and pause

    func testGuardHoldKeepsDesiredSceneButAppliesNothing() {
        let hold = Hold(reason: .guardSignal("Video call"))
        let state = evaluate(rules, at: local(2026, 6, 21, 22, 0, chicago), holds: [hold])
        XCTAssertEqual(state.scene.appearance, .dark)
        XCTAssertEqual(state.held, Set(SceneProperty.allCases))
        XCTAssertTrue(state.toApply.isEmpty)
    }

    func testManualOverrideHoldsOnlyThatProperty() {
        let hold = Hold(reason: .manualOverride, properties: [.appearance], until: local(2026, 6, 22, 7, 0, chicago))
        let state = evaluate(rules, at: local(2026, 6, 21, 22, 0, chicago), holds: [hold])
        XCTAssertEqual(state.held, [.appearance])
        XCTAssertNil(state.toApply.appearance)
        XCTAssertEqual(state.toApply.nightShift, .on(warmth: 0.6))
    }

    func testExpiredHoldIsIgnored() {
        let hold = Hold(reason: .paused, until: local(2026, 6, 21, 21, 0, chicago))
        let state = evaluate(rules, at: local(2026, 6, 21, 22, 0, chicago), holds: [hold])
        XCTAssertTrue(state.held.isEmpty)
        XCTAssertEqual(state.toApply, state.scene)
    }

    func testPauseUntilNextSwitch() throws {
        let now = local(2026, 6, 21, 12, 0, chicago)
        let state = evaluate(rules, at: now)
        let pause = try XCTUnwrap(state.pauseUntilNextSwitch())
        XCTAssertEqual(pause.until, state.next?.at)
        XCTAssertEqual(evaluate(rules, at: now.addingTimeInterval(60), holds: [pause]).held, Set(SceneProperty.allCases))
        // At the switch the pause clears itself and the new scene applies.
        let atSwitch = evaluate(rules, at: try XCTUnwrap(pause.until), holds: [pause])
        XCTAssertTrue(atSwitch.held.isEmpty)
        XCTAssertEqual(atSwitch.toApply.appearance, .dark)

        let nightShiftPause = try XCTUnwrap(state.pauseUntilNextSwitch([.nightShift]))
        XCTAssertEqual(nightShiftPause.until, state.nextChange[.nightShift])
        XCTAssertEqual(nightShiftPause.properties, [.nightShift])
        XCTAssertNil(state.pauseUntilNextSwitch([.rampSeconds]), "Nothing changes the ramp")
    }

    func testHoldReleasedAfterSeveralSwitchesLandsOnLatest() {
        let hold = Hold(reason: .guardSignal("Screen sharing"), until: local(2026, 6, 21, 22, 0, chicago))
        let released = evaluate(rules, at: local(2026, 6, 21, 22, 0, chicago), holds: [hold])
        XCTAssertTrue(released.held.isEmpty)
        XCTAssertEqual(released.toApply, Scene(appearance: .dark, nightShift: .on(warmth: 0.6), displayBrightness: 40, rampSeconds: 600))
    }
}
