import Foundation
import HalflitHooks
import PlatformKit
import SchedulerCore
import XCTest
@testable import HalflitApp

/// 8 PM in Chicago on Dec 15 2026: after the evening switch, 11 hours before the morning one.
private let evening = chicagoTime(2026, 12, 15, 20, 0)

/// Stands in for distributed notifications: records posts and delivers requests by hand.
@MainActor final class FakeHookCenter: HookNotifying {
    var handlers: [String: @MainActor @Sendable ([String: String]?) -> Void] = [:]
    var posted: [(name: String, info: [String: String])] = []

    func observe(_ name: String, _ handler: @escaping @MainActor @Sendable ([String: String]?) -> Void) { handlers[name] = handler }
    func post(_ name: String, userInfo: [String: String]) { posted.append((name, userInfo)) }
    func deliver(_ name: String, _ info: [String: String]?) { handlers[name]?(info) }
}

@MainActor final class HooksTests: XCTestCase {
    struct Parts {
        let model: AppModel
        let applier: FakeApplier
        let hooks: HookExecutor
        let directory: URL
    }

    func makeHooks(rules: [Rule] = []) throws -> Parts {
        let directory = try makeTempDirectory()
        let store = ConfigStore(directory: directory, now: { evening })
        try store.saveConfig(AppConfig(schedule: Schedule(rules: rules)))
        let applier = FakeApplier()
        let model = AppModel(store: store, makeApplier: { _, _ in applier }, makeSignals: { _ in FakeSignals() },
                             wake: FakeWake(), fixer: FakeFixer(), loginService: FakeLoginService(),
                             activation: FakeActivation(), now: { evening }, timeZone: { chicago },
                             prober: FakeProber())
        model.start(workspace: NotificationCenter(), local: NotificationCenter())
        return Parts(model: model, applier: applier, hooks: HookExecutor(model: model, macOS: "Version 27.3 (Build 25D60)"),
                     directory: directory)
    }

    func files(in directory: URL) throws -> [String: Data] {
        var result: [String: Data] = [:]
        for name in try FileManager.default.contentsOfDirectory(atPath: directory.path) {
            result[name] = try Data(contentsOf: directory.appending(path: name))
        }
        return result
    }

    // MARK: Executor

    func testApplyOnlyConfiguredScenes() throws {
        let p = try makeHooks()
        let reply = p.hooks.run(.apply(scene: "dark"))
        XCTAssertTrue(reply.ok, reply.message)
        XCTAssertEqual(reply.message, "Applied Dark. It stays until the next switch.")
        XCTAssertEqual(p.applier.applied, [Scene(appearance: .dark)])

        let unknown = p.hooks.run(.apply(scene: "Evening Focus"))
        XCTAssertEqual(unknown, .refused(.unknownScene("Evening Focus")))
        XCTAssertEqual(p.applier.applied.count, 1, "an unknown scene applies nothing")
    }

    func testPauseResumeAndStatus() throws {
        let p = try makeHooks(rules: dayNightRules())
        XCTAssertEqual(p.hooks.status(), HookStatus(appRunning: true, scene: "Dark", appearance: "dark", paused: false, hold: nil,
                                                    next: "Light in 11 hours (7:00 AM)", nextAt: chicagoTime(2026, 12, 16, 7, 0),
                                                    scenes: ["Light", "Dark"]))
        XCTAssertEqual(p.hooks.run(.pause(.minutes(30))).message, "Paused for 30 minutes.")
        XCTAssertEqual(p.hooks.status().hold, "Paused")
        XCTAssertTrue(p.hooks.status().paused)

        // The pause is saved where the CLI reads it when the app is not running.
        let saved = SavedFiles.load(directory: p.directory)
        XCTAssertEqual(saved.problems, [])
        XCTAssertEqual(OfflineReply.status(files: saved, now: evening, timeZone: chicago).hold, "Paused")
        XCTAssertEqual(OfflineReply.status(files: saved, now: evening.addingTimeInterval(31 * 60), timeZone: chicago).hold, nil)

        XCTAssertEqual(p.hooks.run(.resume).message, "Resumed. Halflit switches on schedule again.")
        XCTAssertNil(p.hooks.status().hold)
        XCTAssertEqual(p.hooks.run(.pause(.untilNextSwitch)).message, "Paused until the next switch.")
        XCTAssertEqual(HookExecutor.pausedMessage(.minutes(120)), "Paused for 2 hours.")
        XCTAssertEqual(HookExecutor.pausedMessage(.untilTomorrow), "Paused until midnight.")
    }

    func testPauseUntilNextSwitchWithNoSwitchComing() throws {
        let p = try makeHooks()
        XCTAssertEqual(p.hooks.run(.pause(.untilNextSwitch)), HookReply(ok: false, message: "Nothing to pause: no switch is coming."))
        XCTAssertFalse(p.hooks.status().paused)
    }

    func testDoctorReportsProbesAndNothingPersonal() throws {
        let p = try makeHooks()
        p.model.setPrivateFeature("trueTone", on: false)
        let doctor = try XCTUnwrap(p.hooks.run(.doctor).doctor)
        XCTAssertEqual(doctor.macOS, "Version 27.3 (Build 25D60)")
        XCTAssertTrue(doctor.appRunning)
        XCTAssertEqual(doctor.features.map(\.state), ["available, not yet tested on this macOS build",
                                                      "unavailable: Turned off in Settings",
                                                      "available, not yet tested on this macOS build",
                                                      "available, not yet tested on this macOS build"])
        XCTAssertEqual(doctor.notes, [])
        XCTAssertFalse(p.hooks.run(.doctor).json().contains(p.directory.path))
        XCTAssertEqual(HookExecutor.describe(.notChecked), "not checked yet")
        XCTAssertEqual(HookExecutor.describe(.degraded("did not stick")), "degraded: did not stick")
    }

    // MARK: CLI channel

    func testCLIRequestIsAnsweredByID() throws {
        let p = try makeHooks()
        let center = FakeHookCenter()
        let server = IPCServer(center: center, now: { evening }, execute: { p.hooks.run($0) })
        server.start()
        let request = IPCRequest(id: UUID(), command: .apply(scene: "Light"))
        center.deliver(IPCChannel.request, request.userInfo)
        XCTAssertEqual(center.posted.count, 1)
        XCTAssertEqual(center.posted[0].name, IPCChannel.reply)
        let reply = try XCTUnwrap(IPCReply.decode(center.posted[0].info, expecting: request.id))
        XCTAssertTrue(reply.ok)
        XCTAssertEqual(p.applier.applied, [Scene(appearance: .light)])
    }

    func testHostileCLIRequestsChangeNothing() throws {
        let p = try makeHooks()
        let before = try files(in: p.directory)
        let center = FakeHookCenter()
        let server = IPCServer(center: center, now: { evening }, execute: { p.hooks.run($0) })
        server.start()

        center.deliver(IPCChannel.request, nil)
        center.deliver(IPCChannel.request, ["verb": "resume"])
        XCTAssertTrue(center.posted.isEmpty, "a request without an id cannot be answered")

        let id = UUID()
        for info in [["verb": "apply", "arg": "../../config.json"], ["verb": "killswitch", "arg": "nightShift"],
                     ["verb": "apply", "arg": "Dark", "file": "/tmp/x"], ["verb": "pause", "arg": "9999h"],
                     ["verb": "apply", "arg": String(repeating: "A", count: 50_000)]] {
            center.deliver(IPCChannel.request, info.merging(["id": id.uuidString]) { a, _ in a })
            let reply = try XCTUnwrap(IPCReply.decode(center.posted.last?.info, expecting: id))
            XCTAssertFalse(reply.ok)
        }
        XCTAssertEqual(p.applier.applied, [])
        XCTAssertFalse(p.hooks.status().paused)
        XCTAssertEqual(try files(in: p.directory).keys.sorted(), before.keys.sorted(), "no file created")
        XCTAssertEqual(try files(in: p.directory)[ConfigStore.configName], before[ConfigStore.configName], "config unchanged")
    }

    func testCLIRequestsAreRateLimited() throws {
        let p = try makeHooks()
        let center = FakeHookCenter()
        let clock = TestClock(evening)
        let server = IPCServer(center: center, now: { clock.now }, execute: { p.hooks.run($0) })
        for _ in 0..<IPCServer.limit { server.handle(IPCRequest(id: UUID(), command: .status).userInfo) }
        let id = UUID()
        server.handle(IPCRequest(id: id, command: .status).userInfo)
        XCTAssertEqual(IPCReply.decode(center.posted.last?.info, expecting: id), .refused(.rateLimited))
        clock.now = evening.addingTimeInterval(IPCServer.window)
        server.handle(IPCRequest(id: id, command: .status).userInfo)
        XCTAssertEqual(IPCReply.decode(center.posted.last?.info, expecting: id)?.ok, true)
    }

    // MARK: URL scheme

    func testURLsApplyPauseAndResume() throws {
        let p = try makeHooks(rules: dayNightRules())
        let links = URLHandler(now: { evening }, execute: { p.hooks.run($0) })
        XCTAssertTrue(links.handle(try XCTUnwrap(URL(string: "halflit://pause?for=2h"))).ok)
        XCTAssertTrue(p.hooks.status().paused)
        XCTAssertTrue(links.handle(try XCTUnwrap(URL(string: "halflit://resume"))).ok)
        XCTAssertFalse(p.hooks.status().paused)
        XCTAssertTrue(links.handle(try XCTUnwrap(URL(string: "halflit://apply?scene=Light"))).ok)
        XCTAssertEqual(p.applier.applied.last, Scene(appearance: .light))
        XCTAssertEqual(links.handle(try XCTUnwrap(URL(string: "halflit://status"))).status?.scene, "Dark")
    }

    func testHostileURLsChangeNothing() throws {
        let p = try makeHooks()
        let before = try files(in: p.directory)
        var clock = evening
        let links = URLHandler(now: { clock }, execute: { p.hooks.run($0) })
        let hostile = ["halflit://apply?scene=..%2F..%2Fconfig.json", "halflit://killswitch?nightShift=off",
                       "halflit://apply?scene=Dark&shortcut=Erase%20Disk", "halflit://run?shortcut=Erase",
                       "halflit://apply?scene=Nope", "halflit://pause?for=-5", "halflit://status/../../x",
                       "halflit://apply?scene=Dark&x-success=https%3A%2F%2Fexample.com", "x-halflit://apply?scene=Dark",
                       "halflit://apply?scene=" + String(repeating: "B", count: 3_000)]
        for string in hostile {
            clock += 60 // stay under the rate limit
            let reply = links.handle(try XCTUnwrap(URL(string: string), string))
            XCTAssertFalse(reply.ok, string)
        }
        XCTAssertEqual(p.applier.applied, [])
        XCTAssertFalse(p.hooks.status().paused)
        XCTAssertEqual(try files(in: p.directory).keys.sorted(), before.keys.sorted())
        XCTAssertEqual(try files(in: p.directory)[ConfigStore.configName], before[ConfigStore.configName])
    }

    func testURLsAreRateLimited() throws {
        let p = try makeHooks()
        let links = URLHandler(now: { evening }, execute: { p.hooks.run($0) })
        let url = try XCTUnwrap(URL(string: "halflit://resume"))
        for _ in 0..<URLHandler.limit { XCTAssertTrue(links.handle(url).ok) }
        XCTAssertEqual(links.handle(url), .refused(.rateLimited))
    }

    // MARK: App Intents

    func testIntentsUseTheExecutor() throws {
        defer { IntentHooks.executor = nil }
        IntentHooks.executor = nil
        XCTAssertThrowsError(try IntentHooks.run(verb: .status))
        let p = try makeHooks()
        IntentHooks.executor = p.hooks
        XCTAssertEqual(try IntentHooks.run(verb: .status).status?.scene, "Nothing scheduled")
        XCTAssertThrowsError(try IntentHooks.run(verb: .apply, argument: "../secret"))
        XCTAssertThrowsError(try IntentHooks.run(verb: .apply, argument: "Nope"))
        XCTAssertThrowsError(try IntentHooks.run(verb: .pause, argument: "5000m"))
        XCTAssertEqual(try IntentHooks.run(verb: .apply, argument: "Dark").message, "Applied Dark. It stays until the next switch.")
    }

    // MARK: The CLI reads what the app writes

    func testSharedConstantsMatchTheApp() {
        XCTAssertEqual(SavedFiles.configName, ConfigStore.configName)
        XCTAssertEqual(SavedFiles.stateName, ConfigStore.stateName)
        XCTAssertEqual(SavedFiles.configVersion, AppConfig.currentVersion)
        XCTAssertEqual(SavedFiles.stateVersion, RuntimeState.currentVersion)
        XCTAssertEqual(SavedConfig.defaultSceneNames, AppConfig.defaultQuickScenes.map(\.name))
        XCTAssertEqual(DoctorReport.privateFeatures.map(\.key), PrivateFeatureStatus.all.map(\.key))
        XCTAssertEqual(DoctorReport.privateFeatures.map(\.name), PrivateFeatureStatus.all.map(\.name))
    }

    func testCLIReadsTheAppsConfig() throws {
        let directory = try makeTempDirectory()
        let store = ConfigStore(directory: directory, now: { evening })
        let config = AppConfig(schedule: Schedule(rules: dayNightRules()),
                               quickScenes: [QuickScene(name: "Movie", scene: Scene(appearance: .dark, focusShortcut: "Movie Focus"))],
                               disabledPrivateFeatures: ["keyboardBacklight"])
        try store.saveConfig(config)
        let saved = SavedFiles.load(directory: directory)
        XCTAssertEqual(saved.problems, [])
        XCTAssertEqual(saved.config, SavedConfig(schedule: config.schedule, sceneNames: ["Movie"],
                                                 disabledPrivateFeatures: ["keyboardBacklight"]))
    }
}
