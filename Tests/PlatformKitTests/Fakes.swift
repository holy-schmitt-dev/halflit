import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import PlatformKit
@testable import SchedulerCore

// Fakes for every system seam. Tests never construct NSAppleScriptRunner, SystemDefaultsStore,
// WorkspaceAppEnvironment, WorkspaceWallpaperAdapter or a real guard probe (SafetyTests checks this).

@MainActor final class FakeScripts: AppleScriptRunner {
    var scripts: [String] = []
    var reply: (String) throws -> String = { _ in "" }

    func run(_ source: String) throws -> String {
        scripts.append(source)
        return try reply(source)
    }
}

@MainActor final class FakeDefaults: DefaultsStore {
    var values: [String: [String: Any]] = [:]
    var writes = 0
    /// When set, writes are dropped, to test read-back.
    var dropWrites = false

    func string(forKey key: String, domain: String) -> String? { values[domain]?[key] as? String }
    func bool(forKey key: String, domain: String) -> Bool? { values[domain]?[key] as? Bool }

    func setString(_ value: String?, forKey key: String, domain: String) throws {
        writes += 1
        if dropWrites { return }
        values[domain, default: [:]][key] = value
    }

    func setBool(_ value: Bool?, forKey key: String, domain: String) throws {
        writes += 1
        if dropWrites { return }
        values[domain, default: [:]][key] = value
    }
}

@MainActor final class FakeApps: AppEnvironment {
    var running: Set<String> = []
    var installed: Set<String> = []
    func isRunning(bundleID: String) -> Bool { running.contains(bundleID) }
    func isInstalled(bundleID: String) -> Bool { installed.contains(bundleID) }
}

@MainActor final class FakeWallpaper: WallpaperAdapter {
    var images: [String: URL]
    var sets: [(URL, String)] = []
    var failing: Set<String> = []

    init(_ images: [String: URL]) { self.images = images }

    var screenIDs: [String] { images.keys.sorted() }
    func currentImage(for screenID: String) -> URL? { images[screenID] }
    func setImage(_ url: URL, for screenID: String) throws {
        if failing.contains(screenID) { throw PlatformError("set failed") }
        sets.append((url, screenID))
        images[screenID] = url
    }
}

@MainActor final class FakeAppearance: AppearanceAdapter {
    var value: Appearance = .light
    var auto = false
    var setCalls: [Appearance] = []
    var failSet = false

    func current() throws -> Appearance { value }
    func set(_ appearance: Appearance) throws {
        setCalls.append(appearance)
        if failSet { throw PlatformError("System Events said no") }
        value = appearance
    }
    func macOSAutoIsOn() -> Bool { auto }
    var takeoverCalls = 0
    func turnOffMacOSAuto() throws { takeoverCalls += 1; auto = false }
}

@MainActor final class FakeTheme: DevThemeAdapter {
    let app: DevApp
    var applied: [(String, Appearance?)] = []
    init(_ app: DevApp) { self.app = app }
    func apply(theme: String, appearance: Appearance?) -> FeatureResult {
        applied.append((theme, appearance))
        return .applied
    }
    func restore() throws {}
}

/// One fake for every guard probe. Counts reads so tests can check a turned-off signal is never read.
@MainActor final class FakeGuardProbes: FullscreenProbe, DisplaySleepProbe, ProcessNameProbe {
    var fullscreen = false
    var displaySleepApps: Set<String> = []
    var processNames: Set<String> = []
    var reads: [String] = []

    func isFullscreenAppOnActiveSpace() -> Bool { reads.append("fullscreen"); return fullscreen }
    func appsPreventingDisplaySleep() -> Set<String> { reads.append("displaySleep"); return displaySleepApps }
    func runningProcessNames() -> Set<String> { reads.append("processes"); return processNames }
}

/// Records Shortcut names instead of running /usr/bin/shortcuts.
@MainActor final class FakeShortcuts: ShortcutsRunning {
    var ran: [String] = []
    var failure: PlatformError?

    func run(_ name: String) throws {
        if let failure { throw failure }
        ran.append(try ShortcutName.validated(name))
    }
}

@MainActor final class FakeDevice: DeviceInUseProbe {
    var inUse = false
    var reads = 0
    func isInUse() -> Bool { reads += 1; return inUse }
}

extension XCTestCase {
    /// A fresh temporary directory, removed when the test ends.
    func makeTempDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "halflit-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    /// Writes a 2x2 PNG into `directory`.
    func writePNG(named name: String, in directory: URL) throws -> URL {
        let url = directory.appending(path: name)
        let context = try XCTUnwrap(CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try XCTUnwrap(context.makeImage())
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return url
    }
}
