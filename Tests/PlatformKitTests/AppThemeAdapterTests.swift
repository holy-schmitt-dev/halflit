import XCTest
@testable import PlatformKit
@testable import SchedulerCore

@MainActor final class TerminalThemeAdapterTests: XCTestCase {
    /// A fake Terminal with a default profile, answering the adapter's script like the real one.
    func makeTerminal(running: Bool = true, profile: String = "Basic") -> (TerminalThemeAdapter, FakeScripts, FakeApps) {
        let scripts = FakeScripts()
        var current = profile
        scripts.reply = { source in
            guard let wanted = source.split(separator: "\n").first(where: { $0.contains("settings set ") })?
                .components(separatedBy: "settings set \"").last?.dropLast() else { return "" }
            let name = String(wanted)
            if name == current { return "unchanged" }
            defer { current = name }
            return "changed:" + current
        }
        let apps = FakeApps()
        if running { apps.running = [TerminalThemeAdapter.bundleID] }
        return (TerminalThemeAdapter(scripts: scripts, apps: apps), scripts, apps)
    }

    func testDoesNotTalkToTerminalWhenItIsNotRunning() {
        let (adapter, scripts, _) = makeTerminal(running: false)
        XCTAssertEqual(adapter.apply(theme: "Pro", appearance: .dark), .unavailable("Terminal is not running"))
        XCTAssertTrue(scripts.scripts.isEmpty)
    }

    func testSwitchesProfileIdempotentlyAndRestores() throws {
        let (adapter, scripts, _) = makeTerminal()
        XCTAssertEqual(adapter.apply(theme: "Pro", appearance: .dark), .applied)
        XCTAssertEqual(adapter.originalProfile, "Basic")
        XCTAssertTrue(scripts.scripts[0].contains("tell application id \"com.apple.Terminal\""))

        XCTAssertEqual(adapter.apply(theme: "Pro", appearance: .dark), .skipped("Terminal profile already set"))
        XCTAssertEqual(adapter.apply(theme: "Novel", appearance: .light), .applied)
        XCTAssertEqual(adapter.originalProfile, "Basic", "the first original is kept")

        try adapter.restore()
        XCTAssertTrue(scripts.scripts.last!.contains("settings set \"Basic\""))
        XCTAssertNil(adapter.originalProfile)
    }

    func testProfileNamesAreQuotedSafely() throws {
        let script = try TerminalThemeAdapter.script(profile: "My \"Night\" \\ Theme")
        XCTAssertTrue(script.contains("settings set \"My \\\"Night\\\" \\\\ Theme\""))
        XCTAssertThrowsError(try TerminalThemeAdapter.script(profile: "x\"\ndo shell script \"y"))
        XCTAssertThrowsError(try TerminalThemeAdapter.script(profile: ""))
    }

    func testScriptErrorIsAFailedResult() {
        let (adapter, scripts, _) = makeTerminal()
        scripts.reply = { _ in throw PlatformError("Can't get settings set \"Nope\".") }
        XCTAssertEqual(adapter.apply(theme: "Nope", appearance: nil), .failed("Terminal: Can't get settings set \"Nope\"."))
        XCTAssertNil(adapter.originalProfile)
    }
}

@MainActor final class XcodeThemeAdapterTests: XCTestCase {
    let domain = "com.apple.dt.Xcode"

    func makeXcode() -> (XcodeThemeAdapter, FakeDefaults) {
        let defaults = FakeDefaults()
        let apps = FakeApps()
        apps.installed = [XcodeThemeAdapter.bundleID]
        return (XcodeThemeAdapter(defaults: defaults, apps: apps), defaults)
    }

    func testSetsKeyForAppearanceIdempotently() {
        let (adapter, defaults) = makeXcode()
        XCTAssertEqual(adapter.apply(theme: "Midnight", appearance: .dark), .applied)
        XCTAssertEqual(defaults.string(forKey: "XCFontAndColorCurrentDarkTheme", domain: domain), "Midnight.xccolortheme")
        XCTAssertEqual(adapter.apply(theme: "Midnight.xccolortheme", appearance: .dark), .skipped("Xcode theme already set"))
        XCTAssertEqual(defaults.writes, 1)

        XCTAssertEqual(adapter.apply(theme: "Presentation (Light)", appearance: .light), .applied)
        XCTAssertEqual(defaults.string(forKey: "XCFontAndColorCurrentTheme", domain: domain), "Presentation (Light).xccolortheme")
    }

    func testRestorePutsBackOrRemovesOnlyWhatHalflitWrote() throws {
        let (adapter, defaults) = makeXcode()
        defaults.values[domain] = ["XCFontAndColorCurrentTheme": "Default (Light).xccolortheme", "Other": "kept"]
        _ = adapter.apply(theme: "A", appearance: .light)
        _ = adapter.apply(theme: "B", appearance: .light)
        _ = adapter.apply(theme: "Night", appearance: .dark)

        try adapter.restore()
        XCTAssertEqual(defaults.string(forKey: "XCFontAndColorCurrentTheme", domain: domain), "Default (Light).xccolortheme")
        XCTAssertNil(defaults.string(forKey: "XCFontAndColorCurrentDarkTheme", domain: domain), "Halflit added it, so it is taken out")
        XCTAssertEqual(defaults.string(forKey: "Other", domain: domain), "kept")
        XCTAssertTrue(adapter.snapshots.isEmpty)
    }

    func testRestoreLeavesAThemeTheUserChangedSince() throws {
        let (adapter, defaults) = makeXcode()
        _ = adapter.apply(theme: "Night", appearance: .dark)
        defaults.values[domain]?["XCFontAndColorCurrentDarkTheme"] = "Theirs.xccolortheme"
        try adapter.restore()
        XCTAssertEqual(defaults.string(forKey: "XCFontAndColorCurrentDarkTheme", domain: domain), "Theirs.xccolortheme")
    }

    func testNotInstalledAndReadBackFailure() {
        let notInstalled = XcodeThemeAdapter(defaults: FakeDefaults(), apps: FakeApps())
        XCTAssertEqual(notInstalled.apply(theme: "X", appearance: .dark), .unavailable("Xcode is not installed"))

        let (adapter, defaults) = makeXcode()
        defaults.dropWrites = true
        XCTAssertEqual(adapter.apply(theme: "X", appearance: .dark), .failed("Xcode: the theme setting did not stick"))
        XCTAssertTrue(adapter.snapshots.isEmpty)
    }
}

@MainActor final class ITerm2ThemeAdapterTests: XCTestCase {
    func testOnlyExplainsThePreferredRoute() throws {
        let adapter = ITerm2ThemeAdapter()
        XCTAssertEqual(adapter.apply(theme: "Anything", appearance: .dark), .skipped(ITerm2ThemeAdapter.note))
        adapter.restore()
    }
}
