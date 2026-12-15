import Foundation
import XCTest
@testable import HalflitHooks
@testable import SchedulerCore

final class HookParsingTests: XCTestCase {
    // MARK: CLI

    func testCLICommands() throws {
        XCTAssertEqual(try CLIInvocation.parse(["status"]), CLIInvocation(action: .run(.status), json: false))
        XCTAssertEqual(try CLIInvocation.parse(["status", "--json"]), CLIInvocation(action: .run(.status), json: true))
        XCTAssertEqual(try CLIInvocation.parse(["--json", "next"]), CLIInvocation(action: .run(.next), json: true))
        XCTAssertEqual(try CLIInvocation.parse(["doctor"]).action, .run(.doctor))
        XCTAssertEqual(try CLIInvocation.parse(["resume"]).action, .run(.resume))
        XCTAssertEqual(try CLIInvocation.parse(["RESUME"]).action, .run(.resume))
        XCTAssertEqual(try CLIInvocation.parse(["apply", "Evening"]).action, .run(.apply(scene: "Evening")))
        XCTAssertEqual(try CLIInvocation.parse(["apply", "Late", "Night"]).action, .run(.apply(scene: "Late Night")))
        XCTAssertEqual(try CLIInvocation.parse(["pause"]).action, .run(.pause(.untilNextSwitch)))
        XCTAssertEqual(try CLIInvocation.parse(["pause", "30m"]).action, .run(.pause(.minutes(30))))
        XCTAssertEqual(try CLIInvocation.parse(["pause", "2h"]).action, .run(.pause(.minutes(120))))
        XCTAssertEqual(try CLIInvocation.parse(["pause", "tomorrow"]).action, .run(.pause(.untilTomorrow)))
        XCTAssertEqual(try CLIInvocation.parse(["help"]).action, .help)
        XCTAssertEqual(try CLIInvocation.parse(["--help"]).action, .help)
    }

    func testCLIRejectsBadInput() {
        XCTAssertThrowsError(try CLIInvocation.parse([])) { XCTAssertEqual($0 as? HookError, .empty) }
        XCTAssertThrowsError(try CLIInvocation.parse(["rm"])) { XCTAssertEqual($0 as? HookError, .unknownVerb("rm")) }
        XCTAssertThrowsError(try CLIInvocation.parse(["--force"])) { XCTAssertEqual($0 as? HookError, .unknownVerb("--force")) }
        XCTAssertThrowsError(try CLIInvocation.parse(["status", "now"])) { XCTAssertEqual($0 as? HookError, .unexpectedValue("now")) }
        XCTAssertThrowsError(try CLIInvocation.parse(["apply"])) { XCTAssertEqual($0 as? HookError, .missingValue("scene name")) }
        XCTAssertThrowsError(try CLIInvocation.parse(Array(repeating: "x", count: 9))) {
            XCTAssertEqual($0 as? HookError, .tooLong(limit: HookInput.maxArguments))
        }
        XCTAssertThrowsError(try CLIInvocation.parse(["apply", String(repeating: "a", count: 100_000)])) {
            XCTAssertEqual($0 as? HookError, .tooLong(limit: HookInput.maxValueLength))
        }
        // Kill switches, files and Shortcuts are not verbs.
        for verb in ["killswitch", "set", "run", "shortcut", "write", "nightshift", "brightness"] {
            XCTAssertThrowsError(try CLIInvocation.parse([verb, "x"]), verb)
        }
    }

    // MARK: Pause lengths

    func testPauseLengths() throws {
        XCTAssertEqual(try PauseRequest.parse("next"), .untilNextSwitch)
        XCTAssertEqual(try PauseRequest.parse("until-next"), .untilNextSwitch)
        XCTAssertEqual(try PauseRequest.parse("45"), .minutes(45))
        XCTAssertEqual(try PauseRequest.parse("1m"), .minutes(1))
        XCTAssertEqual(try PauseRequest.parse("24h"), .minutes(1_440))
        XCTAssertEqual(PauseRequest.minutes(90).text, "90m")
        XCTAssertEqual(PauseRequest.minutes(120).text, "2h")
        XCTAssertEqual(PauseRequest.minutes(30).length, .duration(1_800))
        for request in [PauseRequest.untilNextSwitch, .untilTomorrow, .minutes(1), .minutes(90), .minutes(1_440)] {
            XCTAssertEqual(try PauseRequest.parse(request.text), request, "text form reads back")
        }
        for bad in ["0", "0m", "25h", "1441", "-5", "+5", "5.5", "0x10", "１０", "99999999999999999999", "", "m", "h",
                    "10 m", "10s", "forever", "1e3", String(repeating: "9", count: 5_000)] {
            XCTAssertThrowsError(try PauseRequest.parse(bad), bad)
        }
    }

    // MARK: Scene names

    func testSceneNamesAreValidatedAndAllowListed() throws {
        let configured = ["Light", "Dark", "Late Night", "Café"]
        XCTAssertEqual(try HookInput.resolveScene("Dark", among: configured), "Dark")
        XCTAssertEqual(try HookInput.resolveScene("  late night ", among: configured), "Late Night")
        XCTAssertEqual(try HookInput.resolveScene("cafe", among: configured), "Café")
        XCTAssertThrowsError(try HookInput.resolveScene("Evening", among: configured)) {
            XCTAssertEqual($0 as? HookError, .unknownScene("Evening"))
        }
        // Two case-insensitive matches are ambiguous, so neither is picked.
        XCTAssertThrowsError(try HookInput.resolveScene("dark", among: ["Dark", "DARK"]))
        XCTAssertEqual(try HookInput.resolveScene("DARK", among: ["Dark", "DARK"]), "DARK")
    }

    func testHostileSceneNames() {
        let hostile = [
            "../../etc/passwd", "..", "/etc/passwd", "~/Library/Application Support/Halflit/config.json",
            "a/b", "a\\b", "C:\\x", "-rf", "--help", ".hidden", "Dark\n", "Dark\u{0}", "Dark\u{7F}", "Dark\u{85}",
            "Dark\u{202E}kraD", "Da\u{200B}rk", "Dark\u{2028}", "", "   ", String(repeating: "x", count: 65),
            String(repeating: "é", count: 300)
        ]
        for name in hostile {
            XCTAssertThrowsError(try HookInput.sceneName(name), name.debugDescription)
            XCTAssertThrowsError(try HookInput.resolveScene(name, among: [name]), name.debugDescription)
        }
        XCTAssertNoThrow(try HookInput.sceneName(String(repeating: "x", count: 64)))
    }

    func testPreviewIsShortAndClean() {
        XCTAssertEqual(HookInput.preview("ok"), "ok")
        XCTAssertEqual(HookInput.preview("a\nb\u{202E}c"), "a?b?c")
        XCTAssertEqual(HookInput.preview(String(repeating: "z", count: 10_000)), String(repeating: "z", count: 32) + "...")
    }

    // MARK: URLs

    func testURLCommands() throws {
        XCTAssertEqual(try HookURL.parse("halflit://status"), .status)
        XCTAssertEqual(try HookURL.parse("halflit://next/"), .next)
        XCTAssertEqual(try HookURL.parse("HALFLIT://Resume"), .resume)
        XCTAssertEqual(try HookURL.parse("halflit://doctor"), .doctor)
        XCTAssertEqual(try HookURL.parse("halflit://apply?scene=Late%20Night"), .apply(scene: "Late Night"))
        XCTAssertEqual(try HookURL.parse("halflit://pause"), .pause(.untilNextSwitch))
        XCTAssertEqual(try HookURL.parse("halflit://pause?until=next"), .pause(.untilNextSwitch))
        XCTAssertEqual(try HookURL.parse("halflit://pause?until=tomorrow"), .pause(.untilTomorrow))
        XCTAssertEqual(try HookURL.parse("halflit://pause?for=30m"), .pause(.minutes(30)))
    }

    func testHostileURLsAreRefused() {
        let hostile = [
            "", "status", "halflit:", "halflit://", "halflit:status", "https://status", "file:///etc/passwd",
            "halflit://evil", "halflit://killswitch?nightShift=off", "halflit://set?appearance=dark",
            "halflit://run?shortcut=Erase", "halflit://apply", "halflit://apply?scene=",
            "halflit://apply?scene=../../config.json", "halflit://apply?scene=..%2F..%2Fconfig.json",
            "halflit://apply?scene=%2Fetc%2Fpasswd", "halflit://apply?scene=Dark%0A", "halflit://apply?scene=-x",
            "halflit://apply?scene=Dark&scene=Light", "halflit://apply?scene=Dark&shortcut=Erase",
            "halflit://apply?scene=Dark&x-success=https://example.com", "halflit://status?x-success=https://example.com",
            "halflit://status/../../etc/passwd", "halflit://status/%2E%2E/", "halflit://user:pw@status",
            "halflit://status:8080", "halflit://status#frag", "halflit://pause?for=0", "halflit://pause?for=999h",
            "halflit://pause?until=later", "halflit://pause?for=30m&until=next", "halflit://resume?now=1",
            "halflit://apply?scene=" + String(repeating: "A", count: 2_000),
            "halflit://" + String(repeating: "a", count: 5_000)
        ]
        for url in hostile {
            XCTAssertThrowsError(try HookURL.parse(url), String(url.prefix(80)))
        }
        XCTAssertThrowsError(try HookURL.parse(String(repeating: "x", count: 2_000))) {
            XCTAssertEqual($0 as? HookError, .tooLong(limit: HookInput.maxURLLength))
        }
    }

    // MARK: Requests between the CLI and the app

    func testRequestRoundTrip() throws {
        let id = UUID()
        for command in [HookCommand.status, .next, .doctor, .resume, .apply(scene: "Late Night"), .pause(.minutes(90)),
                        .pause(.untilTomorrow)] {
            let request = IPCRequest(id: id, command: command)
            XCTAssertEqual(try IPCRequest.decode(request.userInfo), request)
        }
    }

    func testHostileRequestsAreRefused() {
        let id = UUID().uuidString
        let bad: [[String: String]?] = [
            nil, [:], ["verb": "status"], ["id": "not-a-uuid", "verb": "status"], ["id": id],
            ["id": id, "verb": "status", "path": "/tmp/x"], ["id": id, "verb": "write", "arg": "/tmp/x"],
            ["id": id, "verb": "killswitch", "arg": "nightShift"], ["id": id, "verb": "apply"],
            ["id": id, "verb": "apply", "arg": "../config.json"], ["id": id, "verb": "status", "arg": "x"],
            ["id": id, "verb": "pause", "arg": "100000"], ["id": id, "verb": String(repeating: "s", count: 10_000)],
            ["id": id, "verb": "apply", "arg": String(repeating: "a", count: 100_000)]
        ]
        for info in bad {
            XCTAssertThrowsError(try IPCRequest.decode(info), String(describing: info).prefix(80).description)
        }
    }

    func testNotificationUserInfoMustBeStrings() {
        XCTAssertEqual(IPCChannel.strings(["id": "a", "verb": "status"]), ["id": "a", "verb": "status"])
        XCTAssertNil(IPCChannel.strings(nil))
        XCTAssertNil(IPCChannel.strings(["id": 5]))
        XCTAssertNil(IPCChannel.strings([1: "status"]))
        XCTAssertNil(IPCChannel.strings(["a": "1", "b": "2", "c": "3", "d": "4", "e": "5"]))
    }

    func testRepliesMatchTheirRequest() throws {
        let id = UUID()
        let reply = HookReply(ok: true, message: "Resumed.")
        let info = IPCReply.userInfo(id: id, reply: reply)
        XCTAssertEqual(IPCReply.decode(info, expecting: id), reply)
        XCTAssertNil(IPCReply.decode(info, expecting: UUID()), "another request's reply is ignored")
        XCTAssertNil(IPCReply.decode(["id": id.uuidString, "reply": "not json"], expecting: id))
        XCTAssertNil(IPCReply.decode(["id": id.uuidString, "reply": String(repeating: " ", count: HookReply.maxBytes + 1)],
                                     expecting: id))
    }

    // MARK: Rate limit

    func testRateLimiter() {
        var limiter = RateLimiter(limit: 3, window: 60)
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertTrue(limiter.allow(at: t0))
        XCTAssertTrue(limiter.allow(at: t0.addingTimeInterval(1)))
        XCTAssertTrue(limiter.allow(at: t0.addingTimeInterval(2)))
        XCTAssertFalse(limiter.allow(at: t0.addingTimeInterval(3)))
        XCTAssertFalse(limiter.allow(at: t0.addingTimeInterval(59)))
        XCTAssertTrue(limiter.allow(at: t0.addingTimeInterval(60)), "the first event has left the window")
        XCTAssertFalse(limiter.allow(at: t0.addingTimeInterval(60.5)))
    }
}
