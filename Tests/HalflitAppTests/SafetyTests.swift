import XCTest

/// Tests must never change the real system (CLAUDE.md). The real seams are only built by the app, so
/// these checks make sure no HalflitApp test constructs one or touches the real config directory.
final class SafetyTests: XCTestCase {
    func testTestsNeverBuildRealSystemSeams() throws {
        let here = URL(fileURLWithPath: #filePath)
        let real = ["AppModel.live", "SystemSceneApplier(", "PrivateFeatureApplier(", "HelperClient(", "TimerWakeScheduler(",
                    "CoreLocationFixer(", "MainAppLoginItem(", "AppActivation(", "AppDelegate(", "SystemGuardSignals(",
                    "ConfigStore.defaultDirectory", "NotificationCenter.default", "NSWorkspace.shared", "SMAppService.mainApp",
                    "NSApplication.shared", "DistributedHookCenter(", "DistributedNotificationCenter",
                    "ProcessShortcutsRunner(", "SavedFiles.defaultDirectory"]
        let files = try FileManager.default.contentsOfDirectory(at: here.deletingLastPathComponent(), includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" && $0.lastPathComponent != here.lastPathComponent }
        XCTAssertGreaterThan(files.count, 3)
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            for name in real {
                XCTAssertFalse(text.contains(name), "\(file.lastPathComponent) uses \(name)")
            }
        }
    }
}
