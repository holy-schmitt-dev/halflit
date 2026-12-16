import AppKit
import HalflitHooks
import SwiftUI

/// The menu bar glyphs of docs/design/Marks.dc.html, drawn on a 16 pt grid.
enum MenuBarMark: String, CaseIterable, Sendable {
    case light, dark, paused, held

    /// Paused wins over held, as in the existing glyph logic; otherwise the appearance picks the half.
    init(_ glyph: MenuGlyph) {
        if glyph.badge == "pause.fill" {
            self = .paused
        } else if glyph.badge == "hand.raised.fill" {
            self = .held
        } else {
            self = glyph.symbol == "moon" ? .dark : .light
        }
    }

    /// Draws the glyph in black; as a template image the menu bar tints it.
    func draw(in context: CGContext, size: CGFloat) {
        let scale = size / 16
        context.saveGState()
        context.scaleBy(x: scale, y: scale)
        // Flip to the SVG's top-left origin.
        context.translateBy(x: 0, y: 16)
        context.scaleBy(x: 1, y: -1)
        context.setStrokeColor(NSColor.black.cgColor)
        context.setFillColor(NSColor.black.cgColor)
        context.setLineWidth(1.5)
        context.strokeEllipse(in: CGRect(x: 8 - 6.6, y: 8 - 6.6, width: 13.2, height: 13.2))
        switch self {
        case .light:
            // M8 1.4a6.6 6.6 0 0 1 0 13.2z : the right half.
            context.move(to: CGPoint(x: 8, y: 1.4))
            context.addArc(center: CGPoint(x: 8, y: 8), radius: 6.6, startAngle: -.pi / 2, endAngle: .pi / 2, clockwise: false)
            context.closePath()
            context.fillPath()
        case .dark:
            // M8 1.4a6.6 6.6 0 0 0 0 13.2z : the left half.
            context.move(to: CGPoint(x: 8, y: 1.4))
            context.addArc(center: CGPoint(x: 8, y: 8), radius: 6.6, startAngle: -.pi / 2, endAngle: .pi / 2, clockwise: true)
            context.closePath()
            context.fillPath()
        case .paused:
            context.fill(CGRect(x: 5.4, y: 5, width: 1.8, height: 6))
            context.fill(CGRect(x: 8.8, y: 5, width: 1.8, height: 6))
        case .held:
            context.fillEllipse(in: CGRect(x: 8 - 2.8, y: 8 - 2.8, width: 5.6, height: 5.6))
        }
        context.restoreGState()
    }

    func image(size: CGFloat = 18) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            self.draw(in: context, size: rect.width)
            return true
        }
        image.isTemplate = true
        return image
    }
}

/// The menu bar item's glyph. Changes crossfade unless Reduce Motion is on.
struct EdgeMenuBarGlyph: View {
    let glyph: MenuGlyph
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let mark = MenuBarMark(glyph)
        Image(nsImage: mark.image())
            .contentTransition(reduceMotion ? .identity : .opacity)
            .animation(Edge.motion(reduceMotion: reduceMotion), value: mark)
            .accessibilityLabel(glyph.accessibilityLabel)
    }
}
