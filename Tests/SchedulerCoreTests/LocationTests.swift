import XCTest
@testable import SchedulerCore

final class LocationTests: XCTestCase {
    func testCoordinatesAreValidatedAndRoundedToTwoDecimals() throws {
        let c = try XCTUnwrap(Coordinate(latitude: 41.878113, longitude: -87.629799))
        XCTAssertEqual(c.latitude, 41.88)
        XCTAssertEqual(c.longitude, -87.63)
        XCTAssertNil(Coordinate(latitude: 91, longitude: 0))
        XCTAssertNil(Coordinate(latitude: 0, longitude: -180.5))
        XCTAssertNil(Coordinate(latitude: .nan, longitude: 0))
        XCTAssertNil(Coordinate(latitude: 0, longitude: .infinity))
    }

    func testOutOfRangeCoordinateFailsToDecode() {
        let data = Data(#"{"latitude": 123, "longitude": 0}"#.utf8)
        XCTAssertThrowsError(try JSONDecoder().decode(Coordinate.self, from: data))
    }

    func testLadderOrder() throws {
        let fix = coord(41.9, -87.6), manual = coord(10, 10)
        let city = try XCTUnwrap(Cities.search("Berlin").first)
        let tz = "America/Chicago"

        XCTAssertEqual(LocationSettings(useSystemLocation: true, lastFix: fix, city: city, manual: manual).resolve(timeZoneID: tz),
                       ResolvedLocation(coordinate: fix, source: .approximateFix))
        // A stored fix is not used once the user turns system location off.
        XCTAssertEqual(LocationSettings(useSystemLocation: false, lastFix: fix, city: city).resolve(timeZoneID: tz)?.source, .city)
        XCTAssertEqual(LocationSettings(useSystemLocation: true, city: city).resolve(timeZoneID: tz)?.source, .city)
        XCTAssertEqual(LocationSettings(manual: manual).resolve(timeZoneID: tz), ResolvedLocation(coordinate: manual, source: .manual))

        let guess = try XCTUnwrap(LocationSettings().resolve(timeZoneID: tz))
        XCTAssertEqual(guess.source, .timeZoneDefault)
        XCTAssertTrue(guess.isApproximate)
        XCTAssertEqual(guess.coordinate, Cities.defaultCity(forTimeZoneID: tz)?.coordinate)
        XCTAssertEqual(Cities.defaultCity(forTimeZoneID: tz)?.name, "Chicago")

        XCTAssertNil(LocationSettings().resolve(timeZoneID: "Etc/GMT+7"))
    }

    func testScheduleUsesTheLadder() {
        let sunset = Rule(id: ruleID(1), trigger: .solar(event: .sunset, offsetMinutes: 0, fallback: nil), scene: Scene(appearance: .dark))
        let schedule = Schedule(rules: [sunset])
        let withGuess = schedule.desiredState(now: local(2026, 6, 21, 22, 0, chicago), timeZone: chicago)
        XCTAssertEqual(withGuess.scene.appearance, .dark)
        let noGuess = schedule.desiredState(now: utc(2026, 6, 21, 22, 0), timeZone: tzNamed("Etc/GMT+7"))
        XCTAssertEqual(noGuess.notices, [.needsLocation(sunset.id)])
    }

    func testBundledCityList() {
        XCTAssertGreaterThanOrEqual(Cities.all.count, 50)
        XCTAssertEqual(Set(Cities.all.map(\.id)).count, Cities.all.count, "City ids are unique")
        for city in Cities.all {
            XCTAssertNotNil(TimeZone(identifier: city.timeZoneID), "\(city.name): unknown time zone \(city.timeZoneID)")
            XCTAssertEqual(city.countryCode.count, 2)
        }
        XCTAssertEqual(Set(Cities.all.map(\.timeZoneID)).count >= 30, true)
    }

    func testCitySearchIgnoresCaseAndAccents() {
        XCTAssertEqual(Cities.search("sao").first?.name, "São Paulo")
        XCTAssertEqual(Cities.search("TROMSO").first?.name, "Tromsø")
        XCTAssertEqual(Cities.search("  bogota ").first?.name, "Bogotá")
        XCTAssertTrue(Cities.search("").isEmpty)
        XCTAssertEqual(Cities.search("s", limit: 3).count, 3)
    }
}
