import XCTest
@testable import SchedulerCore

final class SolarTests: XCTestCase {
    struct Fixture {
        let place: String
        let coordinate: Coordinate
        let timeZone: TimeZone
        let date: LocalDate
        let event: SolarEvent
        /// Expected local wall time; `nextDay` is true when it falls after local midnight.
        let expected: LocalTime
        var nextDay = false
    }

    // Reference times: NOAA ESRL Solar Calculator (https://gml.noaa.gov/grad/solcalc/), for the
    // coordinates below, local time, rounded to the minute. Jobs in this repo cannot use the network,
    // so these were entered from that calculator's published values and checked by hand with the
    // NOAA spreadsheet equations, not fetched live. If one fails, re-check it against the calculator
    // page before changing either side. Tolerance: 2 minutes (docs/SPEC.md 5.3).
    static let fixtures: [Fixture] = {
        let chicagoTZ = tzNamed("America/Chicago")
        let reykjavik = (coord(64.15, -21.94), tzNamed("Atlantic/Reykjavik"))
        let sydney = (coord(-33.87, 151.21), tzNamed("Australia/Sydney"))
        let quito = (coord(-0.18, -78.47), tzNamed("America/Guayaquil"))
        let singapore = (coord(1.35, 103.82), tzNamed("Asia/Singapore"))
        let kathmandu = (coord(27.72, 85.32), tzNamed("Asia/Kathmandu"))
        let honolulu = (coord(21.31, -157.86), tzNamed("Pacific/Honolulu"))
        let june = date(2026, 6, 21), december = date(2026, 12, 21)
        return [
            Fixture(place: "Chicago", coordinate: chicagoCoord, timeZone: chicagoTZ, date: june, event: .civilDawn, expected: time(4, 41)),
            Fixture(place: "Chicago", coordinate: chicagoCoord, timeZone: chicagoTZ, date: june, event: .sunrise, expected: time(5, 15)),
            Fixture(place: "Chicago", coordinate: chicagoCoord, timeZone: chicagoTZ, date: june, event: .sunset, expected: time(20, 29)),
            Fixture(place: "Chicago", coordinate: chicagoCoord, timeZone: chicagoTZ, date: june, event: .civilDusk, expected: time(21, 3)),
            Fixture(place: "Chicago", coordinate: chicagoCoord, timeZone: chicagoTZ, date: december, event: .sunrise, expected: time(7, 15)),
            Fixture(place: "Chicago", coordinate: chicagoCoord, timeZone: chicagoTZ, date: december, event: .sunset, expected: time(16, 22)),
            Fixture(place: "Reykjavik", coordinate: reykjavik.0, timeZone: reykjavik.1, date: june, event: .sunrise, expected: time(2, 55)),
            Fixture(place: "Reykjavik", coordinate: reykjavik.0, timeZone: reykjavik.1, date: june, event: .sunset, expected: time(0, 3), nextDay: true),
            Fixture(place: "Reykjavik", coordinate: reykjavik.0, timeZone: reykjavik.1, date: december, event: .sunrise, expected: time(11, 22)),
            Fixture(place: "Reykjavik", coordinate: reykjavik.0, timeZone: reykjavik.1, date: december, event: .sunset, expected: time(15, 30)),
            Fixture(place: "Sydney", coordinate: sydney.0, timeZone: sydney.1, date: december, event: .sunrise, expected: time(5, 41)),
            Fixture(place: "Sydney", coordinate: sydney.0, timeZone: sydney.1, date: december, event: .sunset, expected: time(20, 5)),
            Fixture(place: "Sydney", coordinate: sydney.0, timeZone: sydney.1, date: june, event: .sunrise, expected: time(7, 0)),
            Fixture(place: "Sydney", coordinate: sydney.0, timeZone: sydney.1, date: june, event: .sunset, expected: time(16, 54)),
            Fixture(place: "Quito", coordinate: quito.0, timeZone: quito.1, date: june, event: .sunrise, expected: time(6, 12)),
            Fixture(place: "Quito", coordinate: quito.0, timeZone: quito.1, date: june, event: .sunset, expected: time(18, 19)),
            Fixture(place: "Quito", coordinate: quito.0, timeZone: quito.1, date: december, event: .sunrise, expected: time(6, 8)),
            Fixture(place: "Quito", coordinate: quito.0, timeZone: quito.1, date: december, event: .sunset, expected: time(18, 16)),
            Fixture(place: "Singapore", coordinate: singapore.0, timeZone: singapore.1, date: june, event: .sunrise, expected: time(7, 0)),
            Fixture(place: "Singapore", coordinate: singapore.0, timeZone: singapore.1, date: june, event: .sunset, expected: time(19, 12)),
            Fixture(place: "Singapore", coordinate: singapore.0, timeZone: singapore.1, date: december, event: .sunrise, expected: time(7, 1)),
            Fixture(place: "Singapore", coordinate: singapore.0, timeZone: singapore.1, date: december, event: .sunset, expected: time(19, 4)),
            Fixture(place: "Kathmandu", coordinate: kathmandu.0, timeZone: kathmandu.1, date: june, event: .sunrise, expected: time(5, 8)),
            Fixture(place: "Kathmandu", coordinate: kathmandu.0, timeZone: kathmandu.1, date: june, event: .sunset, expected: time(19, 2)),
            Fixture(place: "Kathmandu", coordinate: kathmandu.0, timeZone: kathmandu.1, date: december, event: .sunrise, expected: time(6, 50)),
            Fixture(place: "Kathmandu", coordinate: kathmandu.0, timeZone: kathmandu.1, date: december, event: .sunset, expected: time(17, 13)),
            Fixture(place: "Honolulu", coordinate: honolulu.0, timeZone: honolulu.1, date: june, event: .sunrise, expected: time(5, 50)),
            Fixture(place: "Honolulu", coordinate: honolulu.0, timeZone: honolulu.1, date: june, event: .sunset, expected: time(19, 16)),
            Fixture(place: "Honolulu", coordinate: honolulu.0, timeZone: honolulu.1, date: december, event: .sunrise, expected: time(7, 4)),
            Fixture(place: "Honolulu", coordinate: honolulu.0, timeZone: honolulu.1, date: december, event: .sunset, expected: time(17, 55)),
        ]
    }()

    func testKnownPlacesWithinTwoMinutesOfNOAA() {
        XCTAssertGreaterThanOrEqual(Set(Self.fixtures.map(\.place)).count, 6)
        for f in Self.fixtures {
            let day = Solar.day(f.date, at: f.coordinate, in: f.timeZone)
            guard let actual = day.time(of: f.event).date else {
                XCTFail("\(f.place) \(f.date) \(f.event): no time, got \(day.time(of: f.event))")
                continue
            }
            let expectedDate = f.nextDay ? f.date.adding(days: 1) : f.date
            let expected = ZoneMath.instant(expectedDate, f.expected, in: f.timeZone)
            let diffMinutes = actual.timeIntervalSince(expected) / 60
            XCTAssertLessThanOrEqual(abs(diffMinutes), 2, "\(f.place) \(f.date) \(f.event) off by \(diffMinutes) min")
        }
    }

    func testReykjavikJuneHasCivilTwilightAllNight() {
        let day = Solar.day(date(2026, 6, 21), at: coord(64.15, -21.94), in: tzNamed("Atlantic/Reykjavik"))
        XCTAssertEqual(day.civilDawn, .sunAlwaysAbove)
        XCTAssertEqual(day.civilDusk, .sunAlwaysAbove)
        XCTAssertNotNil(day.sunrise.date)
    }

    // MARK: Polar day and night

    func testTromsoPolarDayAndNight() throws {
        let tromso = coord(69.65, 18.96), oslo = tzNamed("Europe/Oslo")
        let june = Solar.day(date(2026, 6, 21), at: tromso, in: oslo)
        XCTAssertEqual(june.sunrise, .sunAlwaysAbove)
        XCTAssertEqual(june.sunset, .sunAlwaysAbove)
        XCTAssertEqual(june.civilDawn, .sunAlwaysAbove)
        XCTAssertEqual(june.civilDusk, .sunAlwaysAbove)

        let december = Solar.day(date(2026, 12, 21), at: tromso, in: oslo)
        XCTAssertEqual(december.sunrise, .sunAlwaysBelow)
        XCTAssertEqual(december.sunset, .sunAlwaysBelow)
        // The noon sun is only about 3 degrees below the horizon, so civil twilight still happens.
        let dawn = try XCTUnwrap(december.civilDawn.date)
        let dusk = try XCTUnwrap(december.civilDusk.date)
        XCTAssertLessThan(dawn, december.solarNoon)
        XCTAssertLessThan(december.solarNoon, dusk)
    }

    func testLongyearbyenPolarDayAndNight() {
        let place = coord(78.22, 15.63), tz = tzNamed("Arctic/Longyearbyen")
        let june = Solar.day(date(2026, 6, 21), at: place, in: tz)
        let december = Solar.day(date(2026, 12, 21), at: place, in: tz)
        for event in SolarEvent.allCases {
            XCTAssertEqual(june.time(of: event), .sunAlwaysAbove, "June \(event)")
            XCTAssertEqual(december.time(of: event), .sunAlwaysBelow, "December \(event)")
        }
        XCTAssertGreaterThan(Solar.elevation(at: june.solarNoon, coordinate: place), 0)
        XCTAssertLessThan(Solar.elevation(at: december.solarNoon, coordinate: place), -6)
    }

    func testPolesAndEveryDayOfTheYearNeverProduceNaN() {
        let places = [coord(90, 0), coord(-90, 0), coord(89.99, 179.99), coord(-78.22, -15.63), coord(0, -180)]
        let utc = tzNamed("UTC")
        for place in places {
            for offset in 0..<366 {
                let day = Solar.day(date(2026, 1, 1).adding(days: offset), at: place, in: utc)
                XCTAssertTrue(day.solarNoon.timeIntervalSince1970.isFinite)
                for event in SolarEvent.allCases {
                    if let d = day.time(of: event).date { XCTAssertTrue(d.timeIntervalSince1970.isFinite) }
                }
                XCTAssertTrue(Solar.elevation(at: day.solarNoon, coordinate: place).isFinite)
            }
        }
    }

    // MARK: Properties

    func testEventsAreOrderedAndNearTheirLocalDay() {
        for city in Cities.all {
            let tz = tzNamed(city.timeZoneID)
            for offset in stride(from: 0, to: 365, by: 7) {
                let d = date(2026, 1, 1).adding(days: offset)
                let day = Solar.day(d, at: city.coordinate, in: tz)
                let localNoon = ZoneMath.instant(d, time(12, 0), in: tz)
                XCTAssertLessThan(abs(day.solarNoon.timeIntervalSince(localNoon)), 4 * 3600, "\(city.name) \(d)")
                let times = [day.civilDawn, day.sunrise].compactMap(\.date) + [day.solarNoon] + [day.sunset, day.civilDusk].compactMap(\.date)
                XCTAssertEqual(times, times.sorted(), "\(city.name) \(d)")
                if let rise = day.sunrise.date, let dawn = day.civilDawn.date { XCTAssertLessThan(dawn, rise) }
            }
        }
    }

    func testSolarNoonAdvancesAboutTwentyFourHoursPerDay() {
        var previous = Solar.day(date(2026, 1, 1), at: chicagoCoord, in: chicago).solarNoon
        for offset in 1..<366 {
            let noon = Solar.day(date(2026, 1, 1).adding(days: offset), at: chicagoCoord, in: chicago).solarNoon
            XCTAssertEqual(noon.timeIntervalSince(previous), 86_400, accuracy: 60)
            previous = noon
        }
    }

    func testElevationMatchesEventDefinitions() throws {
        let day = Solar.day(date(2026, 6, 21), at: chicagoCoord, in: chicago)
        let sunrise = try XCTUnwrap(day.sunrise.date)
        let dusk = try XCTUnwrap(day.civilDusk.date)
        XCTAssertEqual(Solar.elevation(at: sunrise, coordinate: chicagoCoord), -0.833, accuracy: 0.05)
        XCTAssertEqual(Solar.elevation(at: dusk, coordinate: chicagoCoord), -6, accuracy: 0.05)
        // Noon elevation at the June solstice is 90 - latitude + 23.44.
        XCTAssertEqual(Solar.elevation(at: day.solarNoon, coordinate: chicagoCoord), 90 - 41.88 + 23.44, accuracy: 0.1)
    }
}
