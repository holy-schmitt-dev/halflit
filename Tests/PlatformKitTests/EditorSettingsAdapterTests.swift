import XCTest
@testable import PlatformKit
@testable import SchedulerCore

@MainActor final class EditorSettingsAdapterTests: XCTestCase {
    let userSettings = """
    // My settings
    {
        "editor.fontSize": 14, // keep this comment
        /* and this one */
        "workbench.preferredDarkColorTheme": "Default Dark Modern",
    }

    """

    func makeSettings(_ text: String?) throws -> URL {
        let user = try makeTempDirectory().appending(path: "Code/User", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: user, withIntermediateDirectories: true)
        let url = user.appending(path: "settings.json")
        if let text { try Data(text.utf8).write(to: url) }
        return url
    }

    func read(_ url: URL) throws -> String { try String(contentsOf: url, encoding: .utf8) }

    func testWritesKeysKeepsCommentsAndBacksUpOnce() throws {
        let url = try makeSettings(userSettings)
        let adapter = EditorSettingsAdapter(app: .vsCode, settingsURL: url)

        XCTAssertEqual(adapter.apply(theme: "Solarized Dark", appearance: .dark), .applied)
        XCTAssertEqual(try read(url), """
        // My settings
        {
            "editor.fontSize": 14, // keep this comment
            /* and this one */
            "workbench.preferredDarkColorTheme": "Solarized Dark",
            "window.autoDetectColorScheme": true,
        }

        """)
        XCTAssertEqual(try read(adapter.backupURL), userSettings)

        XCTAssertEqual(adapter.apply(theme: "Solarized Light", appearance: .light), .applied)
        XCTAssertTrue(try read(url).contains("\"workbench.preferredLightColorTheme\": \"Solarized Light\""))
        XCTAssertTrue(try read(url).contains("\"workbench.preferredDarkColorTheme\": \"Solarized Dark\""))
        XCTAssertEqual(try read(adapter.backupURL), userSettings, "the backup is taken only once")
    }

    func testApplyingTwiceChangesNothing() throws {
        let url = try makeSettings(userSettings)
        let adapter = EditorSettingsAdapter(app: .cursor, settingsURL: url)
        XCTAssertEqual(adapter.apply(theme: "Monokai", appearance: .dark), .applied)
        let after = try Data(contentsOf: url)
        let modified = try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date

        XCTAssertEqual(adapter.apply(theme: "Monokai", appearance: .dark), .skipped("Cursor theme already set"))
        XCTAssertEqual(try Data(contentsOf: url), after)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date, modified)
    }

    func testRestoreGivesBackTheOriginalBytes() throws {
        let url = try makeSettings(userSettings)
        let adapter = EditorSettingsAdapter(app: .vsCode, settingsURL: url)
        XCTAssertEqual(adapter.apply(theme: "A", appearance: .dark), .applied)
        XCTAssertEqual(adapter.apply(theme: "B", appearance: .light), .applied)
        XCTAssertEqual(adapter.apply(theme: "C", appearance: .dark), .applied)

        try adapter.restore()
        XCTAssertEqual(try read(url), userSettings)
        XCTAssertTrue(adapter.snapshots.isEmpty)
        try adapter.restore()
        XCTAssertEqual(try read(url), userSettings)
    }

    func testRestoreLeavesKeysTheUserChangedSince() throws {
        let url = try makeSettings("{\n    \"a\": 1\n}\n")
        let adapter = EditorSettingsAdapter(app: .vsCode, settingsURL: url)
        XCTAssertEqual(adapter.apply(theme: "Mine", appearance: .dark), .applied)

        // The user picks another theme by hand.
        let edited = try read(url).replacingOccurrences(of: "\"Mine\"", with: "\"Theirs\"")
        try Data(edited.utf8).write(to: url)

        try adapter.restore()
        XCTAssertEqual(try read(url), "{\n    \"a\": 1,\n    \"workbench.preferredDarkColorTheme\": \"Theirs\"\n}\n")
    }

    func testRefusesAFileItCannotParse() throws {
        let broken = "{\n    \"a\": 1,,\n}\n"
        let url = try makeSettings(broken)
        let adapter = EditorSettingsAdapter(app: .vsCode, settingsURL: url)
        guard case .failed = adapter.apply(theme: "X", appearance: .dark) else { return XCTFail("expected failure") }
        XCTAssertEqual(try read(url), broken)
        XCTAssertFalse(FileManager.default.fileExists(atPath: adapter.backupURL.path))
        XCTAssertTrue(adapter.snapshots.isEmpty)
    }

    func testCreatesSettingsWhenTheFolderExistsAndSkipsWhenItDoesNot() throws {
        let url = try makeSettings(nil)
        let adapter = EditorSettingsAdapter(app: .vsCode, settingsURL: url)
        XCTAssertEqual(adapter.apply(theme: "X", appearance: .light), .applied)
        XCTAssertEqual(try read(url), "{\n    \"window.autoDetectColorScheme\": true,\n    \"workbench.preferredLightColorTheme\": \"X\"\n}\n")
        XCTAssertFalse(FileManager.default.fileExists(atPath: adapter.backupURL.path), "nothing to back up")

        let missing = try makeTempDirectory().appending(path: "Cursor/User/settings.json")
        XCTAssertEqual(EditorSettingsAdapter(app: .cursor, settingsURL: missing).apply(theme: "X", appearance: .light),
                       .unavailable("Cursor settings folder not found"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: missing.deletingLastPathComponent().path))
    }

    func testEditsTheTargetOfASymlinkAndKeepsTheLink() throws {
        let dir = try makeTempDirectory()
        let real = dir.appending(path: "dotfiles-settings.json")
        try Data("{}".utf8).write(to: real)
        let user = dir.appending(path: "Code/User", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: user, withIntermediateDirectories: true)
        let link = user.appending(path: "settings.json")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)

        XCTAssertEqual(EditorSettingsAdapter(app: .vsCode, settingsURL: link).apply(theme: "X", appearance: .dark), .applied)
        XCTAssertNotNil(try? FileManager.default.destinationOfSymbolicLink(atPath: link.path))
        XCTAssertTrue(try read(real).contains("\"workbench.preferredDarkColorTheme\": \"X\""))
    }

    func testUnknownAppearanceWritesNothing() throws {
        let url = try makeSettings(userSettings)
        XCTAssertEqual(EditorSettingsAdapter(app: .vsCode, settingsURL: url).apply(theme: "X", appearance: nil),
                       .failed("Current appearance is unknown"))
        XCTAssertEqual(try read(url), userSettings)
    }

    func testDefaultPaths() {
        let home = URL(fileURLWithPath: "/Users/example")
        XCTAssertEqual(EditorSettingsAdapter.defaultSettingsURL(for: .vsCode, home: home)?.path,
                       "/Users/example/Library/Application Support/Code/User/settings.json")
        XCTAssertEqual(EditorSettingsAdapter.defaultSettingsURL(for: .cursor, home: home)?.path,
                       "/Users/example/Library/Application Support/Cursor/User/settings.json")
        XCTAssertNil(EditorSettingsAdapter.defaultSettingsURL(for: .xcode, home: home))
    }
}
