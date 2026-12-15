import Foundation
import XCTest
@testable import HalflitHooks
@testable import SchedulerCore

final class OfflineReplyTests: XCTestCase {
    let chicago = TimeZone(identifier: "America/Chicago")!

    func time(_ hour: Int, _ minute: Int) -> Date {
        ZoneMath.instant(LocalDate(year: 2026, month: 12, day: 15), LocalTime(hour: hour, minute: minute), in: chicago)
    }

    var rules: [Rule] {
        [
            Rule(name: "Morning", trigger: .fixed(time: LocalTime(hour: 7, minute: 0)), scene: Scene(appearance: .light)),
            Rule(name: "Evening", trigger: .fixed(time: LocalTime(hour: 19, minute: 0)), scene: Scene(appearance: .dark))
        ]
    }

    func makeTempDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "halflit-cli-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testStatusFromSavedSettings() {
        let files = SavedFiles(config: SavedConfig(schedule: Schedule(rules: rules), sceneNames: ["Light", "Dark"]))
        let reply = OfflineReply.reply(for: .status, files: files, now: time(16, 55), timeZone: chicago, macOS: "Version 27.3")
        XCTAssertTrue(reply.ok)
        let status = try? XCTUnwrap(reply.status)
        XCTAssertEqual(status?.appRunning, false)
        XCTAssertEqual(status?.scene, "Light")
        XCTAssertEqual(status?.appearance, "light")
        XCTAssertEqual(status?.next, "Dark in 2 hours 5 minutes (7:00 PM)")
        XCTAssertEqual(status?.nextAt, time(19, 0))
        XCTAssertNil(status?.hold)
        XCTAssertEqual(reply.text(for: .status), """
            Scene: Light
            Next: Dark in 2 hours 5 minutes (7:00 PM)
            Scenes: Light, Dark
            Halflit is not running; this is from your saved settings.
            """)
    }

    func testSavedPauseShowsAndEnds() {
        let pause = Hold(reason: .paused, until: time(18, 0))
        let files = SavedFiles(config: SavedConfig(schedule: Schedule(rules: rules)), state: SavedState(pauses: [pause]))
        XCTAssertEqual(OfflineReply.status(files: files, now: time(17, 0), timeZone: chicago).hold, "Paused")
        XCTAssertNil(OfflineReply.status(files: files, now: time(18, 30), timeZone: chicago).hold, "an ended pause is ignored")
    }

    func testChangesNeedTheApp() {
        for command in [HookCommand.resume, .apply(scene: "Dark"), .pause(.untilNextSwitch)] {
            XCTAssertFalse(command.isReadOnly)
            let reply = OfflineReply.reply(for: command, files: SavedFiles(), now: time(12, 0), timeZone: chicago, macOS: "")
            XCTAssertEqual(reply, .refused(.appNotRunning))
        }
    }

    func testDoctorWithoutTheApp() {
        let files = SavedFiles(config: SavedConfig(disabledPrivateFeatures: ["trueTone"]), problems: ["state.json could not be read."])
        let reply = OfflineReply.reply(for: .doctor, files: files, now: time(12, 0), timeZone: chicago,
                                       macOS: "Version 27.3 (Build 25D60)")
        let doctor = try? XCTUnwrap(reply.doctor)
        XCTAssertEqual(doctor?.macOS, "Version 27.3 (Build 25D60)")
        XCTAssertEqual(doctor?.features.map(\.key), ["nightShift", "trueTone", "displayBrightness", "keyboardBacklight"])
        XCTAssertEqual(doctor?.features[1].state, "turned off in Settings")
        XCTAssertEqual(doctor?.features[0].state, "not checked (Halflit is not running)")
        let text = reply.text(for: .doctor)
        XCTAssertTrue(text.hasPrefix("macOS: Version 27.3 (Build 25D60)\nHalflit running: no\nNight Shift: not checked"))
        XCTAssertTrue(text.contains("state.json could not be read."))
    }

    func testReplyJSONRoundTrip() throws {
        let files = SavedFiles(config: SavedConfig(schedule: Schedule(rules: rules)))
        let reply = OfflineReply.reply(for: .next, files: files, now: time(16, 55), timeZone: chicago, macOS: "")
        XCTAssertEqual(HookReply.decode(json: reply.json()), reply)
        XCTAssertTrue(reply.json().contains("\"nextAt\" : \"2026-12-16T01:00:00Z\""))
    }

    // MARK: Saved files

    func testMissingFilesMeanDefaults() throws {
        let files = SavedFiles.load(directory: try makeTempDirectory())
        XCTAssertEqual(files, SavedFiles())
        XCTAssertEqual(files.config.sceneNames, ["Light", "Dark"])
    }

    func testReadsSavedFilesWithoutChangingThem() throws {
        let dir = try makeTempDirectory()
        let config = """
            { "version": 1, "quickScenes": [ { "name": "Movie", "scene": { "appearance": "dark" } } ],
              "disabledPrivateFeatures": ["nightShift"], "somethingNew": true,
              "schedule": { "schemaVersion": 1, "rules": [] } }
            """
        let state = #"{ "version": 1, "pauses": [ { "reason": { "paused": {} }, "until": "2026-12-15T23:00:00.000Z" } ] }"#
        try Data(config.utf8).write(to: dir.appending(path: "config.json"))
        try Data(state.utf8).write(to: dir.appending(path: "state.json"))
        let before = try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted()

        let files = SavedFiles.load(directory: dir)
        XCTAssertEqual(files.problems, [])
        XCTAssertEqual(files.config.sceneNames, ["Movie"])
        XCTAssertEqual(files.config.disabledPrivateFeatures, ["nightShift"])
        XCTAssertEqual(files.state.pauses.first?.until, ISO8601DateFormatter().date(from: "2026-12-15T23:00:00Z"))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted(), before, "nothing moved or written")
        XCTAssertEqual(try String(contentsOf: dir.appending(path: "config.json"), encoding: .utf8), config)
    }

    func testUnreadableAndNewerFilesAreReportedNotMoved() throws {
        let dir = try makeTempDirectory()
        try Data("{ not json".utf8).write(to: dir.appending(path: "config.json"))
        try Data(#"{ "version": 99 }"#.utf8).write(to: dir.appending(path: "state.json"))
        let files = SavedFiles.load(directory: dir)
        XCTAssertEqual(files.problems, ["config.json could not be read.", "state.json is version 99, which this halflit does not read."])
        XCTAssertEqual(files.config, SavedConfig())
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted(), ["config.json", "state.json"])
    }
}
