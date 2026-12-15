import SchedulerCore
import SwiftUI

// Liquid Glass through system APIs only (docs/DESIGN.md): system materials for surfaces and glassEffect
// for chips and controls. No blur is drawn here and no glass opacity is set, so the system's Liquid
// Glass setting applies. With Reduce Transparency or Increase Contrast on, every surface becomes a
// solid tint over an opaque base.

/// The three surface tiers.
enum GlassTier: Sendable {
    /// Popover chrome and sidebars.
    case mist
    /// Lists and schedule rows.
    case pane
    /// Status cards.
    case ink

    var material: Material {
        switch self {
        case .mist: .ultraThinMaterial
        case .pane: .thinMaterial
        case .ink: .regularMaterial
        }
    }
}

/// True when surfaces must be solid.
struct SolidSurfaces {
    let reduceTransparency: Bool
    let contrast: ColorSchemeContrast

    var isOn: Bool { reduceTransparency || contrast == .increased }
}

/// A tiered surface: material, a low tint from the sky and a 1 pt hairline edge.
struct GlassSurface: ViewModifier {
    let tier: GlassTier
    let radius: CGFloat
    let tint: SRGBColor?

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let solid = SolidSurfaces(reduceTransparency: reduceTransparency, contrast: contrast).isOn
        content
            .background {
                if solid {
                    shape.fill(Theme.color(Palette.current(scheme).solidSurface(tint: tint)))
                } else {
                    shape.fill(tier.material)
                        .overlay { if let tint { shape.fill(Theme.color(tint).opacity(Theme.tintStrength)) } }
                }
            }
            .overlay {
                shape.strokeBorder(solid ? AnyShapeStyle(Theme.secondaryInk) : AnyShapeStyle(.separator), lineWidth: 1)
            }
            .foregroundStyle(solid ? AnyShapeStyle(Theme.ink) : AnyShapeStyle(.primary))
    }
}

/// A small glass control that the sky shows through (rule chips, the now marker's label).
struct SkyGlass<S: Shape>: ViewModifier {
    let sky: SRGBColor
    let shape: S
    var interactive = false

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let ink = Theme.color(Sky.ink(on: sky))
        if SolidSurfaces(reduceTransparency: reduceTransparency, contrast: contrast).isOn {
            content
                .foregroundStyle(ink)
                .background(shape.fill(Theme.color(sky)))
                .overlay(shape.stroke(ink, lineWidth: contrast == .increased ? 2 : 1))
        } else {
            content
                .foregroundStyle(ink)
                .glassEffect(.regular.tint(Theme.color(sky)).interactive(interactive), in: shape)
                // Full-strength ink, so the chip's edge reaches 3:1 against the sky.
                .overlay(shape.stroke(ink, lineWidth: 1))
        }
    }
}

extension View {
    func glassSurface(_ tier: GlassTier, radius: CGFloat = Theme.Radius.pane, tint: SRGBColor? = nil) -> some View {
        modifier(GlassSurface(tier: tier, radius: radius, tint: tint))
    }

    func skyGlass(_ sky: SRGBColor, in shape: some Shape, interactive: Bool = false) -> some View {
        modifier(SkyGlass(sky: sky, shape: shape, interactive: interactive))
    }

    /// A visible focus ring in the accent color, for controls drawn by Halflit.
    func focusRing(_ focused: Bool, radius: CGFloat = Theme.Radius.control) -> some View {
        overlay {
            if focused {
                RoundedRectangle(cornerRadius: radius + 3, style: .continuous)
                    .strokeBorder(Theme.accent, lineWidth: 2.5)
                    .padding(-3)
            }
        }
    }
}
