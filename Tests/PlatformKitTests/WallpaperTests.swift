import XCTest
@testable import PlatformKit
@testable import SchedulerCore

@MainActor final class WallpaperTests: XCTestCase {
    func testValidation() throws {
        let dir = try makeTempDirectory()
        let png = try writePNG(named: "light.png", in: dir)
        XCTAssertNil(WallpaperController.problem(with: png))

        XCTAssertNotNil(WallpaperController.problem(with: dir.appending(path: "missing.png")))
        XCTAssertNotNil(WallpaperController.problem(with: dir), "a folder is not an image")

        let fake = dir.appending(path: "fake.png")
        try Data("not an image".utf8).write(to: fake)
        XCTAssertNotNil(WallpaperController.problem(with: fake))
    }

    func testAppliesImageForAppearanceOnEveryScreenAndIsIdempotent() throws {
        let dir = try makeTempDirectory()
        let light = try writePNG(named: "light.png", in: dir)
        let dark = try writePNG(named: "dark.png", in: dir)
        let original = try writePNG(named: "original.png", in: dir)
        let system = FakeWallpaper(["A": original, "B": original])
        let controller = WallpaperController(adapter: system)
        let pair = WallpaperPair(lightImagePath: light.path, darkImagePath: dark.path)

        XCTAssertEqual(controller.apply(pair, appearance: .dark), .applied)
        XCTAssertEqual(system.images, ["A": dark, "B": dark])
        XCTAssertEqual(controller.originals, ["A": original, "B": original])

        // Applying twice changes nothing.
        XCTAssertEqual(controller.apply(pair, appearance: .dark), .skipped("Wallpaper already set"))
        XCTAssertEqual(system.sets.count, 2)

        // Switching to light keeps the first originals.
        XCTAssertEqual(controller.apply(pair, appearance: .light), .applied)
        XCTAssertEqual(system.images, ["A": light, "B": light])
        XCTAssertEqual(controller.originals, ["A": original, "B": original])
    }

    func testRestorePutsOriginalsBack() throws {
        let dir = try makeTempDirectory()
        let dark = try writePNG(named: "dark.png", in: dir)
        let originalA = try writePNG(named: "a.png", in: dir)
        let originalB = try writePNG(named: "b.png", in: dir)
        let system = FakeWallpaper(["A": originalA, "B": originalB])
        let controller = WallpaperController(adapter: system)

        XCTAssertEqual(controller.apply(WallpaperPair(darkImagePath: dark.path), appearance: .dark), .applied)
        try controller.restore()
        XCTAssertEqual(system.images, ["A": originalA, "B": originalB])
        XCTAssertTrue(controller.originals.isEmpty)

        // Restoring again does nothing.
        let setsBefore = system.sets.count
        try controller.restore()
        XCTAssertEqual(system.sets.count, setsBefore)
    }

    func testRestoreKeepsDisconnectedScreenRemembered() throws {
        let dir = try makeTempDirectory()
        let original = try writePNG(named: "o.png", in: dir)
        let system = FakeWallpaper(["A": original])
        let controller = WallpaperController(adapter: system, originals: ["A": original, "Gone": original])
        try controller.restore()
        XCTAssertEqual(controller.originals, ["Gone": original])
    }

    func testMissingImageKeepsCurrentWallpaper() throws {
        let dir = try makeTempDirectory()
        let original = try writePNG(named: "o.png", in: dir)
        let system = FakeWallpaper(["A": original])
        let controller = WallpaperController(adapter: system)
        let result = controller.apply(WallpaperPair(darkImagePath: dir.appending(path: "moved.png").path), appearance: .dark)
        guard case .failed(let reason) = result else { return XCTFail("expected failure, got \(result)") }
        XCTAssertTrue(reason.contains("not found"))
        XCTAssertTrue(system.sets.isEmpty)
        XCTAssertTrue(controller.originals.isEmpty)
    }

    func testMissingSideOfPairAndUnknownAppearance() throws {
        let system = FakeWallpaper(["A": URL(fileURLWithPath: "/x.png")])
        let controller = WallpaperController(adapter: system)
        XCTAssertEqual(controller.apply(WallpaperPair(darkImagePath: "/x.png"), appearance: .light), .skipped("No light wallpaper is set"))
        XCTAssertEqual(controller.apply(WallpaperPair(darkImagePath: "/x.png"), appearance: nil), .failed("Current appearance is unknown"))
        XCTAssertTrue(system.sets.isEmpty)
    }

    func testOneScreenFailingStillSetsTheOthers() throws {
        let dir = try makeTempDirectory()
        let dark = try writePNG(named: "dark.png", in: dir)
        let original = try writePNG(named: "o.png", in: dir)
        let system = FakeWallpaper(["A": original, "B": original])
        system.failing = ["A"]
        let controller = WallpaperController(adapter: system)
        let result = controller.apply(WallpaperPair(darkImagePath: dark.path), appearance: .dark)
        guard case .failed(let reason) = result else { return XCTFail("expected failure, got \(result)") }
        XCTAssertTrue(reason.contains("Display A"))
        XCTAssertEqual(system.images["B"], dark)
        XCTAssertEqual(controller.originals, ["B": original], "only screens actually changed are remembered")
    }
}
