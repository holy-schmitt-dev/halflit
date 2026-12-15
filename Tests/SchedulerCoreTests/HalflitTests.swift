import XCTest
@testable import SchedulerCore

final class HalflitTests: XCTestCase {
    func testVersionIsSemantic() {
        let parts = Halflit.version.split(separator: ".")
        XCTAssertEqual(parts.count, 3)
        XCTAssertTrue(parts.allSatisfy { Int($0) != nil })
    }
}
