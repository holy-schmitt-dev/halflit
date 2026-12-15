import XCTest

/// Tests must never change the real system or reach the real app (CLAUDE.md). These checks make sure
/// no CLI test posts real distributed notifications or reads the real Halflit folder.
final class SafetyTests: XCTestCase {
    func testTestsNeverBuildRealSystemSeams() throws {
        let here = URL(fileURLWithPath: #filePath)
        let real = ["DistributedHookCenter(", "DistributedNotificationCenter", "SavedFiles.defaultDirectory",
                    "defaultDirectory()", "Process(", "NSWorkspace"]
        let files = try FileManager.default.contentsOfDirectory(at: here.deletingLastPathComponent(), includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" && $0.lastPathComponent != here.lastPathComponent }
        XCTAssertGreaterThanOrEqual(files.count, 2)
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            for name in real {
                XCTAssertFalse(text.contains(name), "\(file.lastPathComponent) uses \(name)")
            }
        }
    }
}
