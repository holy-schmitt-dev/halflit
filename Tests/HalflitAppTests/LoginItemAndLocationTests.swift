import Foundation
import SchedulerCore
import XCTest
@testable import HalflitApp

@MainActor final class LoginItemTests: XCTestCase {
    func testOffByDefaultAndNothingIsRegistered() {
        let service = FakeLoginService()
        let item = LoginItem(service: service)
        XCTAssertEqual(item.state, .off)
        XCTAssertEqual(service.registers, 0)
    }

    func testTurningOnAndOff() {
        let service = FakeLoginService()
        let item = LoginItem(service: service)
        XCTAssertEqual(item.setEnabled(true), .on)
        XCTAssertEqual(item.setEnabled(false), .off)
        XCTAssertEqual(service.registers, 1)
        XCTAssertEqual(service.unregisters, 1)
        XCTAssertEqual(service.settingsOpened, 0)
    }

    func testRequiresApprovalOpensLoginItemsSettings() {
        let service = FakeLoginService()
        service.statusAfterRegister = .requiresApproval
        XCTAssertEqual(LoginItem(service: service).setEnabled(true), .needsApproval)
        XCTAssertEqual(service.settingsOpened, 1)
        XCTAssertEqual(LoginItemState.needsApproval.message, "Allow Halflit in System Settings > General > Login Items.")
    }

    func testRegisterErrorWhileApprovalIsNeededOpensSettings() {
        let service = FakeLoginService()
        service.status = .requiresApproval
        service.registerError = CocoaError(.featureUnsupported)
        XCTAssertEqual(LoginItem(service: service).setEnabled(true), .needsApproval)
        XCTAssertEqual(service.settingsOpened, 1)
    }

    func testOtherRegisterErrorsAreShown() {
        let service = FakeLoginService()
        service.registerError = CocoaError(.featureUnsupported)
        guard case .failed = LoginItem(service: service).setEnabled(true) else { return XCTFail("Expected failed") }
        XCTAssertEqual(service.settingsOpened, 0)
    }
}

@MainActor final class LocationProviderTests: XCTestCase {
    let now = chicagoTime(2026, 12, 15, 12, 0)
    let fix = Coordinate(latitude: 41.8781, longitude: -87.6298)!

    func refresh(_ provider: LocationProvider, settings: LocationSettings, lastFix: Date?, force: Bool = false) -> Coordinate? {
        var got: Coordinate?
        provider.refresh(settings: settings, lastFix: lastFix, now: now, force: force) { got = $0 }
        return got
    }

    func testNoFixUnlessTheUserAllowedIt() {
        let fixer = FakeFixer()
        fixer.permission = .allowed
        fixer.nextFix = fix
        XCTAssertNil(refresh(LocationProvider(fixer: fixer), settings: LocationSettings(), lastFix: nil))
        XCTAssertEqual(fixer.fixRequests, 0)

        fixer.permission = .denied
        XCTAssertNil(refresh(LocationProvider(fixer: fixer), settings: LocationSettings(useSystemLocation: true), lastFix: nil))
        XCTAssertEqual(fixer.fixRequests, 0)
    }

    func testAFixIsRoundedAndRefreshedWeekly() {
        let fixer = FakeFixer()
        fixer.permission = .allowed
        fixer.nextFix = fix
        let provider = LocationProvider(fixer: fixer)
        let first = refresh(provider, settings: LocationSettings(useSystemLocation: true), lastFix: nil)
        XCTAssertEqual(first?.latitude, 41.88)
        XCTAssertEqual(first?.longitude, -87.63)

        let settings = LocationSettings(useSystemLocation: true, lastFix: fix)
        XCTAssertNil(refresh(provider, settings: settings, lastFix: now.addingTimeInterval(-86_400)))
        XCTAssertNotNil(refresh(provider, settings: settings, lastFix: now.addingTimeInterval(-8 * 86_400)))
        XCTAssertNotNil(refresh(provider, settings: settings, lastFix: now.addingTimeInterval(-60), force: true))
        XCTAssertNotNil(refresh(provider, settings: settings, lastFix: now.addingTimeInterval(86_400)), "A fix from the future is stale")
        XCTAssertEqual(fixer.fixRequests, 4)
    }

    func testAFailedFixChangesNothing() {
        let fixer = FakeFixer()
        fixer.permission = .allowed
        XCTAssertNil(refresh(LocationProvider(fixer: fixer), settings: LocationSettings(useSystemLocation: true), lastFix: nil))
        XCTAssertEqual(fixer.fixRequests, 1)
    }

    func testLadderAndBanner() throws {
        let city = try XCTUnwrap(Cities.search("Chicago").first)
        let manual = try XCTUnwrap(Coordinate(latitude: 10, longitude: 20))
        let tz = "America/Chicago"

        let approximate = LocationSettings().resolve(timeZoneID: tz)
        XCTAssertEqual(approximate?.source, .timeZoneDefault)
        XCTAssertEqual(LocationProvider.banner(for: approximate, hasSolarRules: true),
                       "Location is approximate, from your time zone. Set your city for accurate sunrise and sunset.")
        XCTAssertNil(LocationProvider.banner(for: approximate, hasSolarRules: false), "Fixed-time rules need no location")
        XCTAssertEqual(LocationProvider.banner(for: nil, hasSolarRules: true),
                       "Solar rules need a location. Pick your city in the Schedule window.")

        let picked = LocationSettings(city: city, manual: manual).resolve(timeZoneID: tz)
        XCTAssertEqual(picked?.source, .city)
        XCTAssertNil(LocationProvider.banner(for: picked, hasSolarRules: true))
        XCTAssertEqual(LocationProvider.describe(picked, settings: LocationSettings(city: city)), "Chicago, US")

        let typed = LocationSettings(manual: manual).resolve(timeZoneID: tz)
        XCTAssertEqual(LocationProvider.describe(typed, settings: LocationSettings(manual: manual)), "10.00, 20.00")

        let fixed = LocationSettings(useSystemLocation: true, lastFix: fix, city: city).resolve(timeZoneID: tz)
        XCTAssertEqual(LocationProvider.describe(fixed, settings: LocationSettings()), "Approximate location from this Mac")
    }
}
