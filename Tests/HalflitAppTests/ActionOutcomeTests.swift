import Foundation
import PlatformKit
import SchedulerCore
import XCTest
@testable import HalflitApp

/// The outcome the popover and the Schedule window show after a pause, resume, scene pick or setup.
@MainActor final class ActionOutcomeTests: XCTestCase {
    func makeModel(configJSON: String? = nil, now: Date = chicagoTime(2026, 12, 15, 20, 0)) throws -> (AppModel, FakeApplier, ConfigStore) {
        let directory = try makeTempDirectory()
        if let configJSON { try Data(configJSON.utf8).write(to: directory.appending(path: ConfigStore.configName)) }
        let store = ConfigStore(directory: directory, now: { now })
        let applier = FakeApplier()
        let model = AppModel(store: store, makeApplier: { _, _ in applier }, makeSignals: { _ in FakeSignals() },
                             wake: FakeWake(), fixer: FakeFixer(), loginService: FakeLoginService(),
                             activation: FakeActivation(), now: { now }, timeZone: { chicago })
        model.start(workspace: NotificationCenter(), local: NotificationCenter())
        return (model, applier, store)
    }

    func quick(_ model: AppModel, _ name: String) throws -> QuickScene {
        try XCTUnwrap(model.config.quickScenes.first { $0.name == name })
    }

    let autoNotice = Notice(SceneApplier.macOSAutoReason, asksAppearancePermission: true)

    func testPickingASceneWhileAutoIsOnShowsTheReasonAndTheSettingsButton() throws {
        let (model, applier, _) = try makeModel()
        applier.results[.appearance] = .unavailable(SceneApplier.macOSAutoReason)
        model.pick(try quick(model, "Light"))
        let outcome = try XCTUnwrap(model.outcome)
        XCTAssertFalse(outcome.succeeded)
        XCTAssertEqual(outcome.problems, [autoNotice])
        XCTAssertEqual(SettingsFix.appearance.buttonTitle, "Open Appearance Settings")
        XCTAssertFalse(model.notices.contains(autoNotice), "The outcome shows it, so the notice list does not repeat it")
    }

    func testPickingTheAppearanceMacOSAlreadyShowsStillSaysAutoIsOn() throws {
        let (model, applier, _) = try makeModel()
        applier.observed = Scene(appearance: .dark)
        applier.results[.appearance] = .unavailable(SceneApplier.macOSAutoReason)
        model.pick(try quick(model, "Dark"))
        XCTAssertEqual(model.outcome?.problems, [autoNotice])
    }

    func testADeniedAutomationPermissionSaysSoAndOffersItsSettings() throws {
        let (model, applier, _) = try makeModel()
        applier.results[.appearance] = .failed(PlatformError.automationDenied.message)
        model.pick(try quick(model, "Dark"))
        let problem = try XCTUnwrap(model.outcome?.problems.first)
        XCTAssertEqual(problem.fix, .automation)
        XCTAssertTrue(problem.text.contains("System Events"), problem.text)
        XCTAssertTrue(problem.text.contains("Privacy & Security > Automation"), problem.text)
        XCTAssertEqual(SettingsFix.automation.buttonTitle, "Open Automation Settings")
    }

    func testAHelperFailureThatArrivesLaterIsShown() throws {
        let (model, applier, _) = try makeModel()
        applier.results[.nightShift] = .failed("The helper could not be reached")
        model.pick(QuickScene(name: "Warm", scene: Scene(nightShift: .on(warmth: 0.5))))
        XCTAssertEqual(model.outcome?.problems, [Notice("nightShift: The helper could not be reached")])
    }

    func testOutcomesAreReplacedByTheNextActionAndClearedWhenThePopoverCloses() throws {
        let (model, applier, _) = try makeModel()
        XCTAssertNil(model.outcome, "Nothing to show before an action")

        model.pick(try quick(model, "Dark"))
        XCTAssertEqual(model.outcome, ActionOutcome(done: "Dark is on until the next switch.", problems: []))

        applier.results[.appearance] = .unavailable(SceneApplier.macOSAutoReason)
        model.pick(try quick(model, "Light"))
        XCTAssertEqual(model.outcome?.succeeded, false)

        applier.results = [:]
        model.pick(try quick(model, "Light"))
        XCTAssertEqual(model.outcome, ActionOutcome(done: "Light is on until the next switch.", problems: []),
                       "The next successful action clears the failure")

        model.clearOutcome()
        XCTAssertNil(model.outcome)
        model.setPaused(true)
        model.clearOutcome()
        model.setPaused(false)
        XCTAssertEqual(model.outcome?.problems, [], "A cleared outcome does not come back")
    }

    func testPauseAndResumeShowTheirOutcome() throws {
        let (model, applier, _) = try makeModel()
        model.setPaused(true)
        XCTAssertEqual(model.outcome, ActionOutcome(done: "Schedule paused. Halflit switches nothing until you resume.", problems: []))
        applier.results[.appearance] = .failed("System Events said no")
        model.addStarterRules()
        model.setPaused(false)
        XCTAssertEqual(model.outcome?.done, "Schedule resumed. Halflit switches on schedule again.")
        XCTAssertEqual(model.outcome?.problems, [Notice("appearance: System Events said no")],
                       "Resuming applies the schedule, and what failed is shown")
    }

    func testFirstRunAddsExactlyLightAtSunriseAndDarkAtSunset() throws {
        let (model, applier, store) = try makeModel()
        XCTAssertFalse(model.hasRules)
        model.addStarterRules()
        let rules = store.loadConfig().value.schedule.rules
        XCTAssertEqual(rules.count, 2)
        XCTAssertEqual(rules.map(\.scene), [Scene(appearance: .light), Scene(appearance: .dark)])
        let triggers = rules.compactMap { rule -> (SolarEvent, Int)? in
            guard case .solar(let event, let offset, _) = rule.trigger else { return nil }
            return (event, offset)
        }
        XCTAssertEqual(triggers.map(\.0), [.sunrise, .sunset])
        XCTAssertEqual(triggers.map(\.1), [0, 0])
        XCTAssertTrue(rules.allSatisfy { $0.days == .everyDay && $0.isEnabled })
        XCTAssertTrue(model.hasRules)
        XCTAssertEqual(applier.applied, [Scene(appearance: .dark)], "20:00 in December is after sunset")
        XCTAssertEqual(model.outcome, ActionOutcome(done: "Added Light at sunrise and Dark at sunset.", problems: []))

        model.addStarterRules()
        XCTAssertEqual(store.loadConfig().value.schedule.rules.count, 2, "A second tap adds nothing")
    }

    func testOpeningSettingsFallsBackToSystemSettings() {
        var opened: [URL] = []
        var fallbacks = 0
        SettingsFix.appearance.open(openURL: { opened.append($0); return true }, openSystemSettings: { fallbacks += 1 })
        XCTAssertEqual(opened.map(\.absoluteString), ["x-apple.systempreferences:com.apple.Appearance-Settings.extension"])
        XCTAssertEqual(fallbacks, 0)

        SettingsFix.automation.open(openURL: { opened.append($0); return false }, openSystemSettings: { fallbacks += 1 })
        XCTAssertEqual(opened.last?.absoluteString, "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")
        XCTAssertEqual(fallbacks, 1)
    }

    // MARK: Appearance permission

    /// A model whose schedule is refused because macOS Auto is on, after a Light pick.
    func makeAutoModel() throws -> (AppModel, FakeApplier) {
        let (model, applier, _) = try makeModel()
        applier.macOSAuto = true
        applier.results[.appearance] = .unavailable(SceneApplier.macOSAutoReason)
        model.pick(try quick(model, "Light"))
        return (model, applier)
    }

    func testTheMacOSAutoProblemAsksPermissionInsteadOfShowingANotice() throws {
        let (model, applier) = try makeAutoModel()
        XCTAssertEqual(model.outcome?.problems, [autoNotice])
        XCTAssertEqual(model.appearancePermission, .ask)
        XCTAssertFalse(model.notices.contains { $0.asksAppearancePermission }, "The permission card replaces the notice")
        XCTAssertEqual(applier.allowCalls, 0, "Nothing turns Auto off until the user chooses Allow")
        XCTAssertFalse(autoNotice.text.contains("Appearance:"))
        XCTAssertFalse(autoNotice.text.contains("System Settings"))
    }

    func testOtherNoticesDoNotAskPermission() throws {
        let (model, _, _) = try makeModel()
        model.pick(try quick(model, "Dark"))
        XCTAssertNil(model.appearancePermission)
        XCTAssertFalse(Notice("Something else").asksAppearancePermission)
    }

    func testAllowTurnsOffMacOSAutoAndShowsTheCheck() throws {
        let (model, applier) = try makeAutoModel()
        model.allowAppearanceManagement()
        XCTAssertEqual(applier.allowCalls, 1)
        XCTAssertFalse(applier.macOSAuto)
        XCTAssertEqual(model.appearancePermission, .allowed, "The green check shows once Auto reads back as off")
        XCTAssertTrue(applier.applied.last?.appearance == .light, "applied: \(applier.applied) observed: \(applier.observed)")

        model.finishAppearanceAllowed()
        XCTAssertNil(model.appearancePermission, "The check goes away after it has been shown")
        XCTAssertEqual(AppModel.appearanceAllowedDuration, .milliseconds(2500))
    }

    func testAFailedAllowShowsTheErrorAndTryAgainCanSucceed() throws {
        let (model, applier) = try makeAutoModel()
        applier.allowFails = true
        model.allowAppearanceManagement()
        XCTAssertEqual(applier.allowCalls, 0)
        XCTAssertTrue(applier.macOSAuto)
        guard case .failed(let why)? = model.appearancePermission else {
            return XCTFail("Expected the error state, got \(String(describing: model.appearancePermission))")
        }
        XCTAssertTrue(why.contains("could not turn off macOS Auto"), why)

        applier.allowFails = false
        model.allowAppearanceManagement()
        XCTAssertEqual(model.appearancePermission, .allowed)
    }

    func testNotNowHidesThePermissionCardForTheSessionAndChangesNothing() throws {
        let (model, applier) = try makeAutoModel()
        model.dismissAppearancePermission()
        XCTAssertNil(model.appearancePermission)
        XCTAssertEqual(applier.allowCalls, 0)
        XCTAssertTrue(applier.macOSAuto)

        model.pick(try quick(model, "Dark"))
        XCTAssertNil(model.appearancePermission, "Still hidden after another action while Auto is on")
    }
}
