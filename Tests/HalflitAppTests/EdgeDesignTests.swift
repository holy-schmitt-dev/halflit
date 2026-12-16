import AppKit
import HalflitHooks
import SchedulerCore
import SwiftUI
import XCTest
@testable import HalflitApp

/// WCAG checks for the "edge is the control" tokens (docs/DESIGN.md "Accessibility").
@MainActor final class EdgeContrastTests: XCTestCase {
    func testTextPassesAAInBothAppearances() {
        for (name, palette) in [("light", EdgePalette.light), ("dark", EdgePalette.dark)] {
            XCTAssertGreaterThanOrEqual(palette.text.contrastRatio(with: palette.background), 4.5, "\(name) text")
            XCTAssertGreaterThanOrEqual(palette.secondaryText.contrastRatio(with: palette.background), 4.5,
                                        "\(name) secondary text")
        }
    }

    func testDayFieldLabelsAndCurvesAreLegibleOverNight() {
        for night in [Edge.nightRGB, Edge.nightFieldRGB] {
            XCTAssertGreaterThanOrEqual(Edge.fieldLabelRGB.contrastRatio(with: night), 4.5)
            XCTAssertGreaterThanOrEqual(Edge.curveOverNightRGB.contrastRatio(with: night), 3)
            XCTAssertGreaterThanOrEqual(Edge.sunRGB.contrastRatio(with: night), 3)
        }
        XCTAssertGreaterThanOrEqual(Edge.curveOverSunRGB.contrastRatio(with: Edge.sunRGB), 3)
        XCTAssertGreaterThanOrEqual(Edge.handleOutlineRGB.contrastRatio(with: Edge.handleRGB), 3)
    }

    func testFocusRingReachesThreeToOne() {
        for palette in [EdgePalette.light, EdgePalette.dark] {
            XCTAssertGreaterThanOrEqual(Edge.focusRGB.contrastRatio(with: palette.background), 3)
        }
    }

    func testPrimaryButtonsPassAA() {
        // Ink buttons: background-colored text on text-colored fill. Sun buttons: ink text on sun.
        for palette in [EdgePalette.light, EdgePalette.dark] {
            XCTAssertGreaterThanOrEqual(palette.background.contrastRatio(with: palette.text), 4.5)
        }
        XCTAssertGreaterThanOrEqual(Edge.curveOverSunRGB.contrastRatio(with: Edge.sunRGB), 4.5)
    }

    func testEdgeMotionHonorsReduceMotion() {
        XCTAssertNil(Edge.motion(reduceMotion: true))
        XCTAssertNotNil(Edge.motion(reduceMotion: false))
    }

    func testEdgeRadiiMatchTheDesign() {
        XCTAssertEqual([Edge.Radius.popover, Edge.Radius.editorCard, Edge.Radius.wallpaper], [26, 24, 20])
        XCTAssertEqual(Edge.popoverWidth, 360)
        XCTAssertGreaterThanOrEqual(Edge.minHit, 44)
    }
}

/// The bundled fonts.
@MainActor final class EdgeFontsTests: XCTestCase {
    func testBundledFontsAndLicensesAreInTheRepository() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        for face in AppFonts.Face.allCases {
            XCTAssertTrue(FileManager.default.fileExists(
                atPath: root.appending(path: "Sources/HalflitApp/Resources/Fonts/\(face.fileName)").path), face.fileName)
        }
        for license in ["LICENSES/OFL-SpaceGrotesk.txt", "LICENSES/OFL-Geist.txt"] {
            let text = try String(contentsOf: root.appending(path: license), encoding: .utf8)
            XCTAssertTrue(text.contains("SIL Open Font License, Version 1.1"), license)
        }
    }

    func testBundledFontsRegisterAndResolveByName() throws {
        let directory = AppFonts.fontsDirectory(in: [Bundle.main.resourceURL, Bundle.main.bundleURL,
                                                     Bundle.main.executableURL?.deletingLastPathComponent(),
                                                     Bundle(for: EdgeFontsTests.self).resourceURL,
                                                     Bundle(for: EdgeFontsTests.self).bundleURL])
        guard let directory else { throw XCTSkip("The resource bundle is not next to the test runner.") }
        let registered = AppFonts.register(directory: directory)
        XCTAssertEqual(registered, Set(AppFonts.Face.allCases))
        for face in AppFonts.Face.allCases {
            let font = NSFont(name: face.postScriptName, size: 14)
            XCTAssertEqual(font?.fontName, face.postScriptName)
        }
    }

    func testFontsScaleWithTheSystemTextSize() {
        XCTAssertEqual(AppFonts.textStyle(for: 76), .largeTitle)
        XCTAssertEqual(AppFonts.textStyle(for: 28), .title)
        XCTAssertEqual(AppFonts.textStyle(for: 20), .title2)
        XCTAssertEqual(AppFonts.textStyle(for: 15), .body)
        XCTAssertEqual(AppFonts.textStyle(for: 14), .body)
        XCTAssertEqual(AppFonts.textStyle(for: 13), .callout)
        XCTAssertEqual(AppFonts.textStyle(for: 12), .subheadline)
    }

    func testGeistFacesFollowWeight() {
        XCTAssertEqual(AppFonts.face(for: .regular), .text)
        XCTAssertEqual(AppFonts.face(for: .medium), .textMedium)
        XCTAssertEqual(AppFonts.face(for: .semibold), .textSemibold)
    }
}

/// The day field's layout and the popover's countdown text.
@MainActor final class EdgePopoverTests: XCTestCase {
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

    func makeModel(rules: [Rule]) throws -> AppModel {
        let directory = try makeTempDirectory()
        if !rules.isEmpty {
            try JSONEncoder().encode(AppConfig(schedule: Schedule(rules: rules)))
                .write(to: directory.appending(path: ConfigStore.configName))
        }
        let now = chicagoTime(2026, 12, 15, 20, 0)
        let store = ConfigStore(directory: directory, now: { now })
        let model = AppModel(store: store, makeApplier: { _, _ in FakeApplier() }, makeSignals: { _ in FakeSignals() },
                             wake: FakeWake(), fixer: FakeFixer(), loginService: FakeLoginService(),
                             activation: FakeActivation(), now: { now }, timeZone: { chicago })
        model.start(workspace: NotificationCenter(), local: NotificationCenter())
        return model
    }

    func testDayFieldPlacesLightAndDarkEdgesAndTheSunBetweenThem() {
        let strip = DayStripModel(rules: rules(), location: chicagoCoord, timeZone: chicago,
                                  now: chicagoTime(2026, 12, 15, 12, 0))
        let field = DayFieldLayout(strip: strip)
        XCTAssertEqual(field.light?.id, morningID)
        XCTAssertEqual(field.dark?.id, eveningID)
        XCTAssertEqual(field.light?.time, "7:00 AM")
        let light = try! XCTUnwrap(field.light?.fraction)
        let dark = try! XCTUnwrap(field.dark?.fraction)
        XCTAssertLessThan(light, dark)
        XCTAssertEqual(field.litRanges, [light...dark])
        XCTAssertTrue(field.isLit(at: 0.5))
        XCTAssertFalse(field.isLit(at: 0.1))
        XCTAssertFalse(field.elevations.isEmpty, "the curve comes from the solar math")
        XCTAssertEqual(field.nowFraction, 0.5, accuracy: 0.001)
    }

    func testDayFieldWithoutAppearanceRules() {
        let strip = DayStripModel(rules: [], location: chicagoCoord, timeZone: chicago, now: chicagoTime(2026, 12, 15, 12, 0))
        let field = DayFieldLayout(strip: strip)
        XCTAssertTrue(field.edges.isEmpty)
        XCTAssertTrue(field.litRanges.isEmpty)
        XCTAssertEqual(field.accessibilitySummary, "No light or dark switches today")
    }

    func testMovingAnEdgeSavesTheRule() throws {
        let model = try makeModel(rules: rules())
        let edge = try XCTUnwrap(model.dayField().light)
        model.nudgeEdge(edge, byMinutes: 5)
        let moved = try XCTUnwrap(model.config.schedule.rules.first { $0.id == morningID })
        XCTAssertEqual(moved.trigger, .fixed(time: LocalTime(hour: 7, minute: 5)))

        let dark = try XCTUnwrap(model.dayField().dark)
        model.nudgeEdge(dark, byMinutes: -5)
        guard case .solar(let event, let offset, _)? = model.config.schedule.rules.first(where: { $0.id == eveningID })?.trigger
        else { return XCTFail("the dark rule stays solar") }
        XCTAssertEqual(event, .sunset)
        XCTAssertEqual(offset, -25)
    }

    func testCountdownText() {
        let now = chicagoTime(2026, 12, 15, 15, 22)
        XCTAssertEqual(PopoverHeadline.countdown(from: now, to: now.addingTimeInterval(38 * 60)), "38 min")
        XCTAssertEqual(PopoverHeadline.countdown(from: now, to: now.addingTimeInterval(120 * 60)), "2h")
        XCTAssertEqual(PopoverHeadline.countdown(from: now, to: now.addingTimeInterval(125 * 60)), "2h 5m")
        XCTAssertEqual(PopoverHeadline.countdown(from: now, to: now.addingTimeInterval(631 * 60)), "10h 31m")
        XCTAssertEqual(PopoverHeadline.when(chicagoTime(2026, 12, 16, 7, 11), now: now, timeZone: chicago), "7:11 AM tomorrow")
        XCTAssertEqual(PopoverHeadline.when(chicagoTime(2026, 12, 15, 16, 0), now: now, timeZone: chicago), "4:00 PM")
    }

    func testLayouts() {
        XCTAssertEqual(PopoverHeadline.layout(hasRules: false, isHeld: false), .firstRun)
        XCTAssertEqual(PopoverHeadline.layout(hasRules: true, isHeld: true), .held)
        XCTAssertEqual(PopoverHeadline.layout(hasRules: true, isHeld: false), .main)
    }

    func testHeadlineCountsDownToTheNextSwitch() throws {
        let model = try makeModel(rules: rules())
        let headline = model.popoverHeadline
        XCTAssertEqual(headline.kicker, "Light in")
        XCTAssertTrue(headline.big.hasSuffix("h") || headline.big.contains("h "), headline.big)
        XCTAssertTrue(headline.detail?.hasPrefix("7:00 AM tomorrow, fixed time") ?? false, headline.detail ?? "nil")
    }

    func testHeadlineWhilePausedByHand() throws {
        let model = try makeModel(rules: rules())
        model.setAppearanceMode(.light)
        let headline = model.popoverHeadline
        XCTAssertEqual(headline.kicker, "Light by hand for")
        XCTAssertTrue(headline.detail?.hasPrefix("The schedule takes over at 7:00 AM tomorrow") ?? false, headline.detail ?? "nil")
        model.setAppearanceMode(.auto)
    }

    func testHeadlineWhilePaused() throws {
        let model = try makeModel(rules: rules())
        model.pause(choice: .untilNextSwitch)
        let headline = model.popoverHeadline
        XCTAssertEqual(headline.kicker, "Paused for")
        XCTAssertTrue(headline.detail?.hasPrefix("Nothing switches before 7:00 AM tomorrow") ?? false, headline.detail ?? "nil")
    }

    func testAnchorWording() {
        func solar(_ event: SolarEvent, _ offset: Int) -> Trigger { .solar(event: event, offsetMinutes: offset, fallback: nil) }
        XCTAssertEqual(PopoverHeadline.anchor(solar(.sunset, -20)), "20 min before sunset")
        XCTAssertEqual(PopoverHeadline.anchor(solar(.sunrise, 65)), "1 h 5 min after sunrise")
        XCTAssertEqual(PopoverHeadline.anchor(solar(.civilDusk, 0)), "at civil dusk")
        XCTAssertEqual(PopoverHeadline.anchor(.fixed(time: LocalTime(hour: 7, minute: 0))), "fixed time")
    }

    /// While an edge is dragged its time and the countdown follow, and nothing is saved until release.
    func testDraggingPreviewsTheTimeAndCountdownWithoutSaving() throws {
        let model = try makeModel(rules: rules())
        let edge = try XCTUnwrap(model.dayField().light)
        let drag = EdgeDrag(id: edge.id, fraction: 6.0 / 24)
        XCTAssertEqual(model.dayField(previewing: drag).light?.time, "6:00 AM")
        XCTAssertEqual(model.popoverHeadline(previewing: drag).big, "10h")
        XCTAssertEqual(model.popoverHeadline(previewing: drag).detail, "6:00 AM tomorrow, fixed time")
        XCTAssertEqual(model.dayField().light?.time, "7:00 AM", "the preview saves nothing")

        model.moveEdge(edge, to: drag.fraction)
        XCTAssertEqual(model.dayField().light?.time, "6:00 AM")
        XCTAssertEqual(model.popoverHeadline.big, "10h")
    }

    func testAnEdgeDraggedPastEitherEndStaysToday() throws {
        let model = try makeModel(rules: rules())
        let dark = try XCTUnwrap(model.dayField().dark)
        for fraction in [-0.5, 0, 1, 1.5] {
            XCTAssertNotNil(model.dayField(previewing: EdgeDrag(id: dark.id, fraction: fraction)).dark, "\(fraction)")
        }
    }

    /// The held text names the switch that waits, not the one after it, even when another rule fires meanwhile.
    func testHeldHeadlineNamesTheWaitingSwitch() throws {
        let toneID = UUID()
        let all = rules() + [Rule(id: toneID, trigger: .fixed(time: LocalTime(hour: 16, minute: 5)), scene: Scene(trueTone: false))]
        let directory = try makeTempDirectory()
        let fixed = all.map { rule in
            var rule = rule
            if rule.id == eveningID { rule.trigger = .fixed(time: LocalTime(hour: 16, minute: 0)) }
            return rule
        }
        try JSONEncoder().encode(AppConfig(schedule: Schedule(rules: fixed)))
            .write(to: directory.appending(path: ConfigStore.configName))
        let clock = TestClock(chicagoTime(2026, 12, 15, 15, 0))
        let signals = FakeSignals(), wake = FakeWake()
        let model = AppModel(store: ConfigStore(directory: directory, now: { clock.now }), makeApplier: { _, _ in FakeApplier() },
                             makeSignals: { _ in signals }, wake: wake, fixer: FakeFixer(), loginService: FakeLoginService(),
                             activation: FakeActivation(), now: { clock.now }, timeZone: { chicago })
        model.start(workspace: NotificationCenter(), local: NotificationCenter())
        signals.active = [.microphone]
        clock.now = chicagoTime(2026, 12, 15, 16, 10)
        wake.fire()
        XCTAssertEqual(model.popoverHeadline.kicker, "Held: call")
        XCTAssertEqual(model.popoverHeadline.big, "Still light")
        XCTAssertEqual(model.popoverHeadline.detail, "Dark was due at 4:00 PM. It switches when your call ends.")
        XCTAssertEqual(model.heldActionTitle, "Go dark anyway")
    }

    /// The popover's text grows while its window is open, so it must never accept less height than it
    /// needs: that is what pushed the Light, Auto and Dark names onto the footer's divider.
    func testPopoverCannotBeSqueezed() throws {
        func height(_ model: AppModel, offered: CGFloat) -> CGFloat {
            NSHostingController(rootView: EdgePopover(model: model, openSchedule: {}, quit: {}))
                .sizeThatFits(in: CGSize(width: Edge.popoverWidth, height: offered)).height
        }
        let model = try makeModel(rules: rules())
        XCTAssertEqual(height(model, offered: 100), height(model, offered: 5_000))
        model.setAppearanceMode(.dark)
        XCTAssertEqual(height(model, offered: 100), height(model, offered: 5_000))
        let empty = try makeModel(rules: [])
        XCTAssertEqual(height(empty, offered: 100), height(empty, offered: 5_000))
    }

    // MARK: Schedule window

    /// Light 7:00 AM, Dark 4:00 PM, and two rules close together in the evening.
    private func busyRules() -> [Rule] {
        rules() + [
            Rule(id: UUID(), trigger: .fixed(time: LocalTime(hour: 21, minute: 0)), scene: Scene(nightShift: .on(warmth: 0.6))),
            Rule(id: UUID(), trigger: .fixed(time: LocalTime(hour: 22, minute: 30)), scene: Scene(displayBrightness: 40))
        ]
    }

    func testScheduleMarksDoNotOverlapAndStayInTheField() {
        let strip = DayStripModel(rules: busyRules(), location: chicagoCoord, timeZone: chicago,
                                  now: chicagoTime(2026, 12, 15, 12, 0))
        for width in [720, 1120, 1600] as [CGFloat] {
            let marks = ScheduleMark.marks(strip: strip, width: width)
            XCTAssertEqual(marks.count, 4)
            let boxes = marks.map { mark -> CGRect in
                let x = CGFloat(mark.fraction) * width
                let left = mark.labelOnLeft ? x - ScheduleMark.labelGap - mark.labelWidth : x + ScheduleMark.labelGap
                return CGRect(x: left, y: mark.top, width: mark.labelWidth, height: 40)
            }
            for (index, box) in boxes.enumerated() {
                XCTAssertGreaterThanOrEqual(box.minX, 0, "\(marks[index].title) at \(width)")
                XCTAssertLessThanOrEqual(box.maxX, width, "\(marks[index].title) at \(width)")
                for other in boxes[(index + 1)...] { XCTAssertFalse(box.intersects(other), "\(marks[index].title) at \(width)") }
            }
        }
    }

    func testANewRuleStartsOffAndSwitchesNothing() throws {
        let model = try makeModel(rules: rules())
        let before = model.popoverHeadline
        let id = try XCTUnwrap(model.addDraftRule())
        let rule = try XCTUnwrap(model.config.schedule.rules.first { $0.id == id })
        XCTAssertFalse(rule.isEnabled)
        XCTAssertEqual(model.popoverHeadline, before)
        XCTAssertEqual(model.timeToday(of: rule), LocalTime(hour: 9, minute: 0), "shown even though it is off")
        XCTAssertNil(model.dayStrip().chip(for: rule), "an off rule has no mark")
    }

    func testUpdatingARule() throws {
        let model = try makeModel(rules: rules())
        var rule = try XCTUnwrap(model.config.schedule.rules.first { $0.id == morningID })
        rule.days = .weekdays
        XCTAssertTrue(model.updateRule(rule))
        XCTAssertEqual(model.config.schedule.rules.first { $0.id == morningID }, rule)

        rule.days = []
        XCTAssertFalse(model.updateRule(rule), "a rule needs a day")
        XCTAssertEqual(model.config.schedule.rules.first { $0.id == morningID }?.days, .weekdays)
        XCTAssertFalse(model.updateRule(Rule(id: UUID(), trigger: rule.trigger, scene: rule.scene)), "unknown rule")
        XCTAssertEqual(model.config.schedule.rules.count, 2)
    }

    func testDraggingAnyRulePreviewsWithoutSaving() throws {
        let all = busyRules()
        let model = try makeModel(rules: all)
        let drag = EdgeDrag(id: all[2].id, fraction: 20.0 / 24)
        XCTAssertEqual(model.dayStrip(previewing: drag).chips.first { $0.id == drag.id }?.time, "8:00 PM")
        XCTAssertEqual(model.config.schedule.rules, all, "the preview saves nothing")
        model.moveRule(drag.id, to: drag.fraction)
        XCTAssertEqual(model.config.schedule.rules[2].trigger, .fixed(time: LocalTime(hour: 20, minute: 0)))
        model.nudgeRule(drag.id, byMinutes: 5)
        XCTAssertEqual(model.config.schedule.rules[2].trigger, .fixed(time: LocalTime(hour: 20, minute: 5)))
    }

    func testWindowHeaderFacts() throws {
        let model = try makeModel(rules: rules())
        // No city chosen: the time zone gives the sun times, and no place is named.
        XCTAssertEqual(model.dayFacts.now, "Tuesday, 8:00 PM")
        XCTAssertEqual(model.dayFacts.sun, "Sunrise 7:11 AM, sunset 4:20 PM")
        var config = model.config
        config.schedule.location.city = try XCTUnwrap(Cities.search("Chicago").first)
        model.save(config)
        XCTAssertEqual(model.dayFacts.now, "Tuesday, 8:00 PM in Chicago")
        XCTAssertEqual(model.dayFacts.sun, "Sunrise 7:11 AM, sunset 4:20 PM")
    }

    func testAccentTextPassesAAInBothAppearances() {
        XCTAssertGreaterThanOrEqual(Edge.accentRGB(.light).contrastRatio(with: EdgePalette.light.background), 4.5)
        XCTAssertGreaterThanOrEqual(Edge.accentRGB(.dark).contrastRatio(with: EdgePalette.dark.background), 4.5)
    }

    func testMenuBarMarks() {
        XCTAssertEqual(MenuBarMark(StatusText.glyph(appearance: .light, isPaused: false, isHeld: false)), .light)
        XCTAssertEqual(MenuBarMark(StatusText.glyph(appearance: .dark, isPaused: false, isHeld: false)), .dark)
        XCTAssertEqual(MenuBarMark(StatusText.glyph(appearance: .dark, isPaused: true, isHeld: true)), .paused)
        XCTAssertEqual(MenuBarMark(StatusText.glyph(appearance: .light, isPaused: false, isHeld: true)), .held)
        for mark in MenuBarMark.allCases {
            XCTAssertTrue(mark.image().isTemplate)
        }
    }

    func testBarSliderSnapsToFivePercent() {
        XCTAssertEqual(BarSlider.snap(52), 50)
        XCTAssertEqual(BarSlider.snap(53), 55)
        XCTAssertEqual(BarSlider.snap(-3), 0)
        XCTAssertEqual(BarSlider.snap(140), 100)
    }
}
