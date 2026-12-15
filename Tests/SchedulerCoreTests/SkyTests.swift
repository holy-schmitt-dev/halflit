import XCTest
@testable import SchedulerCore

final class SkyTests: XCTestCase {
    func testPhasesByElevation() {
        XCTAssertEqual(Sky.phase(elevation: -40, rising: true), .night)
        XCTAssertEqual(Sky.phase(elevation: -40, rising: false), .night)
        XCTAssertEqual(Sky.phase(elevation: -7, rising: true), .dawn)
        XCTAssertEqual(Sky.phase(elevation: -7, rising: false), .dusk)
        XCTAssertEqual(Sky.phase(elevation: 0, rising: true), .golden)
        XCTAssertEqual(Sky.phase(elevation: 2, rising: false), .golden)
        XCTAssertEqual(Sky.phase(elevation: 30, rising: true), .day)
        XCTAssertEqual(Sky.phase(elevation: 90, rising: false), .day)
    }

    func testColorsHitThePaletteKeys() {
        XCTAssertEqual(Sky.color(elevation: -60, rising: true), Sky.color(of: .night))
        XCTAssertEqual(Sky.color(elevation: -7, rising: true), Sky.color(of: .dawn))
        XCTAssertEqual(Sky.color(elevation: -7, rising: false), Sky.color(of: .dusk))
        XCTAssertEqual(Sky.color(elevation: 1, rising: false), Sky.color(of: .golden))
        XCTAssertEqual(Sky.color(elevation: 45, rising: true), Sky.color(of: .day))
        XCTAssertNotEqual(Sky.color(of: .dawn), Sky.color(of: .dusk))
    }

    func testNonFiniteElevationIsNight() {
        XCTAssertEqual(Sky.color(elevation: .nan, rising: true), Sky.color(of: .night))
        XCTAssertEqual(Sky.color(elevation: -.infinity, rising: true), Sky.color(of: .night))
    }

    func testColorsChangeSmoothlyAndStayInRange() {
        for rising in [true, false] {
            var previous = Sky.color(elevation: -90, rising: rising)
            for step in -900...900 {
                let color = Sky.color(elevation: Double(step) / 10, rising: rising)
                for c in [color.red, color.green, color.blue] { XCTAssertTrue((0...1).contains(c)) }
                let jump = abs(color.red - previous.red) + abs(color.green - previous.green) + abs(color.blue - previous.blue)
                XCTAssertLessThan(jump, 0.05, "elevation \(Double(step) / 10)")
                previous = color
            }
        }
    }

    func testInkPassesAAOnEverySkyColor() {
        for rising in [true, false] {
            for step in -900...900 {
                let sky = Sky.color(elevation: Double(step) / 10, rising: rising)
                XCTAssertGreaterThanOrEqual(Sky.ink(on: sky).contrastRatio(with: sky), 4.5)
            }
        }
    }

    func testContrastMathMatchesWCAG() {
        XCTAssertEqual(SRGBColor.black.contrastRatio(with: .white), 21, accuracy: 0.001)
        XCTAssertEqual(SRGBColor.white.contrastRatio(with: .white), 1, accuracy: 0.001)
        // #777777 on white is 4.48:1 in the WCAG reference tools.
        let gray = SRGBColor(red: 119 / 255, green: 119 / 255, blue: 119 / 255)
        XCTAssertEqual(gray.contrastRatio(with: .white), 4.48, accuracy: 0.01)
    }

    func testChicagoSummerDayRunsNightToDayToNight() {
        let samples = Sky.samples(on: date(2026, 6, 21), at: chicagoCoord, in: chicago)
        XCTAssertEqual(samples.count, 97, "24 hours every 15 minutes, both ends")
        XCTAssertEqual(samples.first?.fraction, 0)
        XCTAssertEqual(samples.last?.fraction, 1)
        XCTAssertEqual(zip(samples, samples.dropFirst()).filter { $0.fraction >= $1.fraction }.count, 0)
        XCTAssertEqual(samples.first?.phase, .night)
        XCTAssertEqual(samples[48].phase, .day, "local noon")
        XCTAssertEqual(samples.last?.phase, .night)
        let phases = Set(samples.map(\.phase))
        XCTAssertEqual(phases, Set(SkyPhase.allCases))
        // Dawn comes before noon and dusk after.
        XCTAssertTrue(samples.filter { $0.phase == .dawn }.allSatisfy { $0.fraction < 0.5 })
        XCTAssertTrue(samples.filter { $0.phase == .dusk }.allSatisfy { $0.fraction > 0.5 })
    }

    func testClockChangeDaysUseTheirRealLength() {
        // Chicago springs forward on Mar 14 2027: 23 hours.
        let short = Sky.samples(on: date(2027, 3, 14), at: chicagoCoord, in: chicago, stepMinutes: 60)
        XCTAssertEqual(short.count, 24)
        XCTAssertEqual(short.last!.instant.timeIntervalSince(short.first!.instant), 23 * 3_600)
        // And falls back on Nov 7 2027: 25 hours.
        let long = Sky.samples(on: date(2027, 11, 7), at: chicagoCoord, in: chicago, stepMinutes: 60)
        XCTAssertEqual(long.count, 26)
    }

    func testPolarDayAndNight() {
        // Tromso's midnight sun stays above 3 degrees on the June solstice.
        let summer = Sky.samples(on: date(2026, 6, 21), at: coord(69.65, 18.96), in: tzNamed("Europe/Oslo"))
        XCTAssertFalse(summer.contains { $0.phase == .night || $0.phase == .dawn || $0.phase == .dusk })
        // Longyearbyen's noon sun stays below -11 degrees on the December solstice.
        let winter = Sky.samples(on: date(2026, 12, 21), at: coord(78.22, 15.65), in: tzNamed("Arctic/Longyearbyen"))
        XCTAssertTrue(winter.allSatisfy { $0.phase == .night || $0.phase == .dawn || $0.phase == .dusk })
        XCTAssertTrue(winter.allSatisfy { $0.elevation < -3 })
    }
}
