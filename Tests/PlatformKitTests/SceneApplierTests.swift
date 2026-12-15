import XCTest
@testable import PlatformKit
@testable import SchedulerCore

@MainActor final class SceneApplierTests: XCTestCase {
    func testAppliesOnlyWhatTheSceneSets() {
        let appearance = FakeAppearance()
        let terminal = FakeTheme(.terminal)
        let applier = SceneApplier(appearance: appearance, devThemes: [terminal])

        XCTAssertEqual(applier.apply(Scene()), [])
        XCTAssertTrue(appearance.setCalls.isEmpty)

        let outcomes = applier.apply(Scene(devThemes: DevThemes(terminal: "Pro")))
        XCTAssertEqual(outcomes, [FeatureOutcome(feature: .devTheme(.terminal), result: .applied)])
        XCTAssertTrue(appearance.setCalls.isEmpty)
        XCTAssertEqual(terminal.applied.first?.1, .light, "themes follow the current appearance when the scene sets none")
    }

    func testFixedOrderAndEveryFeatureReported() throws {
        let dir = try makeTempDirectory()
        let dark = try writePNG(named: "dark.png", in: dir)
        let wallpaper = FakeWallpaper(["A": try writePNG(named: "o.png", in: dir)])
        let themes = DevApp.allCases.map(FakeTheme.init)
        let applier = SceneApplier(appearance: FakeAppearance(), wallpaper: WallpaperController(adapter: wallpaper),
                                   devThemes: themes.reversed())
        let scene = Scene(appearance: .dark, trueTone: false, nightShift: .on(warmth: 0.5),
                          wallpaper: WallpaperPair(darkImagePath: dark.path),
                          devThemes: DevThemes(terminal: "t", iTerm2: "i", vsCode: "v", cursor: "c", xcode: "x"),
                          displayBrightness: 40, keyboardBacklight: 0, focusShortcut: "Evening", rampSeconds: 60)

        let outcomes = applier.apply(scene)
        XCTAssertEqual(outcomes.map(\.feature), [.appearance, .trueTone, .nightShift, .wallpaper,
                                                 .devTheme(.terminal), .devTheme(.iTerm2), .devTheme(.vsCode),
                                                 .devTheme(.cursor), .devTheme(.xcode),
                                                 .displayBrightness, .keyboardBacklight, .focusShortcut])
        XCTAssertEqual(outcomes[0].result, .applied)
        XCTAssertEqual(outcomes[1].result, .unavailable("Not available in this build"))
        XCTAssertEqual(outcomes[3].result, .applied)
        XCTAssertEqual(wallpaper.images["A"], dark, "wallpaper follows the scene's appearance")
        for theme in themes { XCTAssertEqual(theme.applied.map(\.1), [.dark]) }

        // Applying the same scene again changes nothing.
        let again = applier.apply(scene)
        XCTAssertEqual(again[0].result, .skipped("Already dark"))
        XCTAssertEqual(again[3].result, .skipped("Wallpaper already set"))
    }

    func testMacOSAutoIsNotFought() {
        let appearance = FakeAppearance()
        appearance.auto = true
        let terminal = FakeTheme(.terminal)
        let applier = SceneApplier(appearance: appearance, devThemes: [terminal])
        let outcomes = applier.apply(Scene(appearance: .dark, devThemes: DevThemes(terminal: "Pro")))
        guard case .unavailable(let reason) = outcomes[0].result else { return XCTFail("expected a warning") }
        XCTAssertTrue(reason.contains("Auto"))
        XCTAssertTrue(appearance.setCalls.isEmpty)
        XCTAssertEqual(terminal.applied.first?.1, .light, "themes match what macOS shows, not the unapplied scene")
    }

    func testOneFailureDoesNotStopTheRest() {
        let appearance = FakeAppearance()
        appearance.failSet = true
        let xcode = FakeTheme(.xcode)
        let applier = SceneApplier(appearance: appearance, devThemes: [xcode])
        let outcomes = applier.apply(Scene(appearance: .dark, wallpaper: WallpaperPair(darkImagePath: "/nope.png"),
                                           devThemes: DevThemes(vsCode: "v", xcode: "x")))
        XCTAssertEqual(outcomes, [
            FeatureOutcome(feature: .appearance, result: .failed("System Events said no")),
            FeatureOutcome(feature: .wallpaper, result: .unavailable("Wallpaper switching is off")),
            FeatureOutcome(feature: .devTheme(.vsCode), result: .unavailable("VS Code theme switching is off")),
            FeatureOutcome(feature: .devTheme(.xcode), result: .applied)
        ])
        XCTAssertEqual(xcode.applied.first?.1, .light)
    }

    func testFocusLinkRunsTheScenesShortcut() {
        let shortcuts = FakeShortcuts()
        let applier = SceneApplier(appearance: FakeAppearance(), shortcuts: shortcuts)
        XCTAssertEqual(applier.apply(Scene(appearance: .dark)).map(\.feature), [.appearance])
        XCTAssertEqual(shortcuts.ran, [], "a scene without a Shortcut runs none")

        let outcomes = applier.apply(Scene(appearance: .dark, focusShortcut: "Evening \"Focus\"; rm -rf ~"))
        XCTAssertEqual(outcomes.last, FeatureOutcome(feature: .focusShortcut, result: .applied))
        XCTAssertEqual(shortcuts.ran, ["Evening \"Focus\"; rm -rf ~"], "the name is passed through as one argument")

        shortcuts.failure = PlatformError("not found")
        XCTAssertEqual(applier.apply(Scene(focusShortcut: "Gone")), [FeatureOutcome(feature: .focusShortcut, result: .failed("not found"))])
        XCTAssertEqual(SceneApplier().apply(Scene(focusShortcut: "Evening")),
                       [FeatureOutcome(feature: .focusShortcut, result: .unavailable("Running Shortcuts is off"))])
    }

    func testShortcutArgumentsAreAnArrayAndNamesAreChecked() throws {
        XCTAssertEqual(try ProcessShortcutsRunner.arguments(for: "Evening Focus"), ["run", "Evening Focus"])
        XCTAssertEqual(try ProcessShortcutsRunner.arguments(for: "a'b\"c;$(d)`e`|f&g"), ["run", "a'b\"c;$(d)`e`|f&g"])
        XCTAssertEqual(ProcessShortcutsRunner.tool.path, "/usr/bin/shortcuts")
        for bad in ["", "-i", "--output-path=/tmp/x", "Focus\n", "Fo\u{0}cus", "Fo\u{202E}cus", String(repeating: "x", count: 129)] {
            XCTAssertThrowsError(try ProcessShortcutsRunner.arguments(for: bad), bad.debugDescription)
        }
        XCTAssertNoThrow(try ShortcutName.validated(String(repeating: "x", count: 128)))
    }

    func testRestoreRunsEveryAdapter() throws {
        let dir = try makeTempDirectory()
        let original = try writePNG(named: "o.png", in: dir)
        let dark = try writePNG(named: "d.png", in: dir)
        let wallpaper = FakeWallpaper(["A": original])
        let applier = SceneApplier(appearance: FakeAppearance(), wallpaper: WallpaperController(adapter: wallpaper),
                                   devThemes: [FakeTheme(.vsCode)])
        _ = applier.apply(Scene(appearance: .dark, wallpaper: WallpaperPair(darkImagePath: dark.path)))
        XCTAssertEqual(applier.restore().map(\.result), [.applied, .applied])
        XCTAssertEqual(wallpaper.images["A"], original)
    }
}
