import XCTest

/// Scans Sources/ (read-only) for APIs the repo rules forbid. See CLAUDE.md "Local only, no network".
final class SourcePolicyTests: XCTestCase {
    static let sourcesRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Sources")

    func swiftFiles(in directory: URL) throws -> [URL] {
        let enumerator = try XCTUnwrap(FileManager.default.enumerator(at: directory, includingPropertiesForKeys: nil))
        return enumerator.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
    }

    func testNoNetworkAPIsInSources() throws {
        let forbidden = ["URLSession", "URLRequest", "import Network", "NWConnection", "NWBrowser", "CFSocket",
                         "CFStream", "NSStream", "socket(", "CLGeocoder", "import MapKit"]
        let files = try swiftFiles(in: Self.sourcesRoot)
        XCTAssertFalse(files.isEmpty)
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            for token in forbidden {
                XCTAssertFalse(text.contains(token), "\(file.lastPathComponent) uses \(token)")
            }
        }
    }

    func testSchedulerCoreIsPure() throws {
        let forbidden = ["import AppKit", "import SwiftUI", "import CoreLocation", "Date()", "Date.now", ".now()",
                         "TimeZone.current", "Calendar.current", "Locale.current", "FileManager", "UserDefaults"]
        for file in try swiftFiles(in: Self.sourcesRoot.appendingPathComponent("SchedulerCore")) {
            let text = try String(contentsOf: file, encoding: .utf8)
            for token in forbidden {
                XCTAssertFalse(text.contains(token), "\(file.lastPathComponent) uses \(token)")
            }
        }
    }
}
