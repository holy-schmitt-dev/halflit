import AppKit
import SchedulerCore
import SwiftUI

// Design tokens from docs/DESIGN.md. Colors are plain sRGB values so a test can check their contrast;
// views reach them through `Theme` and never write a color literal of their own.

/// The colors for one appearance.
struct Palette: Hashable, Sendable {
    /// The opaque base under solid surfaces (Reduce Transparency or Increase Contrast).
    var base: SRGBColor
    var ink: SRGBColor
    var secondaryInk: SRGBColor
    /// Focus rings and switches. Used as text too, so it is held to 4.5:1.
    var accent: SRGBColor

    static let light = Palette(
        base: SRGBColor(red: 0.96, green: 0.96, blue: 0.97),
        ink: SRGBColor(red: 0.08, green: 0.08, blue: 0.10),
        secondaryInk: SRGBColor(red: 0.32, green: 0.32, blue: 0.36),
        accent: SRGBColor(red: 0.00, green: 0.32, blue: 0.68)
    )

    static let dark = Palette(
        base: SRGBColor(red: 0.11, green: 0.11, blue: 0.13),
        ink: SRGBColor(red: 0.95, green: 0.95, blue: 0.97),
        secondaryInk: SRGBColor(red: 0.68, green: 0.68, blue: 0.72),
        accent: SRGBColor(red: 0.45, green: 0.70, blue: 1.00)
    )

    static func current(_ scheme: ColorScheme) -> Palette { scheme == .dark ? .dark : .light }

    /// The opaque fill of a solid surface: the base with the sky's tint mixed in.
    func solidSurface(tint: SRGBColor?) -> SRGBColor {
        tint.map { base.mixed(with: $0, Theme.tintStrength) } ?? base
    }
}

enum Theme {
    // MARK: Spacing (a 4 pt scale; views use these instead of their own numbers)

    enum Space {
        static let xxs: CGFloat = 2
        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let m: CGFloat = 12
        static let l: CGFloat = 16
        static let xl: CGFloat = 20
    }

    /// The popover's width, close to the system's own menu bar popovers.
    static let popoverWidth: CGFloat = 320

    // MARK: Radii (continuous corners)

    enum Radius {
        static let window: CGFloat = 22
        static let pane: CGFloat = 18
        static let row: CGFloat = 14
        static let control: CGFloat = 10
        static let sheet: CGFloat = 24
    }

    // MARK: Colors that follow the Mac's appearance

    static let base = dynamic(\.base)
    static let ink = dynamic(\.ink)
    static let secondaryInk = dynamic(\.secondaryInk)
    static let accent = dynamic(\.accent)

    /// How strongly a surface's tint shows over its material. The material itself keeps the system's
    /// opacity, so the Liquid Glass setting, Reduce Transparency and Increase Contrast still apply.
    static let tintStrength = 0.14

    static func color(_ rgb: SRGBColor) -> Color {
        Color(.sRGB, red: rgb.red, green: rgb.green, blue: rgb.blue)
    }

    private static func dynamic(_ key: KeyPath<Palette, SRGBColor>) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let rgb = isDark(appearance) ? Palette.dark[keyPath: key] : Palette.light[keyPath: key]
            return NSColor(srgbRed: rgb.red, green: rgb.green, blue: rgb.blue, alpha: 1)
        })
    }

    private static func isDark(_ appearance: NSAppearance) -> Bool {
        let match = appearance.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua,
                                                .accessibilityHighContrastDarkAqua])
        return match == .darkAqua || match == .accessibilityHighContrastDarkAqua
    }

    // MARK: Type

    /// SF Pro Rounded, heavy, for the one loud line.
    static let headline = Font.system(.title2, design: .rounded, weight: .heavy)
    static let title = Font.system(.title3, design: .rounded, weight: .bold)
    /// Pane titles, rule names and the popover's "Dark now" line.
    static let label = Font.system(size: 13, weight: .semibold, design: .rounded)
    static let body = Font.system(size: 13)
    static let caption = Font.system(size: 11)
    /// Labels on glass chips over the sky.
    static let chip = Font.system(size: 11, weight: .semibold, design: .rounded)

    // MARK: Motion

    /// State changes: 0.82 s on timingCurve(0.22, 0.8, 0.2, 1). Nil with Reduce Motion, so the change
    /// happens at once. SwiftUI retargets a running animation when the state changes again, so it is
    /// interruptible, and nothing here repeats.
    static func motion(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .timingCurve(0.22, 0.8, 0.2, 1, duration: 0.82)
    }

    /// The popover is opened often, so it barely animates: a short fade, or nothing with Reduce Motion.
    static func quietMotion(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .easeOut(duration: 0.15)
    }
}

/// Secondary text: the system's vibrant secondary style over glass, or the tested token on solid surfaces.
struct QuietText: ViewModifier {
    var font = Theme.body
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let solid = reduceTransparency || contrast == .increased
        content
            .font(font)
            .foregroundStyle(solid ? AnyShapeStyle(Theme.secondaryInk) : AnyShapeStyle(.secondary))
    }
}

extension View {
    func quietText(_ font: Font = Theme.body) -> some View { modifier(QuietText(font: font)) }
}
