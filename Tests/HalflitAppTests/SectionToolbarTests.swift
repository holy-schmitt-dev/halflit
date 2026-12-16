import AppKit
import SwiftUI
import XCTest
@testable import HalflitApp

/// The Schedule window's native toolbar tabs.
@MainActor final class SectionToolbarTests: XCTestCase {
    func testSectionsAreInOrderWithDistinctSymbols() {
        let sections = ScheduleWindow.Section.allCases
        XCTAssertEqual(sections.map(\.rawValue), ["Schedule", "Looks", "Hold", "Settings"])
        XCTAssertEqual(Set(sections.map(\.symbol)).count, sections.count)
        for section in sections {
            XCTAssertNotNil(NSImage(systemSymbolName: section.symbol, accessibilityDescription: section.rawValue),
                            "\(section.rawValue) needs an SF Symbol")
            XCTAssertEqual(ScheduleWindow.Section(toolbarID: section.toolbarID), section)
        }
        XCTAssertNil(ScheduleWindow.Section(toolbarID: NSToolbarItem.Identifier("other")))
    }

    func testWindowGetsPreferenceToolbarWithSelectableSections() throws {
        let directory = try makeTempDirectory()
        let now = chicagoTime(2026, 12, 15, 20, 0)
        let model = AppModel(store: ConfigStore(directory: directory, now: { now }), makeApplier: { _, _ in FakeApplier() },
                             makeSignals: { _ in FakeSignals() }, wake: FakeWake(), fixer: FakeFixer(),
                             loginService: FakeLoginService(), activation: FakeActivation(), now: { now }, timeZone: { chicago })
        model.start(workspace: NotificationCenter(), local: NotificationCenter())
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 520),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.contentView = NSHostingView(rootView: ScheduleWindow(model: model, section: .hold))
        window.orderFrontRegardless()
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        defer { window.orderOut(nil) }
        let toolbar = try XCTUnwrap(window.toolbar)
        XCTAssertEqual(window.toolbarStyle, .preference)
        XCTAssertEqual(toolbar.displayMode, .iconAndLabel)
        let ids = ScheduleWindow.Section.allCases.map(\.toolbarID)
        XCTAssertEqual(toolbar.items.map(\.itemIdentifier).filter(ids.contains), ids)
        XCTAssertEqual(toolbar.selectedItemIdentifier, ScheduleWindow.Section.hold.toolbarID)
        XCTAssertEqual(window.title, "Hold")
        for item in toolbar.items where ids.contains(item.itemIdentifier) {
            XCTAssertNotNil(item.image)
            XCTAssertFalse(item.label.isEmpty)
        }
        XCTAssertGreaterThanOrEqual(window.contentView?.bounds.width ?? 0, 720)
    }
}

