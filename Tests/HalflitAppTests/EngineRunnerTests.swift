import AppKit
import PlatformKit
import SchedulerCore
import XCTest
@testable import HalflitApp

/// An engine runner wired to fakes, an injected clock and fresh notification centers.
@MainActor final class Harness {
    let clock: TestClock
    let applier = FakeApplier()
    let signals = FakeSignals()
    let wake = FakeWake()
    let workspace = NotificationCenter()
    let local = NotificationCenter()
    var timeZone = chicago
    var saved: [RuntimeState] = []
    var events: [EngineRunner.Reason] = []
    private(set) var runner: EngineRunner!

    init(now: Date, rules: [Rule], state: RuntimeState = RuntimeState()) {
        clock = TestClock(now)
        runner = EngineRunner(config: AppConfig(schedule: Schedule(rules: rules)), state: state, applier: applier,
                              signals: signals, wake: wake, now: { [unowned self] in clock.now },
                              timeZone: { [unowned self] in timeZone },
                              saveState: { [unowned self] in saved.append($0) })
        runner.onSystemEvent = { [unowned self] in events.append($0) }
        runner.observe(workspace: workspace, local: local)
    }

    /// Moves the clock and fires the armed timer.
    func fire(at date: Date) {
        clock.now = date
        wake.fire()
    }
}

@MainActor final class EngineRunnerTests: XCTestCase {
    let dark = Scene(appearance: .dark)
    let light = Scene(appearance: .light)

    func waitUntil(_ condition: @escaping () -> Bool) async {
        var tries = 0
        while !condition(), tries < 300 {
            tries += 1
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    func testLaunchAppliesTheDesiredSceneAndArmsTheNextSwitch() {
        let h = Harness(now: chicagoTime(2026, 12, 15, 18, 30), rules: dayNightRules())
        h.runner.evaluate(.launch)
        XCTAssertEqual(h.applier.applied, [light])
        XCTAssertEqual(h.wake.armed, chicagoTime(2026, 12, 15, 19, 0))
        XCTAssertEqual(h.runner.state.lastApplied, light)
        XCTAssertEqual(h.saved.last?.lastApplied, light)
    }

    func testTimerAppliesTheSwitchAndSleepsAtMostAnHour() {
        let h = Harness(now: chicagoTime(2026, 12, 15, 18, 30), rules: dayNightRules())
        h.runner.evaluate(.launch)
        h.fire(at: chicagoTime(2026, 12, 15, 19, 0))
        XCTAssertEqual(h.applier.applied, [light, dark])
        // The next switch is 7:00 tomorrow, but the runner checks again within the hour.
        XCTAssertEqual(h.wake.armed, chicagoTime(2026, 12, 15, 20, 0))
        XCTAssertEqual(h.events, [.timer])
    }

    func testOnlyDifferencesAreApplied() {
        let h = Harness(now: chicagoTime(2026, 12, 15, 12, 0), rules: dayNightRules())
        h.applier.observed = light
        h.runner.evaluate(.launch)
        h.fire(at: chicagoTime(2026, 12, 15, 13, 0))
        XCTAssertEqual(h.applier.applied, [])
        XCTAssertEqual(h.runner.lastStep?.decision, .nothingPending)
        XCTAssertEqual(h.signals.reads, 0, "Guard signals are read only when a switch is pending")
    }

    func testWakeNotificationCatchesUpAfterSleepingThroughASwitch() async {
        let h = Harness(now: chicagoTime(2026, 12, 15, 18, 30), rules: dayNightRules())
        h.runner.evaluate(.launch)
        h.clock.now = chicagoTime(2026, 12, 15, 23, 10)
        h.workspace.post(name: NSWorkspace.didWakeNotification, object: nil)
        await waitUntil { h.applier.applied.count == 2 }
        XCTAssertEqual(h.applier.applied, [light, dark])
        XCTAssertEqual(h.events, [.wake])
    }

    func testClockAndTimeZoneChangesReevaluate() async {
        let h = Harness(now: chicagoTime(2026, 12, 15, 18, 30), rules: dayNightRules())
        h.runner.evaluate(.launch)

        // The clock jumps forward past 19:00.
        h.clock.now = chicagoTime(2026, 12, 15, 19, 30)
        h.local.post(name: .NSSystemClockDidChange, object: nil)
        await waitUntil { h.applier.applied.count == 2 }
        XCTAssertEqual(h.applier.applied.last, dark)

        // Travel to Tokyo, where it is 10:30 in the morning: Light again.
        h.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        h.local.post(name: .NSSystemTimeZoneDidChange, object: nil)
        await waitUntil { h.applier.applied.count == 3 }
        XCTAssertEqual(h.applier.applied.last, light)
        XCTAssertEqual(h.events, [.clockChange, .timeZoneChange])
    }

    func testScreenChangeAppliesTheWallpaperAgain() async {
        let pair = WallpaperPair(lightImagePath: "/tmp/light.png", darkImagePath: "/tmp/dark.png")
        let rules = [Rule(trigger: .fixed(time: LocalTime(hour: 7, minute: 0)), scene: Scene(wallpaper: pair))]
        let h = Harness(now: chicagoTime(2026, 12, 15, 12, 0), rules: rules)
        h.runner.evaluate(.launch)
        h.runner.evaluate(.timer)
        XCTAssertEqual(h.applier.applied.count, 1)

        h.local.post(name: NSApplication.didChangeScreenParametersNotification, object: nil)
        await waitUntil { h.applier.applied.count == 2 }
        XCTAssertEqual(h.applier.applied.last, Scene(wallpaper: pair))
        XCTAssertEqual(h.events, [.screenChange])
    }

    func testStoppedObserversIgnoreNotifications() async {
        let h = Harness(now: chicagoTime(2026, 12, 15, 18, 30), rules: dayNightRules())
        h.runner.stopObserving()
        h.workspace.post(name: NSWorkspace.didWakeNotification, object: nil)
        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(h.events, [])
    }

    func testConfigChangeTakesEffectAtOnce() {
        let h = Harness(now: chicagoTime(2026, 12, 15, 20, 0), rules: [])
        h.runner.evaluate(.launch)
        XCTAssertEqual(h.applier.applied, [])
        h.runner.update(config: AppConfig(schedule: Schedule(rules: dayNightRules())))
        XCTAssertEqual(h.applier.applied, [dark])
    }

    func testGuardDefersUntilTheSignalClears() {
        let h = Harness(now: chicagoTime(2026, 12, 15, 18, 30), rules: dayNightRules())
        h.applier.observed = light
        h.runner.evaluate(.launch)
        h.signals.active = [.camera]
        h.fire(at: chicagoTime(2026, 12, 15, 19, 0))
        XCTAssertEqual(h.applier.applied, [])
        XCTAssertEqual(h.wake.armed, chicagoTime(2026, 12, 15, 19, 1))
        XCTAssertEqual(h.runner.lastStep?.decision.hold?.reason, .guardSignal("Camera on"))

        h.signals.active = []
        h.fire(at: chicagoTime(2026, 12, 15, 19, 1))
        XCTAssertEqual(h.applier.applied, [dark])
    }

    func testManualChangeIsKeptUntilTheNextRuleFiring() {
        let rules = dayNightRules() + [
            Rule(name: "Late", trigger: .fixed(time: LocalTime(hour: 22, minute: 0)), scene: Scene(appearance: .dark))
        ]
        let h = Harness(now: chicagoTime(2026, 12, 15, 19, 0), rules: rules)
        h.runner.evaluate(.launch)
        XCTAssertEqual(h.applier.applied, [dark])

        // The user switches to Light by hand.
        h.applier.observed = light
        h.fire(at: chicagoTime(2026, 12, 15, 20, 0))
        h.fire(at: chicagoTime(2026, 12, 15, 21, 0))
        XCTAssertEqual(h.applier.applied, [dark], "The manual change is kept")
        XCTAssertTrue(h.runner.hasOverride(at: chicagoTime(2026, 12, 15, 21, 0)))

        // The 22:00 rule fires and the schedule takes over again.
        h.fire(at: chicagoTime(2026, 12, 15, 22, 0))
        XCTAssertEqual(h.applier.applied, [dark, dark])
        XCTAssertFalse(h.runner.hasOverride(at: chicagoTime(2026, 12, 15, 22, 0)))
    }

    func testPauseHoldsSwitchesAndResumeAppliesTheLatest() {
        let h = Harness(now: chicagoTime(2026, 12, 15, 18, 30), rules: dayNightRules())
        h.runner.evaluate(.launch)
        h.runner.setPaused(true)
        XCTAssertTrue(h.runner.isPaused)
        h.fire(at: chicagoTime(2026, 12, 15, 19, 0))
        XCTAssertEqual(h.applier.applied, [light])
        XCTAssertEqual(h.saved.last?.pauses.count, 1, "The pause is saved")

        h.clock.now = chicagoTime(2026, 12, 15, 19, 20)
        h.runner.setPaused(false)
        XCTAssertFalse(h.runner.isPaused)
        XCTAssertEqual(h.applier.applied, [light, dark])
    }

    func testQuickSceneAppliesAndHoldsUntilTheNextSwitch() {
        let h = Harness(now: chicagoTime(2026, 12, 15, 12, 0), rules: dayNightRules())
        h.runner.evaluate(.launch)
        h.runner.pick(dark)
        XCTAssertEqual(h.applier.applied, [light, dark])
        h.fire(at: chicagoTime(2026, 12, 15, 13, 0))
        XCTAssertEqual(h.applier.applied, [light, dark], "The picked scene is not undone before the next switch")

        h.fire(at: chicagoTime(2026, 12, 16, 7, 0))
        XCTAssertEqual(h.applier.applied, [light, dark, light])
    }

    func testFailuresAreRetriedAndUnavailableFeaturesAreNot() {
        let rules = [Rule(trigger: .fixed(time: LocalTime(hour: 7, minute: 0)),
                          scene: Scene(appearance: .light, nightShift: .off))]
        let h = Harness(now: chicagoTime(2026, 12, 15, 12, 0), rules: rules)
        h.applier.results = [.appearance: .failed("System Events said no"), .nightShift: .unavailable("Helper not bundled")]
        h.runner.evaluate(.launch)
        h.runner.evaluate(.timer)
        XCTAssertEqual(h.applier.applied, [Scene(appearance: .light, nightShift: .off), Scene(appearance: .light)])
        XCTAssertEqual(h.runner.lastReports.map(\.name).sorted(), ["appearance", "nightShift"])
    }

    func testAppearanceThatIsUnavailableStaysPendingWithoutLookingLikeAManualChange() {
        let h = Harness(now: chicagoTime(2026, 12, 15, 20, 0), rules: dayNightRules())
        h.applier.observed = light
        h.applier.results = [.appearance: .unavailable("macOS Appearance is set to Auto")]
        h.runner.evaluate(.launch)
        h.runner.evaluate(.timer)
        XCTAssertEqual(h.applier.applied, [dark, dark])
        XCTAssertTrue(h.runner.state.overrides.isEmpty)
    }

    func testARelaunchWithSavedStateDoesNotReapply() {
        var state = RuntimeState()
        state.lastApplied = dark
        let h = Harness(now: chicagoTime(2026, 12, 15, 21, 0), rules: dayNightRules(), state: state)
        h.applier.observed = dark
        h.runner.evaluate(.launch)
        XCTAssertEqual(h.applier.applied, [])
    }

    func testOriginalsAreSavedAfterApplying() {
        let h = Harness(now: chicagoTime(2026, 12, 15, 21, 0), rules: dayNightRules())
        h.applier.originals.terminalProfile = "Basic"
        h.runner.evaluate(.launch)
        XCTAssertEqual(h.saved.last?.originals.terminalProfile, "Basic")
    }

    func testSaveFailureIsReported() {
        let runner = EngineRunner(config: AppConfig(), state: RuntimeState(), applier: FakeApplier(), signals: FakeSignals(),
                                  wake: FakeWake(), now: { chicagoTime(2026, 12, 15, 12, 0) }, timeZone: { chicago },
                                  saveState: { _ in throw CocoaError(.fileWriteNoPermission) })
        runner.evaluate(.launch)
        XCTAssertNotNil(runner.saveError)
    }

    func testSettles() {
        XCTAssertTrue(EngineRunner.settles(.wallpaper, .skipped("Wallpaper already set")))
        XCTAssertTrue(EngineRunner.settles(.trueTone, .unavailable("Helper not bundled")))
        XCTAssertFalse(EngineRunner.settles(.appearance, .unavailable("Auto")))
        XCTAssertFalse(EngineRunner.settles(.wallpaper, .failed("Image not found")))
    }
}
