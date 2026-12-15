import XCTest
@testable import SchedulerCore

final class ModelTests: XCTestCase {
    func sampleSchedule() -> Schedule {
        let full = Scene(
            appearance: .dark, trueTone: false, nightShift: .on(warmth: 0.75),
            wallpaper: WallpaperPair(lightImagePath: "/tmp/light.heic", darkImagePath: "/tmp/dark.heic"),
            devThemes: DevThemes(terminal: "Basic", iTerm2: "Dark", vsCode: "Default Dark Modern", cursor: nil, xcode: "Midnight"),
            displayBrightness: 40, keyboardBacklight: 0, focusShortcut: "Evening Focus", rampSeconds: 900
        )
        return Schedule(
            rules: [
                Rule(id: ruleID(1), name: "Morning", trigger: .fixed(time: time(7, 0)), days: .weekdays, scene: Scene(appearance: .light, nightShift: .off)),
                Rule(id: ruleID(2), name: "Evening", trigger: .solar(event: .civilDusk, offsetMinutes: -15, fallback: time(19, 0)), scene: full),
            ],
            location: LocationSettings(city: Cities.defaultCity(forTimeZoneID: "America/Chicago"))
        )
    }

    func testScheduleRoundTripsThroughJSON() throws {
        let schedule = sampleSchedule()
        let data = try JSONEncoder().encode(schedule)
        let decoded = try JSONDecoder().decode(Schedule.self, from: data)
        XCTAssertEqual(decoded, schedule)
        XCTAssertEqual(decoded.schemaVersion, Schedule.currentSchemaVersion)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(json["schemaVersion"] as? Int, 1)
    }

    func testUnsetPropertiesAreOmittedAndDecodeAsUnset() throws {
        let data = try JSONEncoder().encode(Scene(appearance: .dark))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(json.keys), ["appearance"])
        XCTAssertEqual(try JSONDecoder().decode(Scene.self, from: Data("{}".utf8)), Scene())
    }

    func testNewerSchemaVersionIsRejected() {
        let data = Data(#"{"schemaVersion": 99, "rules": []}"#.utf8)
        XCTAssertThrowsError(try JSONDecoder().decode(Schedule.self, from: data)) { error in
            XCTAssertEqual(error as? ValidationError, .unsupportedSchemaVersion(99))
        }
    }

    func testMissingLocationDecodesToDefaults() throws {
        let decoded = try JSONDecoder().decode(Schedule.self, from: Data(#"{"schemaVersion": 1, "rules": []}"#.utf8))
        XCTAssertEqual(decoded.location, LocationSettings())
    }

    func testInvalidValuesAreRejectedOnDecode() throws {
        func decodeError(_ scene: Scene, trigger: Trigger = .fixed(time: time(7, 0))) throws -> ValidationError? {
            let schedule = Schedule(rules: [Rule(id: ruleID(1), trigger: trigger, scene: scene)])
            let data = try JSONEncoder().encode(schedule)
            do {
                _ = try JSONDecoder().decode(Schedule.self, from: data)
                return nil
            } catch {
                return error as? ValidationError
            }
        }
        XCTAssertEqual(try decodeError(Scene(nightShift: .on(warmth: 1.5))), .warmthOutOfRange(1.5))
        XCTAssertEqual(try decodeError(Scene(nightShift: .on(warmth: -0.1))), .warmthOutOfRange(-0.1))
        XCTAssertEqual(try decodeError(Scene(displayBrightness: 101)), .percentOutOfRange(.displayBrightness, 101))
        XCTAssertEqual(try decodeError(Scene(keyboardBacklight: -1)), .percentOutOfRange(.keyboardBacklight, -1))
        XCTAssertEqual(try decodeError(Scene(rampSeconds: -5)), .rampOutOfRange(-5))
        XCTAssertEqual(try decodeError(Scene(appearance: .dark), trigger: .fixed(time: time(24, 0))), .invalidTime(time(24, 0)))
        XCTAssertEqual(try decodeError(Scene(appearance: .dark), trigger: .solar(event: .sunset, offsetMinutes: 721, fallback: nil)), .offsetOutOfRange(721))
        XCTAssertEqual(try decodeError(Scene(appearance: .dark), trigger: .solar(event: .sunset, offsetMinutes: 0, fallback: time(7, 60))), .invalidTime(time(7, 60)))
        XCTAssertNil(try decodeError(Scene(nightShift: .on(warmth: 0)), trigger: .solar(event: .sunrise, offsetMinutes: -720, fallback: time(23, 59))))
    }

    func testDuplicateRuleIDsAreRejected() {
        let rule = Rule(id: ruleID(1), trigger: .fixed(time: time(7, 0)), scene: Scene(appearance: .light))
        XCTAssertThrowsError(try Schedule(rules: [rule, rule]).validate()) { error in
            XCTAssertEqual(error as? ValidationError, .duplicateRuleID(rule.id))
        }
    }

    func testSceneMergeAndRemove() {
        let base = Scene(appearance: .light, trueTone: true, displayBrightness: 80)
        let newer = Scene(appearance: .dark, nightShift: .on(warmth: 0.5))
        XCTAssertEqual(base.merging(newer), Scene(appearance: .dark, trueTone: true, nightShift: .on(warmth: 0.5), displayBrightness: 80))
        XCTAssertEqual(base.removing([.appearance, .displayBrightness]), Scene(trueTone: true))
        XCTAssertEqual(base.setProperties, [.appearance, .trueTone, .displayBrightness])
        XCTAssertEqual(sampleSchedule().rules[1].scene.setProperties, Set(SceneProperty.allCases))
    }

    func testWeekdaySets() {
        XCTAssertEqual(date(1970, 1, 1).weekday, 5, "Thursday")
        XCTAssertTrue(Weekdays.weekdays.contains(date(2026, 6, 19)))   // Friday
        XCTAssertFalse(Weekdays.weekdays.contains(date(2026, 6, 20)))  // Saturday
        XCTAssertTrue(Weekdays.weekends.contains(date(2026, 6, 21)))   // Sunday
        XCTAssertEqual(Weekdays.everyDay.rawValue, 0b111_1111)
    }

    func testLocalDateRoundTripsAcrossCenturies() {
        for n in stride(from: -800_000, through: 800_000, by: 997) {
            XCTAssertEqual(LocalDate(dayNumber: n).dayNumber, n)
        }
        XCTAssertEqual(date(2024, 2, 29).adding(days: 1), date(2024, 3, 1))
        XCTAssertEqual(date(2100, 2, 28).adding(days: 1), date(2100, 3, 1))
        XCTAssertEqual(date(2000, 2, 28).adding(days: 1), date(2000, 2, 29))
        XCTAssertEqual(LocalDate(utc(2026, 6, 21, 3, 0), in: chicago), date(2026, 6, 20))
        XCTAssertEqual(LocalDate(utc(2026, 6, 21, 18, 15), in: tzNamed("Asia/Kathmandu")), date(2026, 6, 22))
    }
}
