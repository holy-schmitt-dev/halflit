import XCTest
@testable import PlatformKit
@testable import SchedulerCore

@MainActor final class AppearanceAdapterTests: XCTestCase {
    let global = UserDefaults.globalDomain

    func testReadsAppearanceFromGlobalDefaults() {
        let defaults = FakeDefaults()
        let adapter = SystemAppearanceAdapter(scripts: FakeScripts(), defaults: defaults)
        XCTAssertEqual(adapter.current(), .light)
        defaults.values[global] = ["AppleInterfaceStyle": "Dark"]
        XCTAssertEqual(adapter.current(), .dark)
    }

    func testDetectsMacOSAuto() {
        let defaults = FakeDefaults()
        let adapter = SystemAppearanceAdapter(scripts: FakeScripts(), defaults: defaults)
        XCTAssertFalse(adapter.macOSAutoIsOn())
        defaults.values[global] = ["AppleInterfaceStyleSwitchesAutomatically": true]
        XCTAssertTrue(adapter.macOSAutoIsOn())
    }

    func testSetUsesSystemEventsAndChecksReadBack() throws {
        let scripts = FakeScripts()
        scripts.reply = { $0.contains("set dark mode to true") ? "dark" : "light" }
        let adapter = SystemAppearanceAdapter(scripts: scripts, defaults: FakeDefaults())

        try adapter.set(.dark)
        XCTAssertEqual(scripts.scripts.count, 1)
        XCTAssertTrue(scripts.scripts[0].contains("tell application \"System Events\""))
        XCTAssertTrue(scripts.scripts[0].contains("set dark mode to true"))

        try adapter.set(.light)
        XCTAssertTrue(scripts.scripts[1].contains("set dark mode to false"))
    }

    func testSetThrowsWhenReadBackDoesNotMatch() {
        let scripts = FakeScripts()
        scripts.reply = { _ in "light" }
        let adapter = SystemAppearanceAdapter(scripts: scripts, defaults: FakeDefaults())
        XCTAssertThrowsError(try adapter.set(.dark))
    }

    func testSetPassesScriptErrorsThrough() {
        let scripts = FakeScripts()
        scripts.reply = { _ in throw PlatformError("Not authorized to send Apple events to System Events.") }
        let adapter = SystemAppearanceAdapter(scripts: scripts, defaults: FakeDefaults())
        XCTAssertThrowsError(try adapter.set(.dark)) { error in
            XCTAssertEqual("\(error)", "Not authorized to send Apple events to System Events.")
        }
    }

    func testTurningOffMacOSAutoWritesFalseAndReadsItBack() throws {
        let defaults = FakeDefaults()
        defaults.values[global] = ["AppleInterfaceStyleSwitchesAutomatically": true]
        let adapter = SystemAppearanceAdapter(scripts: FakeScripts(), defaults: defaults)
        XCTAssertTrue(adapter.macOSAutoIsOn())

        try adapter.turnOffMacOSAuto()
        XCTAssertEqual(defaults.values[global]?["AppleInterfaceStyleSwitchesAutomatically"] as? Bool, false)
        XCTAssertFalse(adapter.macOSAutoIsOn())
    }

    func testTurningOffMacOSAutoThrowsWhenItStaysOn() {
        let defaults = FakeDefaults()
        defaults.values[global] = ["AppleInterfaceStyleSwitchesAutomatically": true]
        defaults.dropWrites = true
        let adapter = SystemAppearanceAdapter(scripts: FakeScripts(), defaults: defaults)
        XCTAssertThrowsError(try adapter.turnOffMacOSAuto())
        XCTAssertTrue(adapter.macOSAutoIsOn())
    }
}
