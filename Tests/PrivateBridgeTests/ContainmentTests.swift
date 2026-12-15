import XCTest

/// Source scans (read-only) for the private-API rules in CLAUDE.md and docs/SPEC.md 2.4.
final class ContainmentTests: XCTestCase {
    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    func swiftFiles(in directory: URL) throws -> [URL] {
        let enumerator = try XCTUnwrap(FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil))
        return enumerator.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
    }

    func testOnlyPrivateBridgeAndTheHelperTouchPrivateFrameworks() throws {
        let tokens = ["dlopen", "dlsym", "NSClassFromString", "NSSelectorFromString", "PrivateFrameworks",
                      "CoreBrightness", "DisplayServices", "import PrivateBridge"]
        let sources = Self.root.appendingPathComponent("Sources")
        let allowed = ["PrivateBridge", "HalflitHelper"].map { sources.appendingPathComponent($0).path + "/" }
        let files = try swiftFiles(in: sources).filter { file in !allowed.contains { file.path.hasPrefix($0) } }
        XCTAssertFalse(files.isEmpty)
        // The app reaches the helper through HelperClient, from this one file only. Every other token
        // stays forbidden there too.
        let appDoor = sources.appendingPathComponent("HalflitApp/PrivateFeatures.swift").path
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            for token in tokens where !(token == "import PrivateBridge" && file.path == appDoor) {
                XCTAssertFalse(text.contains(token), "\(file.lastPathComponent) uses \(token)")
            }
        }
    }

    func testNoPrivateFrameworkIsLinkedAtBuildTime() throws {
        let manifest = try String(contentsOf: Self.root.appendingPathComponent("Package.swift"), encoding: .utf8)
        for token in ["linkerSettings", "unsafeFlags", "linkedFramework", "PrivateFrameworks", ".tbd"] {
            XCTAssertFalse(manifest.contains(token), "Package.swift uses \(token)")
        }
        for file in try swiftFiles(in: Self.root.appendingPathComponent("Sources")) {
            let text = try String(contentsOf: file, encoding: .utf8)
            for token in ["import CoreBrightness", "import DisplayServices", "@_silgen_name", "_dyld"] {
                XCTAssertFalse(text.contains(token), "\(file.lastPathComponent) uses \(token)")
            }
        }
    }

    /// Tests must never change the real system: no PrivateBridge test builds the real runtime or connection.
    func testTestsNeverBuildTheRealRuntimeOrConnection() throws {
        let here = URL(fileURLWithPath: #filePath)
        let files = try swiftFiles(in: here.deletingLastPathComponent()).filter { $0.lastPathComponent != here.lastPathComponent }
        XCTAssertGreaterThanOrEqual(files.count, 3)
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            for name in ["SystemRuntime(", "XPCTransport(", "ObjectReceiver(", "NSXPCConnection(", "makeTransport: { X"] {
                XCTAssertFalse(text.contains(name), "\(file.lastPathComponent) builds \(name)")
            }
        }
    }
}
