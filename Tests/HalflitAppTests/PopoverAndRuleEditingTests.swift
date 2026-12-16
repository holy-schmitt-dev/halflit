import Foundation
import PlatformKit
import SchedulerCore
import XCTest
@testable import HalflitApp

/// The redesigned popover's view-model logic and the Schedule window's rule editing.
@MainActor final class PopoverAndRuleEditingTests: XCTestCase {
    /// 20:00 on a December evening in Chicago.
    let evening = chicagoTime(2026, 12, 15, 20, 0)

    func makeModel(rules: [Rule] = [], fixer: FakeFixer = FakeFixer()) throws -> (AppModel, FakeApplier, ConfigStore) {
        let directory = try makeTempDirectory()
        if !rules.isEmpty {
            let data = try JSONEncoder().encode(AppConfig(schedule: Schedule(rules: rules)))
            try data.write(to: directory.appending(path: ConfigStore.configName))
        }
        let now = evening
        let store = ConfigStore(directory: directory, now: { now })
        let applier = FakeApplier()
        let model = AppModel(store: store, makeApplier: { _, _ in applier }, makeSignals: { _ in FakeSignals() },
                             wake: FakeWake(), fixer: fixer, loginService: FakeLoginService(),
                             activation: FakeActivation(), now: { now }, timeZone: { chicago })
        model.start(workspace: NotificationCenter(), local: NotificationCenter())
        return (model, applier, store)
    }

    // MARK: Light / Dark / Auto

    func testTheSegmentShowsThePickWhileItLastsAndOtherwiseAuto() {
        XCTAssertEqual(AppearanceMode.selected(override: .light, scheduleSetsAppearance: true, applied: .dark), .light)
        XCTAssertEqual(AppearanceMode.selected(override: .dark, scheduleSetsAppearance: true, applied: .light), .dark)
        XCTAssertEqual(AppearanceMode.selected(override: nil, scheduleSetsAppearance: true, applied: .dark), .auto)
        XCTAssertEqual(AppearanceMode.selected(override: nil, scheduleSetsAppearance: false, applied: .dark), .dark,
                       "With no rule for light or dark mode, Auto has nothing to follow, so the segment shows what was applied")
        XCTAssertEqual(AppearanceMode.selected(override: nil, scheduleSetsAppearance: false, applied: nil), .auto)
        XCTAssertEqual(AppearanceMode.allCases.map(\.title), ["Light", "Dark", "Schedule"])
    }

    func testLightAppliesNowAndAutoGoesBackToTheSchedule() throws {
        let (model, applier, _) = try makeModel(rules: dayNightRules())
        XCTAssertEqual(applier.applied.last, Scene(appearance: .dark))
        XCTAssertEqual(model.appearanceMode, .auto)
        XCTAssertEqual(model.nowLine, "Dark now")

        model.setAppearanceMode(.light)
        XCTAssertEqual(applier.applied.last, Scene(appearance: .light))
        XCTAssertEqual(model.appearanceMode, .light)
        XCTAssertEqual(model.nowLine, "Light now · Your change stays until the next switch")
        XCTAssertEqual(model.outcome?.done, "Light is on until the next switch.")

        model.setAppearanceMode(.auto)
        XCTAssertEqual(applier.applied.last, Scene(appearance: .dark), "The schedule wants Dark at 8 PM")
        XCTAssertEqual(model.appearanceMode, .auto)
        XCTAssertEqual(model.nowLine, "Dark now")
        XCTAssertEqual(model.outcome, ActionOutcome(done: "Back on the schedule.", problems: []))
    }

    func testLightAndDarkAreNotRepeatedAsSceneButtons() throws {
        let (model, _, _) = try makeModel()
        XCTAssertEqual(model.otherQuickScenes, [], "The default Light and Dark scenes are in the segmented control")
    }

    // MARK: Pause

    func testPauseChoicesReuseTheExistingPauseLengths() {
        XCTAssertEqual(PauseChoice.allCases.map(\.length),
                       [.duration(1_800), .oneHour, .untilNextSwitch, .untilTomorrow, .indefinitely])
        XCTAssertEqual(PauseChoice.allCases.map(\.title),
                       ["For 30 Minutes", "For 1 Hour", "Until the Next Switch", "Until Midnight", "Until I Resume"])
    }

    func testATimedPauseShowsWhenItEnds() throws {
        let (model, _, _) = try makeModel(rules: dayNightRules())
        model.pause(choice: .thirtyMinutes)
        XCTAssertTrue(model.status().isPaused)
        XCTAssertEqual(model.pauseEnd, evening.addingTimeInterval(1_800))
        XCTAssertEqual(model.nowLine, "Dark now · Paused until 8:30 PM")
        XCTAssertEqual(model.outcome, ActionOutcome(done: "Schedule paused for 30 minutes.", problems: []))

        model.setPaused(false)
        XCTAssertFalse(model.status().isPaused)
        model.pause(choice: .untilNextSwitch)
        XCTAssertEqual(model.nowLine, "Dark now · Paused until tomorrow at 7:00 AM")

        model.setPaused(false)
        model.pause(choice: .untilResume)
        XCTAssertNil(model.pauseEnd)
        XCTAssertEqual(model.nowLine, "Dark now · Paused until you resume")
    }

    func testPausingUntilTheNextSwitchWithNoSwitchSaysWhy() throws {
        let (model, _, _) = try makeModel()
        model.pause(choice: .untilNextSwitch)
        XCTAssertEqual(model.outcome?.problems, [Notice("The schedule could not be paused: no switch is coming.")])
        XCTAssertFalse(model.status().isPaused)
    }

    // MARK: Header text

    func testTheNextSwitchIsTheLoudLine() throws {
        let (model, _, _) = try makeModel(rules: dayNightRules())
        XCTAssertEqual(model.nextSwitch.headline, "Light at 7:00 AM", "A fixed time is not repeated")
        XCTAssertEqual(model.nextSwitch.detail, "Tomorrow, in 11 hours")

        let (solar, _, _) = try makeModel()
        solar.addStarterRules()
        XCTAssertTrue(solar.nextSwitch.headline.hasPrefix("Light at "), solar.nextSwitch.headline)
        XCTAssertTrue(solar.nextSwitch.headline.hasSuffix(" AM, sunrise"), solar.nextSwitch.headline)

        XCTAssertEqual(PopoverText.nextSwitch(nil, rules: [], now: evening, timeZone: chicago).headline, "No switches scheduled")
    }

    func testTheNowLineAndPauseText() {
        XCTAssertEqual(PopoverText.nowLine(appearance: .dark, current: "Dark", hold: nil), "Dark now")
        XCTAssertEqual(PopoverText.nowLine(appearance: nil, current: "Nothing scheduled", hold: nil), "Nothing scheduled")
        XCTAssertEqual(PopoverText.nowLine(appearance: .light, current: "Light", hold: "Held: Camera on"), "Light now · Held: Camera on")
        let threeDays = evening.addingTimeInterval(3 * 86_400)
        XCTAssertEqual(PopoverText.paused(until: threeDays, now: evening, timeZone: chicago), "Paused until Friday at 8:00 PM")
        XCTAssertEqual(PopoverText.day(of: evening, now: evening, timeZone: chicago), nil)
    }

    // MARK: Day strip

    func testTheStripHasHourLabelsAndASpokenSummary() {
        let strip = DayStripModel(rules: dayNightRules(), location: nil, timeZone: chicago, now: evening)
        XCTAssertEqual(strip.hourMarks().map(\.label), ["6 AM", "12 PM", "6 PM"])
        XCTAssertEqual(strip.hourMarks(avoidingNowBy: 0.1).map(\.label), ["6 AM", "12 PM"],
                       "6 PM is too close to the now marker at 8 PM")
        XCTAssertEqual(strip.accessibilitySummary, "Now 8:00 PM. Light at 7:00 AM, Dark at 7:00 PM.")
        XCTAssertEqual([0, 12, 23, 24].map(DayStripModel.hourLabel), ["12 AM", "12 PM", "11 PM", "12 AM"])
    }

    func testChipsThatWouldOverlapTakeTheOtherRow() {
        XCTAssertEqual(MiniStripLayout.rows([0.29, 0.68], minGap: 0.32), [0, 0])
        XCTAssertEqual(MiniStripLayout.rows([0.3, 0.4, 0.5], minGap: 0.32), [0, 1, 0])
        XCTAssertEqual(MiniStripLayout.rows([], minGap: 0.32), [])
    }

    // MARK: Banners

    func testTheLocationBannerOffersPreciseLocation() throws {
        let (model, _, _) = try makeModel()
        model.addStarterRules()
        let banner = try XCTUnwrap(model.notices.first)
        XCTAssertEqual(banner.fix, .location)
        XCTAssertEqual(SettingsFix.location.buttonTitle, "Use Precise Location")
        XCTAssertEqual(SettingsFix.location.url?.absoluteString,
                       "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices")
    }

    // MARK: Location

    func testLocationStatusText() throws {
        let tz = "America/Chicago"
        let city = try XCTUnwrap(Cities.search("Chicago").first)
        let fix = try XCTUnwrap(Coordinate(latitude: 41.9, longitude: -87.6))

        let guess = LocationSettings().resolve(timeZoneID: tz)
        XCTAssertEqual(LocationStatus.make(resolved: guess, settings: LocationSettings(), permission: .notDetermined),
                       LocationStatus(kind: .approximate, text: "Approximate, from your time zone"))
        XCTAssertEqual(LocationStatus.make(resolved: guess, settings: LocationSettings(), permission: .denied).kind, .denied)
        let waiting = LocationSettings(useSystemLocation: true)
        XCTAssertEqual(LocationStatus.make(resolved: waiting.resolve(timeZoneID: tz), settings: waiting, permission: .allowed).text,
                       "Waiting for this Mac's location. Estimated from your time zone for now.")
        XCTAssertEqual(LocationStatus.make(resolved: nil, settings: LocationSettings(), permission: .allowed).kind, .none)

        let fixed = LocationSettings(useSystemLocation: true, lastFix: fix)
        let precise = LocationStatus.make(resolved: fixed.resolve(timeZoneID: tz), settings: fixed, permission: .allowed)
        XCTAssertEqual(precise, LocationStatus(kind: .precise, text: "This Mac's location, rounded to about 1 km"))
        XCTAssertFalse(precise.offersPreciseLocation)

        let picked = LocationSettings(city: city)
        XCTAssertEqual(LocationStatus.make(resolved: picked.resolve(timeZoneID: tz), settings: picked, permission: .denied),
                       LocationStatus(kind: .precise, text: "Chicago, US"), "A city is used even with location access off")
    }

    func testUsePreciseLocationAsksOrOpensSettings() throws {
        let fixer = FakeFixer()
        let (model, _, store) = try makeModel(fixer: fixer)
        XCTAssertEqual(model.usePreciseLocation(), .askedPermission)
        XCTAssertEqual(fixer.permissionRequests, 1)
        XCTAssertTrue(store.loadConfig().value.schedule.location.useSystemLocation)

        fixer.permission = .allowed
        let before = fixer.fixRequests
        XCTAssertEqual(model.usePreciseLocation(), .locating)
        XCTAssertEqual(fixer.fixRequests, before + 1)

        fixer.permission = .denied
        XCTAssertEqual(model.usePreciseLocation(), .openSettings)
        XCTAssertEqual(fixer.permissionRequests, 1, "macOS does not prompt again once access is off")
    }

    // MARK: Rule editing

    func testADraftEditsSceneTimeOffsetAndDays() throws {
        let rule = dayNightRules()[1]
        var draft = RuleDraft(rule: rule)
        XCTAssertFalse(draft.isNew)
        XCTAssertEqual(draft.rule, rule, "An untouched draft saves the same rule")

        draft.when = .sunset
        draft.offsetMinutes = -20
        draft.days = .weekdays
        draft.scene = Scene(appearance: .light)
        draft.isEnabled = false
        let edited = try XCTUnwrap(draft.rule)
        XCTAssertEqual(edited.id, rule.id)
        XCTAssertEqual(edited.trigger, .solar(event: .sunset, offsetMinutes: -20, fallback: LocalTime(hour: 19, minute: 0)))
        XCTAssertEqual(edited.days, .weekdays)
        XCTAssertEqual(edited.scene, Scene(appearance: .light))
        XCTAssertFalse(edited.isEnabled)

        draft.when = .time
        draft.time = LocalTime(hour: 21, minute: 30)
        XCTAssertEqual(draft.rule?.trigger, .fixed(time: LocalTime(hour: 21, minute: 30)))

        draft.days = []
        XCTAssertNil(draft.rule)
        XCTAssertEqual(draft.problem, "Pick at least one day.")

        let new = RuleDraft(newWith: Scene(appearance: .dark))
        XCTAssertTrue(new.isNew)
        XCTAssertEqual(new.rule?.trigger, .solar(event: .sunset, offsetMinutes: 0, fallback: LocalTime(hour: 19, minute: 0)))
        XCTAssertEqual(new.rule?.days, .everyDay)
    }

    func testRuleText() {
        XCTAssertEqual(RuleDraft.offsetText(0, when: .sunset), "At sunset")
        XCTAssertEqual(RuleDraft.offsetText(-20, when: .sunset), "20 minutes before sunset")
        XCTAssertEqual(RuleDraft.offsetText(65, when: .sunrise), "1 hour 5 minutes after sunrise")
        XCTAssertEqual(RuleDraft.offsetText(-120, when: .civilDusk), "2 hours before civil dusk")
        XCTAssertEqual(RuleDraft.offsetText(1, when: .civilDawn), "1 minute after civil dawn")

        XCTAssertEqual(RuleDraft.daysText(.everyDay), "Every day")
        XCTAssertEqual(RuleDraft.daysText(.weekdays), "Weekdays")
        XCTAssertEqual(RuleDraft.daysText(.weekends), "Weekends")
        XCTAssertEqual(RuleDraft.daysText([.monday, .wednesday, .friday]), "Mon, Wed, Fri")
        XCTAssertEqual(RuleDraft.daysText([]), "No days")

        XCTAssertEqual(RuleDraft.whenText(dayNightRules()[0]), "7:00 AM · Every day")
        let solar = Rule(trigger: .solar(event: .sunset, offsetMinutes: -20, fallback: nil), days: .weekends,
                         scene: Scene(appearance: .dark))
        XCTAssertEqual(RuleDraft.whenText(solar), "Sunset - 20 min · Weekends")
    }

    func testSceneChoicesKeepARulesOwnScene() {
        let quick = AppConfig.defaultQuickScenes
        XCTAssertEqual(RuleDraft.sceneChoices(quickScenes: quick, current: Scene(appearance: .dark)).map(\.name), ["Light", "Dark"])
        let warm = Scene(appearance: .dark, nightShift: .on(warmth: 0.5))
        let choices = RuleDraft.sceneChoices(quickScenes: quick, current: warm)
        XCTAssertEqual(choices.map(\.name), ["Dark, Night Shift on", "Light", "Dark"])
        XCTAssertEqual(choices.first?.scene, warm)
    }

    func testRulesCanBeAddedEditedAndDeleted() throws {
        let (model, applier, store) = try makeModel()
        let dark = Rule(trigger: .fixed(time: LocalTime(hour: 19, minute: 0)), scene: Scene(appearance: .dark))
        XCTAssertTrue(model.saveRule(dark))
        XCTAssertEqual(store.loadConfig().value.schedule.rules, [dark])
        XCTAssertEqual(model.outcome, ActionOutcome(done: "Rule added.", problems: []))
        XCTAssertEqual(applier.applied.last, Scene(appearance: .dark), "Saving applies what the schedule wants now")

        var draft = RuleDraft(rule: dark)
        draft.time = LocalTime(hour: 21, minute: 0)
        XCTAssertTrue(model.saveRule(try XCTUnwrap(draft.rule)))
        XCTAssertEqual(store.loadConfig().value.schedule.rules.map(\.trigger), [.fixed(time: LocalTime(hour: 21, minute: 0))])
        XCTAssertEqual(model.outcome?.done, "Rule saved.")

        var tooFar = dark
        tooFar.trigger = .solar(event: .sunset, offsetMinutes: 800, fallback: nil)
        XCTAssertFalse(model.saveRule(tooFar), "Offsets past 12 hours are refused")
        var noDays = dark
        noDays.days = []
        XCTAssertFalse(model.saveRule(noDays))
        XCTAssertEqual(store.loadConfig().value.schedule.rules.count, 1)

        model.deleteRule(id: dark.id)
        XCTAssertEqual(store.loadConfig().value.schedule.rules, [])
        XCTAssertEqual(model.outcome?.done, "Rule deleted.")
        XCTAssertFalse(model.hasRules)
    }

    // MARK: Copy

    func testWindowMessagesNameNoFiles() {
        let errors: [ConfigStoreError] = [
            .unreadable(file: "config.json", keptAs: "config.unreadable-1.json", reason: "not valid JSON"),
            .newerVersion(file: "state.json", found: 9, keptAs: nil),
            .wouldOverwrite(file: "config.json")
        ]
        for error in errors {
            XCTAssertFalse(error.message.contains("config.json"), error.message)
            XCTAssertFalse(error.message.contains("state.json"), error.message)
            XCTAssertFalse(error.message.contains("Library"), error.message)
        }
        XCTAssertTrue(errors[0].message.hasPrefix("Your settings could not be read"), errors[0].message)
        XCTAssertTrue(errors[0].message.contains("kept as config.unreadable-1.json"), "The kept copy can still be found")
        XCTAssertTrue(errors[1].message.hasPrefix("Halflit's saved state came from a newer version"), errors[1].message)
    }
}
