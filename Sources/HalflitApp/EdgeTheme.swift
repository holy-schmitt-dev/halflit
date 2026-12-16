import AppKit
import SchedulerCore
import SwiftUI

// Tokens for the "edge is the control" design (docs/DESIGN.md). Plain sRGB values, so a test can check
// their contrast. Views reach them through `Edge` and never write a color literal of their own.

/// The appearance-dependent colors of one appearance.
struct EdgePalette: Hashable, Sendable {
    var background: SRGBColor
    var text: SRGBColor
    var secondaryText: SRGBColor
    var divider: SRGBColor

    static let light = EdgePalette(background: .hex(0xF5F6FA), text: .hex(0x11141B),
                                   secondaryText: .hex(0x4C5364), divider: .hex(0xD5D9E4))
    static let dark = EdgePalette(background: .hex(0x0D1019), text: .hex(0xF1F3FA),
                                  secondaryText: .hex(0xA3ABC0), divider: .hex(0x2A3042))

    static func current(_ scheme: ColorScheme) -> EdgePalette { scheme == .dark ? .dark : .light }
}

extension SRGBColor {
    /// A color from a 0xRRGGBB value.
    static func hex(_ value: UInt32) -> SRGBColor {
        SRGBColor(red: Double((value >> 16) & 0xFF) / 255, green: Double((value >> 8) & 0xFF) / 255,
                  blue: Double(value & 0xFF) / 255)
    }
}

@MainActor enum Edge {
    // MARK: Colors

    static let sunRGB = SRGBColor.hex(0xFFC83A)
    static let nightRGB = SRGBColor.hex(0x151A30)
    /// The day field on a dark window, and in the popover's extra states.
    static let nightFieldRGB = SRGBColor.hex(0x1C2342)
    static let curveOverNightRGB = SRGBColor.hex(0x7E89B8)
    static let curveOverSunRGB = SRGBColor.hex(0x11141B)
    static let fieldLabelRGB = SRGBColor.hex(0xE9ECF8)
    static let handleRGB = SRGBColor.hex(0xFFFFFF)
    static let handleOutlineRGB = SRGBColor.hex(0x11141B)
    /// The darker stripe of the held band.
    static let heldStripeRGB = SRGBColor.hex(0xB98500)
    static let focusRGB = SRGBColor.hex(0x4C7DFF)

    static let sun = Theme.color(sunRGB)
    static let night = Theme.color(nightRGB)
    static let nightField = Theme.color(nightFieldRGB)
    static let curveOverNight = Theme.color(curveOverNightRGB)
    static let curveOverSun = Theme.color(curveOverSunRGB)
    static let fieldLabel = Theme.color(fieldLabelRGB)
    static let handle = Theme.color(handleRGB)
    static let handleOutline = Theme.color(handleOutlineRGB)
    /// The grip of a rule that is not selected, in the window.
    static let handleResting = Theme.color(.hex(0xC3CAE0))
    static let heldStripe = Theme.color(heldStripeRGB)
    /// The softer stripe of the example in the Hold section.
    static let holdExampleStripe = Theme.color(.hex(0xE5AC1C))
    static let focus = Theme.color(focusRGB)

    /// The drawing shown until a look has a wallpaper: sky, sun or moon, and three ranges, far to near.
    static func landscape(_ appearance: Appearance) -> [Color] {
        let values: [UInt32] = appearance == .light ? [0xDCE9FF, 0xFFFFFF, 0xA9C1EE, 0x6E90D0, 0x3D5FA6]
            : [0x0B0E1C, 0xE6EAF8, 0x28315A, 0x1D2547, 0x131934]
        return values.map { Theme.color(.hex($0)) }
    }

    static let background = dynamic(\.background)
    static let text = dynamic(\.text)
    static let secondaryText = dynamic(\.secondaryText)
    static let divider = dynamic(\.divider)

    /// With Increase Contrast, secondary text and dividers move toward the text color.
    static func secondaryText(contrast: ColorSchemeContrast, scheme: ColorScheme) -> Color {
        contrast == .increased ? text : secondaryText
    }

    static func divider(contrast: ColorSchemeContrast, scheme: ColorScheme) -> Color {
        guard contrast == .increased else { return divider }
        let p = EdgePalette.current(scheme)
        return Theme.color(p.divider.mixed(with: p.text, 0.5))
    }

    /// Links, the current section and outlines of filled discs: sun on a dark background. Sun is too
    /// light to read on the light one, so there it is the text color.
    static func accentRGB(_ scheme: ColorScheme) -> SRGBColor { scheme == .dark ? sunRGB : EdgePalette.light.text }

    private static func dynamic(_ key: KeyPath<EdgePalette, SRGBColor>) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let match = appearance.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua,
                                                    .accessibilityHighContrastDarkAqua])
            let dark = match == .darkAqua || match == .accessibilityHighContrastDarkAqua
            let rgb = (dark ? EdgePalette.dark : EdgePalette.light)[keyPath: key]
            return NSColor(srgbRed: rgb.red, green: rgb.green, blue: rgb.blue, alpha: 1)
        })
    }

    // MARK: Radii

    enum Radius {
        static let popover: CGFloat = 26
        static let editorCard: CGFloat = 24
        static let wallpaper: CGFloat = 20
        /// Phase button hit areas.
        static let phase: CGFloat = 16
    }

    /// The smallest hit target.
    static let minHit: CGFloat = 44
    static let popoverWidth: CGFloat = 360

    // MARK: Type

    /// Space Grotesk SemiBold. `tracking` is in em.
    static func display(_ size: CGFloat, tracking: CGFloat = -0.05) -> Font { AppFonts.display(size) }

    static func displayTracking(_ size: CGFloat, em: CGFloat = -0.05) -> CGFloat { size * em }

    /// Tracking for large display numerals such as the countdown and the editor's time. The display face uses
    /// tabular figures, and at the -0.05 em used for words the feet of two "1"s touch, so numerals get -0.015 em.
    static func numeralTracking(_ size: CGFloat) -> CGFloat { size * -0.015 }

    /// Geist.
    static func body(_ size: CGFloat = 14, _ weight: Font.Weight = .regular) -> Font { AppFonts.text(size, weight) }

    static let popoverCountdown: CGFloat = 76
    static let windowCountdown: CGFloat = 88
    static let windowTitle: CGFloat = 64
    static let sectionTitle: CGFloat = 24
    static let ruleName: CGFloat = 20
    static let windowBody: CGFloat = 15
    static let popoverBody: CGFloat = 14

    // MARK: Motion

    /// Color changes: 0.5 s on cubic-bezier(0.22, 0.8, 0.2, 1). Nil with Reduce Motion, so changes
    /// happen at once.
    static func motion(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .timingCurve(0.22, 0.8, 0.2, 1, duration: 0.5)
    }
}

/// The colors that depend on the appearance and on Increase Contrast.
@MainActor struct EdgeColors {
    let secondary: Color
    let divider: Color
    let accent: Color
}

extension EnvironmentValues {
    @MainActor var edgeColors: EdgeColors {
        EdgeColors(secondary: Edge.secondaryText(contrast: colorSchemeContrast, scheme: colorScheme),
                   divider: Edge.divider(contrast: colorSchemeContrast, scheme: colorScheme),
                   accent: Theme.color(Edge.accentRGB(colorScheme)))
    }
}

extension EnvironmentValues {
    /// The focus ring's color when the usual one would not stand out, as on the sun half of Looks.
    @Entry var edgeFocusColor: Color?
}

/// A visible focus ring in the design's focus color, for controls drawn by Halflit.
struct EdgeFocusRing: ViewModifier {
    let focused: Bool
    var radius: CGFloat = 8
    @Environment(\.edgeFocusColor) private var color

    func body(content: Content) -> some View {
        content.overlay {
            if focused, FocusInput.shared.keyboard {
                RoundedRectangle(cornerRadius: radius + 3, style: .continuous)
                    .strokeBorder(color ?? Edge.focus, lineWidth: 3)
                    .padding(-3)
            }
        }
    }
}

extension View {
    func edgeFocusRing(_ focused: Bool, radius: CGFloat = 8) -> some View {
        modifier(EdgeFocusRing(focused: focused, radius: radius))
    }
}

/// A keyboard-only focus ring for buttons whose style does not draw one itself.
struct KeyboardFocusRing: ViewModifier {
    var radius: CGFloat = 8
    @Environment(\.isFocused) private var focused

    func body(content: Content) -> some View {
        content
            .focusEffectDisabled()
            .edgeFocusRing(focused, radius: radius)
    }
}
