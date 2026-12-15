import Foundation
import PlatformKit
import SchedulerCore
import XCTest
@testable import HalflitApp

@MainActor final class AppModelTests: XCTestCase {
    struct Parts {
        let model: AppModel
        let store: ConfigStore
        let applier: FakeApplier
        let fixer: FakeFixer
        let login: FakeLoginService
        let activation: FakeActivation
    }

    func makeModel(configJSON: String? = nil, now: Date = chicagoTime(2026, 12, 15, 20, 0)) throws -> Parts {
        let directory = try makeTempDirectory()
        if let configJSON { try Data(configJSON.utf8).write(to: directory.appending(path: ConfigStore.configName)) }
        let store = ConfigStore(directory: directory, now: { now })
        let applier = FakeApplier()
        let fixer = FakeFixer()
        let login = FakeLoginService()
        let activation = FakeActivation()
        let model = AppModel(store: store, makeApplier: { _, _ in applier }, makeSignals: { _ in FakeSignals() },
                             wake: FakeWake(), fixer: fixer, loginService: login, activation: activation,
                             now: { now }, timeZone: { chicago })
        return Parts(model: model, store: store, applier: applier, fixer: fixer, login: login, activation: activation)
    }

    func testStartRunsTheFirstStepWithoutTouchingLoginOrLocation() throws {
        let p = try makeModel()
        p.model.start(workspace: NotificationCenter(), local: NotificationCenter())
        XCTAssertEqual(p.model.status().current, "Nothing scheduled")
        XCTAssertEqual(p.model.status().next, "No switches scheduled")
        XCTAssertEqual(p.model.loginState, .off)
        XCTAssertEqual(p.login.registers, 0)
        XCTAssertEqual(p.fixer.permissionRequests + p.fixer.fixRequests, 0)
        XCTAssertEqual(p.applier.applied, [])
    }

    func testACorruptConfigIsReportedAndKeptAside() throws {
        let p = try makeModel(configJSON: "{ nope")
        XCTAssertEqual(p.model.problemsToShow.count, 1)
        XCTAssertTrue(p.model.problemsToShow[0].contains("config.unreadable-"))
        XCTAssertEqual(p.model.config, AppConfig())
    }

    func testStarterRulesAreSavedAndApplied() throws {
        let p = try makeModel()
        p.model.start(workspace: NotificationCenter(), local: NotificationCenter())
        p.model.addStarterRules()
        XCTAssertEqual(p.store.loadConfig().value.schedule.rules.count, 2)
        XCTAssertEqual(p.applier.applied, [Scene(appearance: .dark)], "20:00 in December is after sunset")
        // No location yet: the time-zone default is used and the banner says so.
        XCTAssertEqual(p.model.status().banner,
                       "Location is approximate, from your time zone. Set your city for accurate sunrise and sunset.")
        p.model.choose(Cities.search("Chicago").first)
        XCTAssertNil(p.model.status().banner)
    }

    func testTurningOnLocationAsksOnceThenStoresARoundedFix() throws {
        let p = try makeModel()
        p.model.setUseSystemLocation(true)
        XCTAssertEqual(p.fixer.permissionRequests, 1)
        XCTAssertEqual(p.fixer.fixRequests, 0)

        p.fixer.permission = .allowed
        p.fixer.nextFix = Coordinate(latitude: 41.87811, longitude: -87.62979)
        p.fixer.onPermissionChange?()
        XCTAssertEqual(p.model.locationPermission, .allowed)
        let saved = p.store.loadConfig().value.schedule.location
        XCTAssertEqual(saved.lastFix, Coordinate(latitude: 41.88, longitude: -87.63))
        XCTAssertEqual(p.model.locationDescription, "Approximate location from this Mac")
        XCTAssertNotNil(p.store.loadState().value.lastLocationFix)

        p.model.setUseSystemLocation(false)
        XCTAssertNil(p.store.loadConfig().value.schedule.location.lastFix, "Turning it off forgets the fix")
    }

    func testManualCoordinatesAreValidated() throws {
        let p = try makeModel()
        XCTAssertFalse(p.model.setManual(latitude: 91, longitude: 0))
        XCTAssertTrue(p.model.setManual(latitude: 64.1466, longitude: -21.9426))
        XCTAssertEqual(p.store.loadConfig().value.schedule.location.manual, Coordinate(latitude: 64.15, longitude: -21.94))
    }

    func testLaunchAtLoginFromTheModel() throws {
        let p = try makeModel()
        p.model.setLaunchAtLogin(true)
        XCTAssertEqual(p.model.loginState, .on)
        p.model.setLaunchAtLogin(false)
        XCTAssertEqual(p.model.loginState, .off)
    }

    func testScheduleWindowShowsADockIconOnlyWhileOpen() throws {
        let p = try makeModel()
        p.model.scheduleWindowOpened()
        p.model.scheduleWindowOpened()
        p.model.scheduleWindowClosed()
        XCTAssertEqual(p.activation.calls, [true])
        p.model.scheduleWindowClosed()
        p.model.scheduleWindowClosed()
        XCTAssertEqual(p.activation.calls, [true, false])
    }

    func testPauseAndQuickScenesFromThePopover() throws {
        let p = try makeModel(configJSON: nil)
        p.model.start(workspace: NotificationCenter(), local: NotificationCenter())
        p.model.setPaused(true)
        XCTAssertEqual(p.model.status().hold, "Paused")
        p.model.setPaused(false)
        XCTAssertNil(p.model.status().hold)
        p.model.pick(try XCTUnwrap(p.model.config.quickScenes.first { $0.name == "Dark" }))
        XCTAssertEqual(p.applier.applied, [Scene(appearance: .dark)])
    }
}
