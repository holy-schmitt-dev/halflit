import Foundation
import HalflitHooks
import PlatformKit
import SchedulerCore
import XCTest
@testable import HalflitApp

final class DayStripTests: XCTestCase {
    let chicagoCoord = Coordinate(latitude: 41.88, longitude: -87.63)!
    let morningID = UUID()
    let eveningID = UUID()

    func rules() -> [Rule] {
        [
            Rule(id: eveningID, trigger: .solar(event: .sunset, offsetMinutes: -20, fallback: LocalTime(hour: 19, minute: 0)),
                 scene: Scene(appearance: .dark)),
            Rule(id: morningID, trigger: .fixed(time: LocalTime(hour: 7, minute: 0)), scene: Scene(appearance: .light))
        ]
    }

    func strip(now: Date = chicagoTime(2026, 12, 15, 20, 0)) -> DayStripModel {
        DayStripModel(rules: rules(), location: chicagoCoord, timeZone: chicago, now: now)
    }

    func expectedSunsetMinus20() -> String {
        let sunset = Solar.day(LocalDate(year: 2026, month: 12, day: 15), at: chicagoCoord, in: chicago).sunset.date!
        return StatusText.clock(DayStripModel.localTime(of: sunset.addingTimeInterval(-20 * 60), in: chicago))
    }

    func testChipsAreSortedAndLabeled() {
        let strip = strip()
        XCTAssertEqual(strip.chips.map(\.id), [morningID, eveningID])
        XCTAssertEqual(strip.chips[0].label, "Fixed time, 7:00 AM")
        XCTAssertEqual(strip.chips[1].label, "Sunset - 20 min, \(expectedSunsetMinus20())")
        XCTAssertTrue(strip.chips[1].label.hasSuffix(" PM"))
        XCTAssertTrue(strip.chips.allSatisfy(\.isAdjustable))
        XCTAssertEqual(strip.chips[0].fraction, 7.0 / 24, accuracy: 0.0001)
    }

    func testSummaryAndNowMarker() {
        let strip = strip()
        XCTAssertEqual(strip.summary, "Light at 7:00 AM, Dark at \(expectedSunsetMinus20())")
        XCTAssertEqual(strip.nowFraction, 20.0 / 24, accuracy: 0.0001)
        XCTAssertEqual(strip.samples.count, 97)
        XCTAssertEqual(strip.sky(at: 0), Sky.color(of: .night))
    }

    func testNoLocationDrawsNoSkyAndSkipsSolarChips() {
        let strip = DayStripModel(rules: rules(), location: nil, timeZone: chicago, now: chicagoTime(2026, 12, 15, 20, 0))
        XCTAssertTrue(strip.samples.isEmpty)
        XCTAssertNil(strip.sky(at: 0.5))
        XCTAssertEqual(strip.chips.map(\.id), [morningID])
    }

    func testDisabledRulesHaveNoChip() {
        var list = rules()
        list[1].isEnabled = false
        let strip = DayStripModel(rules: list, location: chicagoCoord, timeZone: chicago, now: chicagoTime(2026, 12, 15, 20, 0))
        XCTAssertEqual(strip.chips.map(\.id), [eveningID])
    }

    func testPolarFallbackChipCannotBeDragged() {
        let svalbard = TimeZone(identifier: "Arctic/Longyearbyen")!
        let rule = Rule(trigger: .solar(event: .sunrise, offsetMinutes: 0, fallback: LocalTime(hour: 9, minute: 0)),
                        scene: Scene(appearance: .light))
        let now = ZoneMath.instant(LocalDate(year: 2026, month: 12, day: 15), LocalTime(hour: 12, minute: 0), in: svalbard)
        let strip = DayStripModel(rules: [rule], location: Coordinate(latitude: 78.22, longitude: 15.65), timeZone: svalbard, now: now)
        XCTAssertEqual(strip.chips.first?.label, "No sunrise today, 9:00 AM")
        XCTAssertEqual(strip.chips.first?.isAdjustable, false)
        XCTAssertNil(StripEdit.trigger(for: rule, movedTo: now, in: strip))
    }

    func testPreviewIsComputedOnly() {
        let strip = strip()
        XCTAssertEqual(strip.preview(at: 0.9), "At 9:36 PM: Dark")
        XCTAssertEqual(strip.preview(at: 0.5), "At 12:00 PM: Light")
    }

    func testDraggingASolarChipChangesItsOffset() {
        let strip = strip()
        let rule = rules()[0]
        let sunset = Solar.day(strip.date, at: chicagoCoord, in: chicago).sunset.date!
        XCTAssertEqual(StripEdit.trigger(for: rule, movedTo: sunset.addingTimeInterval(33 * 60), in: strip),
                       .solar(event: .sunset, offsetMinutes: 35, fallback: LocalTime(hour: 19, minute: 0)))
        XCTAssertEqual(StripEdit.trigger(for: rule, movedTo: sunset.addingTimeInterval(-13 * 3_600), in: strip),
                       .solar(event: .sunset, offsetMinutes: -720, fallback: LocalTime(hour: 19, minute: 0)))
    }

    func testDraggingAFixedChipSnapsToFiveMinutes() {
        let strip = strip()
        let rule = rules()[1]
        XCTAssertEqual(StripEdit.trigger(for: rule, movedTo: chicagoTime(2026, 12, 15, 7, 42), in: strip),
                       .fixed(time: LocalTime(hour: 7, minute: 40)))
        XCTAssertEqual(StripEdit.trigger(for: rule, movedTo: chicagoTime(2026, 12, 15, 23, 59), in: strip),
                       .fixed(time: LocalTime(hour: 23, minute: 55)))
    }

    func testArrowKeysNudgeByFiveMinutes() {
        XCTAssertEqual(StripEdit.nudge(.fixed(time: LocalTime(hour: 23, minute: 55)), byMinutes: 5), .fixed(time: LocalTime(hour: 0, minute: 0)))
        XCTAssertEqual(StripEdit.nudge(.fixed(time: LocalTime(hour: 0, minute: 0)), byMinutes: -5), .fixed(time: LocalTime(hour: 23, minute: 55)))
        XCTAssertEqual(StripEdit.nudge(.solar(event: .sunset, offsetMinutes: 718, fallback: nil), byMinutes: 5),
                       .solar(event: .sunset, offsetMinutes: 720, fallback: nil))
        XCTAssertEqual(StripEdit.nudge(.solar(event: .sunrise, offsetMinutes: -20, fallback: nil), byMinutes: -5),
                       .solar(event: .sunrise, offsetMinutes: -25, fallback: nil))
    }

    func testRubberBandResistsPastTheEdges() {
        XCTAssertEqual(StripEdit.rubberBand(0.3), 0.3)
        for overshoot in [0.01, 0.1, 1, 10] {
            let low = StripEdit.rubberBand(-overshoot)
            let high = StripEdit.rubberBand(1 + overshoot)
            XCTAssertTrue(low < 0 && low > -0.04)
            XCTAssertTrue(high > 1 && high < 1.04)
            XCTAssertGreaterThan(-low, -StripEdit.rubberBand(-overshoot / 2))
        }
    }

    func testAnchorText() {
        XCTAssertEqual(DayStripModel.anchor(.solar(event: .sunrise, offsetMinutes: 65, fallback: nil)), "Sunrise + 1 h 5 min")
        XCTAssertEqual(DayStripModel.anchor(.solar(event: .civilDusk, offsetMinutes: -120, fallback: nil)), "Civil dusk - 2 h")
        XCTAssertEqual(DayStripModel.anchor(.solar(event: .sunset, offsetMinutes: 0, fallback: nil)), "Sunset")
    }

    func testLocalTimeAcrossAClockChange() {
        // Chicago springs forward at 2:00 on Mar 14 2027.
        let instant = ZoneMath.instant(LocalDate(year: 2027, month: 3, day: 14), LocalTime(hour: 3, minute: 30), in: chicago)
        XCTAssertEqual(DayStripModel.localTime(of: instant, in: chicago), LocalTime(hour: 3, minute: 30))
        let strip = DayStripModel(rules: [], location: chicagoCoord, timeZone: chicago, now: instant)
        XCTAssertEqual(strip.end.timeIntervalSince(strip.start), 23 * 3_600)
        XCTAssertEqual(strip.summary, "No switches today")
    }

    func testMenuGlyph() {
        XCTAssertEqual(StatusText.glyph(appearance: .dark, isPaused: false, isHeld: false),
                       MenuGlyph(symbol: "moon", badge: nil, accessibilityLabel: "Halflit, Dark"))
        XCTAssertEqual(StatusText.glyph(appearance: .light, isPaused: true, isHeld: true),
                       MenuGlyph(symbol: "sun.horizon", badge: "pause.fill", accessibilityLabel: "Halflit, Light, paused"))
        XCTAssertEqual(StatusText.glyph(appearance: nil, isPaused: false, isHeld: true),
                       MenuGlyph(symbol: "sun.horizon", badge: "hand.raised.fill", accessibilityLabel: "Halflit, switch held"))
    }
}

@MainActor final class FakeProber: PrivateFeatureProbing {
    var calls: [Set<String>] = []
    /// Features this Mac does not have.
    var missing: Set<String> = []

    func probe(disabled: Set<String>, completion: @escaping @MainActor @Sendable (PrivateFeatureStatus) -> Void) {
        calls.append(disabled)
        for feature in PrivateFeatureStatus.all {
            var status = feature
            status.state = disabled.contains(feature.key) ? .unavailable("Turned off in Settings")
                : missing.contains(feature.key) ? .unavailable("This Mac does not have it") : .untested
            completion(status)
        }
    }
}

@MainActor final class ScheduleEditingTests: XCTestCase {
    func makeModel(prober: FakeProber? = nil) throws -> (AppModel, ConfigStore, FakeApplier) {
        let now = chicagoTime(2026, 12, 15, 12, 0)
        let store = ConfigStore(directory: try makeTempDirectory(), now: { now })
        let applier = FakeApplier()
        let model = AppModel(store: store, makeApplier: { _, _ in applier }, makeSignals: { _ in FakeSignals() },
                             wake: FakeWake(), fixer: FakeFixer(), loginService: FakeLoginService(),
                             activation: FakeActivation(), now: { now }, timeZone: { chicago }, prober: prober)
        model.start(workspace: NotificationCenter(), local: NotificationCenter())
        return (model, store, applier)
    }

    func testMovingAChipSavesTheRule() throws {
        let (model, store, _) = try makeModel()
        model.addStarterRules()
        let evening = model.config.schedule.rules[1]
        let moved = Trigger.solar(event: .sunset, offsetMinutes: -20, fallback: LocalTime(hour: 19, minute: 0))
        XCTAssertTrue(model.setTrigger(moved, forRule: evening.id))
        XCTAssertEqual(store.loadConfig().value.schedule.rules[1].trigger, moved)
        XCTAssertTrue(model.dayStrip().chips.contains { $0.label.hasPrefix("Sunset - 20 min, ") })
    }

    func testInvalidMovesAreRejected() throws {
        let (model, store, _) = try makeModel()
        model.addStarterRules()
        let evening = model.config.schedule.rules[1]
        XCTAssertFalse(model.setTrigger(.solar(event: .sunset, offsetMinutes: 900, fallback: nil), forRule: evening.id))
        XCTAssertFalse(model.setTrigger(.fixed(time: LocalTime(hour: 9, minute: 0)), forRule: UUID()))
        XCTAssertEqual(store.loadConfig().value.schedule.rules[1].trigger, evening.trigger)
    }

    func testScrubbingNeverApplies() throws {
        let (model, _, applier) = try makeModel()
        model.addStarterRules()
        let applied = applier.applied
        let strip = model.dayStrip()
        _ = strip.preview(at: 0.95)
        _ = strip.preview(at: 0.05)
        XCTAssertEqual(applier.applied, applied)
    }

    func testKillSwitchIsSavedAndProbedAgain() throws {
        let prober = FakeProber()
        let (model, store, _) = try makeModel(prober: prober)
        XCTAssertTrue(model.privateFeatures.allSatisfy { $0.state == .notChecked })
        model.checkPrivateFeatures()
        XCTAssertTrue(model.privateFeatures.allSatisfy { $0.state == .untested })
        model.setPrivateFeature("nightShift", on: false)
        XCTAssertFalse(model.isPrivateFeatureOn("nightShift"))
        XCTAssertEqual(store.loadConfig().value.disabledPrivateFeatures, ["nightShift"])
        XCTAssertEqual(prober.calls.last, ["nightShift"])
        XCTAssertEqual(model.privateFeatures.first { $0.key == "nightShift" }?.state, .unavailable("Turned off in Settings"))
        model.setPrivateFeature("nightShift", on: true)
        XCTAssertTrue(model.isPrivateFeatureOn("nightShift"))
    }

    func testOnlyFeaturesThisMacHasOfferASwitch() throws {
        let prober = FakeProber()
        prober.missing = ["trueTone"]
        let (model, _, _) = try makeModel(prober: prober)
        func offers(_ key: String) -> Bool? {
            model.privateFeatures.first { $0.key == key }?.offersSwitch(isOn: model.isPrivateFeatureOn(key))
        }
        XCTAssertEqual(offers("trueTone"), true, "not checked yet")
        model.checkPrivateFeatures()
        XCTAssertEqual(offers("trueTone"), false)
        XCTAssertEqual(offers("nightShift"), true)
        model.setPrivateFeature("nightShift", on: false)
        XCTAssertEqual(offers("nightShift"), true, "a feature the user turned off can be turned back on")

        // A display with True Tone is connected: the setting was never changed, so it works again.
        prober.missing = []
        model.checkPrivateFeatures()
        XCTAssertEqual(offers("trueTone"), true)
        XCTAssertTrue(model.isPrivateFeatureOn("trueTone"))
    }

    func testGuardAndManualChangeSettingsAreSaved() throws {
        let (model, store, _) = try makeModel()
        model.setGuardSignal(.camera, enabled: false)
        XCTAssertFalse(store.loadConfig().value.guardSettings.enabled.contains(.camera))
        model.setGuardSignal(.camera, enabled: true)
        XCTAssertTrue(store.loadConfig().value.guardSettings.enabled.contains(.camera))
        model.setDetectsManualChanges(false)
        XCTAssertFalse(store.loadConfig().value.detectsManualChanges)
    }

    func testMenuGlyphFollowsTheScheduleAndPause() throws {
        let (model, _, _) = try makeModel()
        model.addStarterRules()
        XCTAssertEqual(model.menuGlyph.symbol, "sun.horizon", "noon in December is light")
        model.setPaused(true)
        XCTAssertEqual(model.menuGlyph.badge, "pause.fill")
        model.setPaused(false)
        XCTAssertNil(model.menuGlyph.badge)
    }
}
