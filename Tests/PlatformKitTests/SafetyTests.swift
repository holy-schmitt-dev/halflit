import XCTest

/// Tests must never change the real system (CLAUDE.md). The real seams are only ever built by the app,
/// so these tests check that no PlatformKit test constructs one.
final class SafetyTests: XCTestCase {
    func testTestsNeverBuildRealSystemSeams() throws {
        let here = URL(fileURLWithPath: #filePath)
        let real = ["NSAppleScriptRunner", "SystemDefaultsStore", "WorkspaceAppEnvironment", "WorkspaceWallpaperAdapter",
                    "WindowServerFullscreenProbe", "PowerAssertionDisplaySleepProbe", "LibprocProcessNameProbe",
                    "CoreMediaIOCameraProbe", "CoreAudioMicrophoneProbe", "ProcessShortcutsRunner", "Process"]
        let files = try FileManager.default.contentsOfDirectory(at: here.deletingLastPathComponent(), includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" && $0.lastPathComponent != here.lastPathComponent }
        XCTAssertGreaterThan(files.count, 3)
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            for name in real {
                XCTAssertFalse(text.contains(name + "("), "\(file.lastPathComponent) builds \(name)")
            }
        }
    }
}
