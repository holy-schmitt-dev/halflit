import Foundation
import HalflitHooks
import XCTest
@testable import HalflitApp
@testable import SchedulerCore

@MainActor final class StatusTextTests: XCTestCase {
    func testNextSwitchSentenceForASolarRule() throws {
        let evening = Rule(name: "Evening", trigger: .solar(event: .sunset, offsetMinutes: -20, fallback: nil),
                           scene: Scene(appearance: .dark))
        let morning = Rule(name: "Morning", trigger: .fixed(time: LocalTime(hour: 7, minute: 0)), scene: Scene(appearance: .light))
        let rules = [morning, evening]
        let location = try XCTUnwrap(Coordinate(latitude: 41.88, longitude: -87.63))
        let noon = chicagoTime(2026, 12, 15, 12, 0)
        let transition = try XCTUnwrap(DesiredState.evaluate(rules: rules, location: location, timeZone: chicago, now: noon).next)
        let now = transition.at.addingTimeInterval(-(37 * 60 + 30))
        XCTAssertEqual(StatusText.next(transition, rules: rules, now: now), "Dark in 38 minutes (sunset - 20)")
    }

    func testNextSwitchSentenceForAFixedRuleAndNone() throws {
        let rules = dayNightRules()
        let transition = try XCTUnwrap(DesiredState.evaluate(rules: rules, location: nil, timeZone: chicago,
                                                             now: chicagoTime(2026, 12, 15, 16, 55)).next)
        XCTAssertEqual(StatusText.next(transition, rules: rules, now: chicagoTime(2026, 12, 15, 16, 55)),
                       "Dark in 2 hours 5 minutes (7:00 PM)")
        XCTAssertEqual(StatusText.next(nil, rules: rules, now: chicagoTime(2026, 12, 15, 16, 55)), "No switches scheduled")
    }

    func testRelativeTimes() {
        let now = Date(timeIntervalSince1970: 0)
        XCTAssertEqual(StatusText.relative(from: now, to: now), "now")
        XCTAssertEqual(StatusText.relative(from: now, to: now.addingTimeInterval(20)), "in 1 minute")
        XCTAssertEqual(StatusText.relative(from: now, to: now.addingTimeInterval(59 * 60)), "in 59 minutes")
        XCTAssertEqual(StatusText.relative(from: now, to: now.addingTimeInterval(3_600)), "in 1 hour")
        XCTAssertEqual(StatusText.relative(from: now, to: now.addingTimeInterval(3 * 86_400)), "in 3 days")
    }

    func testClockAndTriggerText() {
        XCTAssertEqual(StatusText.clock(LocalTime(hour: 0, minute: 5)), "12:05 AM")
        XCTAssertEqual(StatusText.clock(LocalTime(hour: 12, minute: 0)), "12:00 PM")
        XCTAssertEqual(StatusText.clock(LocalTime(hour: 19, minute: 30)), "7:30 PM")
        XCTAssertEqual(StatusText.describe(Trigger.solar(event: .civilDusk, offsetMinutes: 15, fallback: nil)), "civil dusk + 15")
        XCTAssertEqual(StatusText.describe(Trigger.solar(event: .sunrise, offsetMinutes: 0, fallback: nil)), "sunrise")
        XCTAssertEqual(StatusText.describe(dayNightRules()[1]), "Every day at 7:00 PM: Dark")
    }

    func testSceneSummary() {
        XCTAssertEqual(StatusText.summary(Scene(appearance: .dark, nightShift: .on(warmth: 0.5), displayBrightness: 40, rampSeconds: 60)),
                       "Dark, Night Shift on, Brightness 40%")
        XCTAssertEqual(StatusText.summary(Scene()), "Nothing scheduled")
    }

    func testHoldText() {
        let state = DesiredState.evaluate(rules: dayNightRules(), location: nil, timeZone: chicago, now: chicagoTime(2026, 12, 15, 20, 0))
        let deferred = EngineStep(state: state, decision: .deferred(signals: [.camera], retryAt: .distantFuture, deadline: nil), wakeAt: nil)
        let status = StatusText.status(step: deferred, rules: dayNightRules(), now: chicagoTime(2026, 12, 15, 20, 0),
                                       isPaused: false, hasOverride: false, banner: nil)
        XCTAssertEqual(status.current, "Dark")
        XCTAssertEqual(status.hold, "Held: Camera on")
        let paused = StatusText.status(step: deferred, rules: [], now: .distantPast, isPaused: true, hasOverride: true, banner: nil)
        XCTAssertEqual(paused.hold, "Paused")
        XCTAssertTrue(paused.isPaused)
    }
}
