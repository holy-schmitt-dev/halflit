import Foundation
import PlatformKit
import SchedulerCore
import XCTest
@testable import HalflitApp

/// The Looks, Hold and Settings sections: what their controls save and show.
@MainActor final class EdgeSectionsTests: XCTestCase {
    private let evening = Trigger.fixed(time: LocalTime(hour: 18, minute: 0))

    func makeModel(_ config: AppConfig = AppConfig(), prober: FakeProber? = nil) throws -> (AppModel, ConfigStore, FakeApplier) {
        // 8 PM: an evening rule is in effect.
        let now = chicagoTime(2026, 12, 15, 20, 0)
        let store = ConfigStore(directory: try makeTempDirectory(), now: { now })
        try store.saveConfig(config)
        let applier = FakeApplier()
        let model = AppModel(store: store, makeApplier: { _, _ in applier }, makeSignals: { _ in FakeSignals() },
                             wake: FakeWake(), fixer: FakeFixer(), loginService: FakeLoginService(),
                             activation: FakeActivation(), now: { now }, timeZone: { chicago }, prober: prober)
        model.start(workspace: NotificationCenter(), local: NotificationCenter())
        return (model, store, applier)
    }

    // MARK: Looks

    func testEditingALookIsSavedAndLeavesTheOtherAlone() throws {
        let (model, store, _) = try makeModel()
        model.setWarmth(60, in: .dark)
        XCTAssertTrue(model.editLook(.dark) { $0.displayBrightness = 40; $0.trueTone = false })
        XCTAssertEqual(store.loadConfig().value.quickScenes, [
            QuickScene(name: "Light", scene: Scene(appearance: .light)),
            QuickScene(name: "Dark", scene: Scene(appearance: .dark, trueTone: false, nightShift: .on(warmth: 0.6), displayBrightness: 40))
        ])
    }

    func testRulesThatSwitchToALookFollowItsEdits() throws {
        let own = Scene(appearance: .dark, keyboardBacklight: 20)
        let (model, store, applier) = try makeModel(AppConfig(schedule: Schedule(rules: [
            Rule(trigger: evening, scene: Scene(appearance: .dark)),
            Rule(trigger: .fixed(time: LocalTime(hour: 7, minute: 0)), scene: Scene(appearance: .light)),
            Rule(trigger: .fixed(time: LocalTime(hour: 12, minute: 0)), scene: own)
        ])))
        model.setWarmth(60, in: .dark)
        let rules = store.loadConfig().value.schedule.rules
        XCTAssertEqual(rules[0].scene, model.look(.dark))
        XCTAssertEqual(rules[1].scene, Scene(appearance: .light))
        XCTAssertEqual(rules[2].scene, own, "a rule with settings of its own keeps them")
        XCTAssertEqual(applier.applied.last?.nightShift, .on(warmth: 0.6), "Dark is on, so the change applies now")
        XCTAssertEqual(rules.map(model.title), ["Dark", "Light", "Dark, Keyboard backlight 20%"])
    }

    /// Each setting follows the most recent rule that set it, so what Dark does not set carries over
    /// from Light.
    func testTheOtherLookAppliesOnlyWhatTheOneThatIsOnLeavesUnset() throws {
        let (model, _, applier) = try makeModel(AppConfig(schedule: Schedule(rules: [
            Rule(trigger: evening, scene: Scene(appearance: .dark)),
            Rule(trigger: .fixed(time: LocalTime(hour: 7, minute: 0)), scene: Scene(appearance: .light))
        ])))
        model.setWarmth(60, in: .dark)
        let applied = applier.applied
        model.setWarmth(20, in: .light)
        XCTAssertEqual(applier.applied, applied, "Dark sets its own warmth")
        model.editLook(.light) { $0.displayBrightness = 80 }
        XCTAssertEqual(applier.applied.last, Scene(displayBrightness: 80), "Dark leaves brightness alone")
    }

    func testARulesOwnSceneNeverSharesALooksName() {
        let quick = [QuickScene(name: "Light", scene: Scene(appearance: .light, displayBrightness: 80))]
        let choices = RuleDraft.sceneChoices(quickScenes: quick, current: Scene(appearance: .light))
        XCTAssertEqual(choices.map(\.name), ["Light (this rule)", "Light"])
    }

    func testClearingASettingLeavesItAlone() throws {
        let (model, _, _) = try makeModel()
        model.setWarmth(0, in: .light)
        XCTAssertEqual(model.look(.light).nightShift, .off)
        XCTAssertEqual(AppModel.warmth(model.look(.light)), 0)
        model.setWarmth(nil, in: .light)
        model.setWallpaper("/tmp/day.heic", in: .light)
        model.setWallpaper(nil, in: .light)
        model.setTheme(" Novel ", for: .terminal, in: .light)
        XCTAssertEqual(model.look(.light).devThemes, DevThemes(terminal: "Novel"))
        model.setTheme("  ", for: .terminal, in: .light)
        XCTAssertEqual(model.look(.light), Scene(appearance: .light))
    }

    func testEachLookSetsItsOwnWallpaper() throws {
        let (model, _, _) = try makeModel()
        model.setWallpaper("/tmp/day.heic", in: .light)
        model.setWallpaper("/tmp/night.heic", in: .dark)
        XCTAssertEqual(model.look(.light).wallpaper, WallpaperPair(lightImagePath: "/tmp/day.heic"))
        XCTAssertEqual(model.look(.dark).wallpaper, WallpaperPair(darkImagePath: "/tmp/night.heic"))
    }

    func testInvalidLooksAreRejected() throws {
        let (model, _, _) = try makeModel()
        XCTAssertFalse(model.editLook(.light) { $0.displayBrightness = 140 })
        XCTAssertEqual(model.look(.light), Scene(appearance: .light))
    }

    func testALookMissingFromTheFileIsAddedBack() throws {
        let reading = QuickScene(name: "Reading", scene: Scene(displayBrightness: 50))
        let (model, store, _) = try makeModel(AppConfig(quickScenes: [reading]))
        model.setWarmth(40, in: .dark)
        XCTAssertEqual(store.loadConfig().value.quickScenes.map(\.name), ["Reading", "Dark"])
        XCTAssertEqual(model.otherQuickScenes, [reading])
    }

    func testApplyingALookAppliesWhatItSets() throws {
        let (model, _, applier) = try makeModel()
        model.setWarmth(30, in: .light)
        model.applyLook(.light)
        XCTAssertEqual(applier.applied.last, model.look(.light))
        XCTAssertEqual(model.outcome?.succeeded, true)
    }

    func testLooksShowsOnlyFeaturesThisMacHas() throws {
        let prober = FakeProber()
        prober.missing = ["trueTone"]
        let (model, _, _) = try makeModel(prober: prober)
        XCTAssertFalse(model.canUse("nightShift"), "not checked yet")
        XCTAssertEqual(model.unusableLookFeatures, [])
        model.checkPrivateFeatures()
        XCTAssertTrue(model.canUse("nightShift"))
        XCTAssertFalse(model.canUse("trueTone"))
        model.setPrivateFeature("displayBrightness", on: false)
        XCTAssertFalse(model.canUse("displayBrightness"))
        XCTAssertEqual(Set(model.unusableLookFeatures), ["True Tone", "Display brightness"])
    }

    func testHandEditedSettingsWithoutAControlAreNamed() throws {
        let (model, _, _) = try makeModel()
        XCTAssertNil(model.otherSettings(Scene(appearance: .dark, devThemes: DevThemes(terminal: "Pro"))))
        XCTAssertEqual(model.otherSettings(Scene(devThemes: DevThemes(xcode: "Dusk"), keyboardBacklight: 20)),
                       "Also sets: Keyboard backlight 20%, Xcode theme \"Dusk\"")
    }

    func testOnlyInstalledAppsGetATheme() throws {
        let home = try makeTempDirectory()
        XCTAssertEqual(AppModel.installedThemedApps(home: home), [.terminal])
        let settings = try XCTUnwrap(EditorSettingsAdapter.defaultSettingsURL(for: .cursor, home: home))
        try FileManager.default.createDirectory(at: settings.deletingLastPathComponent(), withIntermediateDirectories: true)
        XCTAssertEqual(AppModel.installedThemedApps(home: home), [.terminal, .cursor])
    }

    func testBarSliderText() {
        XCTAssertEqual([nil, 0, 60].map(BarSlider.text), ["Not set", "Off", "60%"])
    }

    /// Each half keeps its own colors whatever the window shows.
    func testLookHalvesPassAA() {
        for (background, palette, ring) in [(Edge.sunRGB, EdgePalette.light, Edge.curveOverSunRGB), (Edge.nightRGB, .dark, Edge.focusRGB)] {
            XCTAssertGreaterThanOrEqual(palette.text.contrastRatio(with: background), 4.5)
            XCTAssertGreaterThanOrEqual(palette.secondaryText.contrastRatio(with: background), 4.5)
            XCTAssertGreaterThanOrEqual(ring.contrastRatio(with: background), 3)
        }
    }

    // MARK: Hold

    func testHoldExplanations() {
        XCTAssertEqual(HoldLimit(seconds: 7_200).explanation, "After 2 hours, the switch applies even if one of these is still on.")
        XCTAssertEqual(HoldLimit(seconds: nil).explanation, "The switch waits as long as one of these is on.")
    }

    // MARK: Settings

    func testTheLastLocationChosenWins() throws {
        var config = AppConfig()
        config.schedule.location = LocationSettings(useSystemLocation: true, lastFix: Coordinate(latitude: 48.85, longitude: 2.35))
        let (model, _, _) = try makeModel(config)
        XCTAssertEqual(model.runner.location?.source, .approximateFix)
        let city = try XCTUnwrap(Cities.search("Chicago").first)
        model.choose(city)
        XCTAssertEqual(model.runner.location?.source, .city)
        XCTAssertTrue(model.setManual(latitude: 64.15, longitude: -21.94))
        XCTAssertEqual(model.runner.location?.coordinate, Coordinate(latitude: 64.15, longitude: -21.94))
    }
}
