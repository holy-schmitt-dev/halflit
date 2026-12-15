import SchedulerCore
import XCTest
@testable import HalflitApp

/// WCAG checks for the design tokens (docs/DESIGN.md "Accessibility"): text and accent 4.5:1 in light and
/// dark on every solid surface Halflit draws, chip ink 4.5:1 and chip strokes 3:1 on every sky color.
final class ThemeContrastTests: XCTestCase {
    static let palettes: [(String, Palette)] = [("light", .light), ("dark", .dark)]

    /// The solid surfaces: the plain base and the base tinted with each sky key.
    static func surfaces(_ palette: Palette) -> [(String, SRGBColor)] {
        [("base", palette.base)] + SkyPhase.allCases.map { ("base+\($0.rawValue)", palette.solidSurface(tint: Sky.color(of: $0))) }
    }

    func testTextAndAccentPassAAOnEverySolidSurface() {
        var report: [String] = []
        for (name, palette) in Self.palettes {
            for (surfaceName, surface) in Self.surfaces(palette) {
                for (token, color) in [("ink", palette.ink), ("secondaryInk", palette.secondaryInk), ("accent", palette.accent)] {
                    let ratio = color.contrastRatio(with: surface)
                    report.append("\(name) \(token) on \(surfaceName): \(String(format: "%.2f", ratio))")
                    XCTAssertGreaterThanOrEqual(ratio, 4.5, "\(name) \(token) on \(surfaceName)")
                }
            }
        }
        print("Contrast (text tokens):\n" + report.joined(separator: "\n"))
    }

    func testChipInkAndStrokesOnEverySkyKey() {
        var report: [String] = []
        for phase in SkyPhase.allCases {
            let sky = Sky.color(of: phase)
            let ratio = Sky.ink(on: sky).contrastRatio(with: sky)
            report.append("chip ink on \(phase.rawValue): \(String(format: "%.2f", ratio))")
            XCTAssertGreaterThanOrEqual(ratio, 4.5, "chip text on \(phase.rawValue)")
            XCTAssertGreaterThanOrEqual(ratio, 3, "chip stroke on \(phase.rawValue)")
        }
        print("Contrast (chips):\n" + report.joined(separator: "\n"))
    }

    func testFocusRingReachesThreeToOne() {
        for (name, palette) in Self.palettes {
            for (surfaceName, surface) in Self.surfaces(palette) {
                XCTAssertGreaterThanOrEqual(palette.accent.contrastRatio(with: surface), 3, "\(name) focus ring on \(surfaceName)")
            }
        }
    }

    func testMotionHonorsReduceMotion() {
        XCTAssertNil(Theme.motion(reduceMotion: true))
        XCTAssertNil(Theme.quietMotion(reduceMotion: true))
        XCTAssertNotNil(Theme.motion(reduceMotion: false))
    }

    func testSolidSurfacesTurnOnForReduceTransparencyOrIncreaseContrast() {
        XCTAssertFalse(SolidSurfaces(reduceTransparency: false, contrast: .standard).isOn)
        XCTAssertTrue(SolidSurfaces(reduceTransparency: true, contrast: .standard).isOn)
        XCTAssertTrue(SolidSurfaces(reduceTransparency: false, contrast: .increased).isOn)
    }

    func testRadiiMatchTheDesign() {
        XCTAssertEqual([Theme.Radius.window, Theme.Radius.pane, Theme.Radius.row, Theme.Radius.control, Theme.Radius.sheet],
                       [22, 18, 14, 10, 24])
    }
}
