import Foundation
import SchedulerCore
import XCTest
@testable import HalflitApp

@MainActor final class ConfigStoreTests: XCTestCase {
    let fixedNow = Date(timeIntervalSince1970: 1_797_000_000)

    func makeStore() throws -> ConfigStore {
        ConfigStore(directory: try makeTempDirectory(), now: { [fixedNow] in fixedNow })
    }

    func write(_ text: String, _ name: String, in store: ConfigStore) throws {
        try Data(text.utf8).write(to: store.directory.appending(path: name))
    }

    func files(in store: ConfigStore) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: store.directory.path).sorted()
    }

    func testMissingFilesGiveDefaultsAndCreateNothing() throws {
        let store = try makeStore()
        let config = store.loadConfig()
        let state = store.loadState()
        XCTAssertEqual(config.value, AppConfig())
        XCTAssertNil(config.error)
        XCTAssertEqual(state.value, RuntimeState())
        XCTAssertNil(state.error)
        XCTAssertEqual(try files(in: store), [])
    }

    func testDefaultsAreOffAndHaveLightAndDarkQuickScenes() {
        let config = AppConfig()
        XCTAssertTrue(config.schedule.rules.isEmpty, "Nothing switches until the user adds a rule")
        XCTAssertFalse(config.schedule.location.useSystemLocation, "Location is off until the user turns it on")
        XCTAssertEqual(config.quickScenes.map(\.name), ["Light", "Dark"])
    }

    func testConfigRoundTripsAsReadableJSON() throws {
        let store = try makeStore()
        var config = AppConfig(schedule: Schedule(rules: dayNightRules()))
        config.schedule.location.city = Cities.search("Chicago").first
        config.disabledPrivateFeatures = ["nightShift"]
        try store.saveConfig(config)

        XCTAssertEqual(store.loadConfig().value, config)
        let text = try String(contentsOf: store.directory.appending(path: ConfigStore.configName), encoding: .utf8)
        XCTAssertTrue(text.contains("\"version\" : 1"))
        XCTAssertTrue(text.contains("\n  \""), "Pretty printed")
        XCTAssertTrue(text.contains("\"name\" : \"Evening\""))
    }

    func testRuntimeStateRoundTripsWithReadableDates() throws {
        let store = try makeStore()
        var state = RuntimeState()
        let until = Date(timeIntervalSince1970: 1_797_003_600.25)
        state.pauses = [Hold(reason: .paused, until: until)]
        state.lastApplied = Scene(appearance: .dark)
        state.originals.wallpapers = ["display-1": URL(fileURLWithPath: "/tmp/original.heic")]
        state.lastLocationFix = until
        try store.saveState(state)

        let loaded = store.loadState()
        XCTAssertNil(loaded.error)
        XCTAssertEqual(loaded.value.lastApplied, state.lastApplied)
        XCTAssertEqual(loaded.value.originals, state.originals)
        XCTAssertEqual(try XCTUnwrap(loaded.value.pauses.first?.until).timeIntervalSince1970, until.timeIntervalSince1970, accuracy: 0.001)
        let text = try String(contentsOf: store.directory.appending(path: ConfigStore.stateName), encoding: .utf8)
        XCTAssertTrue(text.contains("2026-12-11T"), "Dates are ISO 8601: \(text)")
    }

    func testAHandEditedConfigMissingKeysUsesDefaults() throws {
        let store = try makeStore()
        try write(#"{ "version": 1, "detectsManualChanges": false }"#, ConfigStore.configName, in: store)
        let loaded = store.loadConfig()
        XCTAssertNil(loaded.error)
        XCTAssertFalse(loaded.value.detectsManualChanges)
        XCTAssertEqual(loaded.value.quickScenes, AppConfig.defaultQuickScenes)
    }

    func testCorruptConfigIsKeptAsideNotOverwritten() throws {
        let store = try makeStore()
        let corrupt = "{ this is not json"
        try write(corrupt, ConfigStore.configName, in: store)

        let loaded = store.loadConfig()
        XCTAssertEqual(loaded.value, AppConfig())
        guard case .unreadable(let file, let kept?, _)? = loaded.error else {
            return XCTFail("Expected unreadable, got \(String(describing: loaded.error))")
        }
        XCTAssertEqual(file, ConfigStore.configName)
        XCTAssertEqual(kept, "config.unreadable-1797000000.json")
        XCTAssertEqual(try String(contentsOf: store.directory.appending(path: kept), encoding: .utf8), corrupt)
        XCTAssertTrue(loaded.error?.description.contains("kept as config.unreadable-1797000000.json") == true)

        // Saving now writes a fresh file and leaves the kept copy alone.
        try store.saveConfig(AppConfig())
        XCTAssertEqual(try files(in: store), ["config.json", "config.unreadable-1797000000.json"])
        XCTAssertEqual(try String(contentsOf: store.directory.appending(path: kept), encoding: .utf8), corrupt)
    }

    func testASecondCorruptFileDoesNotReplaceTheFirstKeptCopy() throws {
        let store = try makeStore()
        try write("first", ConfigStore.configName, in: store)
        _ = store.loadConfig()
        try write("second", ConfigStore.configName, in: store)
        guard case .unreadable(_, let kept?, _)? = store.loadConfig().error else { return XCTFail("Expected unreadable") }
        XCTAssertEqual(kept, "config.unreadable-1797000000-1.json")
        XCTAssertEqual(try String(contentsOf: store.directory.appending(path: "config.unreadable-1797000000.json"), encoding: .utf8), "first")
    }

    func testOutOfRangeValuesAreUnreadable() throws {
        let store = try makeStore()
        try write(#"{ "version": 1, "quickScenes": [ { "name": "Bright", "scene": { "displayBrightness": 200 } } ] }"#,
                  ConfigStore.configName, in: store)
        guard case .unreadable? = store.loadConfig().error else { return XCTFail("Expected unreadable") }
    }

    func testNewerConfigIsKeptAside() throws {
        let store = try makeStore()
        try write(#"{ "version": 2, "somethingNew": true }"#, ConfigStore.configName, in: store)
        let loaded = store.loadConfig()
        XCTAssertEqual(loaded.error, .newerVersion(file: "config.json", found: 2, keptAs: "config.newer-1797000000.json"))
        XCTAssertEqual(try files(in: store), ["config.newer-1797000000.json"])
    }

    func testNewerScheduleInsideTheConfigIsKeptAside() throws {
        let store = try makeStore()
        try write(#"{ "version": 1, "schedule": { "schemaVersion": 9, "rules": [] } }"#, ConfigStore.configName, in: store)
        XCTAssertEqual(store.loadConfig().error,
                       .newerVersion(file: "config.json", found: 9, keptAs: "config.newer-1797000000.json"))
    }

    func testNewerStateIsKeptAside() throws {
        let store = try makeStore()
        try write(#"{ "version": 5 }"#, ConfigStore.stateName, in: store)
        XCTAssertEqual(store.loadState().error, .newerVersion(file: "state.json", found: 5, keptAs: "state.newer-1797000000.json"))
    }

    func testAFileThatCannotBeMovedAsideIsNeverOverwritten() throws {
        let store = try makeStore()
        try write("{ broken", ConfigStore.configName, in: store)
        let manager = FileManager.default
        try manager.setAttributes([.posixPermissions: 0o555], ofItemAtPath: store.directory.path)
        addTeardownBlock { [directory = store.directory] in
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.path)
        }

        guard case .unreadable(_, nil, _)? = store.loadConfig().error else { return XCTFail("Expected unreadable, not moved") }
        XCTAssertThrowsError(try store.saveConfig(AppConfig())) { error in
            XCTAssertEqual(error as? ConfigStoreError, .wouldOverwrite(file: "config.json"))
        }
        XCTAssertEqual(try String(contentsOf: store.directory.appending(path: ConfigStore.configName), encoding: .utf8), "{ broken")
    }
}
