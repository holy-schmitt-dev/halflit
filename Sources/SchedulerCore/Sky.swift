import Foundation

/// An sRGB color with components from 0 to 1, plus the WCAG 2.x luminance and contrast math.
public struct SRGBColor: Hashable, Sendable {
    public var red: Double
    public var green: Double
    public var blue: Double

    public init(red: Double, green: Double, blue: Double) {
        self.red = min(1, max(0, red))
        self.green = min(1, max(0, green))
        self.blue = min(1, max(0, blue))
    }

    public static let black = SRGBColor(red: 0, green: 0, blue: 0)
    public static let white = SRGBColor(red: 1, green: 1, blue: 1)

    /// WCAG 2.x relative luminance, 0 (black) to 1 (white).
    public var relativeLuminance: Double {
        func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// WCAG 2.x contrast ratio, 1 to 21.
    public func contrastRatio(with other: SRGBColor) -> Double {
        let a = relativeLuminance, b = other.relativeLuminance
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    /// Straight interpolation; `t` is clamped to 0...1.
    public func mixed(with other: SRGBColor, _ t: Double) -> SRGBColor {
        let t = min(1, max(0, t))
        return SRGBColor(red: red + (other.red - red) * t, green: green + (other.green - green) * t,
                        blue: blue + (other.blue - blue) * t)
    }
}

/// The five sky moods the Day Strip shows (docs/DESIGN.md "Sky palette keys").
public enum SkyPhase: String, CaseIterable, Sendable {
    case dawn, day, golden, dusk, night
}

/// One point of the Day Strip: where it sits in the local day and the sky there.
public struct SkySample: Hashable, Sendable {
    /// 0 at local midnight, 1 at the next local midnight.
    public let fraction: Double
    public let instant: Date
    /// Geometric solar elevation in degrees.
    public let elevation: Double
    public let phase: SkyPhase
    public let color: SRGBColor
}

/// Maps solar elevation to sky colors. Colors come from the sun's elevation, never from the clock, so
/// polar day stays pale all day and polar night stays dark.
public enum Sky {
    /// The palette. Each key is the color at the center of its phase.
    public static func color(of phase: SkyPhase) -> SRGBColor {
        switch phase {
        case .night: SRGBColor(red: 0.04, green: 0.06, blue: 0.17)
        case .dawn: SRGBColor(red: 0.40, green: 0.42, blue: 0.72)
        case .golden: SRGBColor(red: 0.98, green: 0.67, blue: 0.36)
        case .day: SRGBColor(red: 0.64, green: 0.81, blue: 0.97)
        case .dusk: SRGBColor(red: 0.38, green: 0.24, blue: 0.55)
        }
    }

    /// Elevations (degrees) where each band is at full strength. Between them colors blend linearly.
    static let nightBelow = -12.0
    static let twilightCenter = -7.0
    static let goldenCenter = 1.0
    static let dayAbove = 9.0

    /// The phase for an elevation. `rising` tells dawn from dusk (true before solar noon).
    /// Night below -10 degrees, dawn or dusk to -3, golden to 5, day above.
    public static func phase(elevation: Double, rising: Bool) -> SkyPhase {
        switch elevation {
        case ..<(-10): .night
        case ..<(-3): rising ? .dawn : .dusk
        case ..<5: .golden
        default: .day
        }
    }

    /// The sky color at an elevation, blended between neighboring palette keys.
    public static func color(elevation: Double, rising: Bool) -> SRGBColor {
        let twilight = color(of: rising ? .dawn : .dusk)
        let anchors: [(Double, SRGBColor)] = [
            (nightBelow, color(of: .night)),
            (twilightCenter, twilight),
            (goldenCenter, color(of: .golden)),
            (dayAbove, color(of: .day))
        ]
        guard elevation.isFinite, elevation > anchors[0].0 else { return anchors[0].1 }
        for (low, high) in zip(anchors, anchors.dropFirst()) where elevation <= high.0 {
            return low.1.mixed(with: high.1, (elevation - low.0) / (high.0 - low.0))
        }
        return anchors[anchors.count - 1].1
    }

    /// Black or white, whichever reads better on `background`. Either one reaches at least 4.58:1 on
    /// any color, so text and strokes drawn with it pass WCAG AA.
    public static func ink(on background: SRGBColor) -> SRGBColor {
        background.contrastRatio(with: .black) >= background.contrastRatio(with: .white) ? .black : .white
    }

    /// The sky across one local day at a location, sampled every `stepMinutes` from local midnight to
    /// the next local midnight (23 or 25 hours on clock-change days). Both ends are included.
    public static func samples(on date: LocalDate, at coordinate: Coordinate, in timeZone: TimeZone,
                               stepMinutes: Int = 15) -> [SkySample] {
        let start = ZoneMath.instant(date, LocalTime(hour: 0, minute: 0), in: timeZone)
        let end = ZoneMath.instant(date.adding(days: 1), LocalTime(hour: 0, minute: 0), in: timeZone)
        let length = end.timeIntervalSince(start)
        let step = Double(max(1, stepMinutes)) * 60
        var result: [SkySample] = []
        var offset = 0.0
        while true {
            let clamped = min(offset, length)
            result.append(sample(at: start.addingTimeInterval(clamped), fraction: clamped / length, coordinate: coordinate))
            if clamped >= length { break }
            offset += step
        }
        return result
    }

    /// The sky at one instant.
    public static func sample(at instant: Date, fraction: Double, coordinate: Coordinate) -> SkySample {
        let elevation = Solar.elevation(at: instant, coordinate: coordinate)
        let rising = Solar.elevation(at: instant.addingTimeInterval(60), coordinate: coordinate) >= elevation
        return SkySample(fraction: fraction, instant: instant, elevation: elevation,
                         phase: phase(elevation: elevation, rising: rising),
                         color: color(elevation: elevation, rising: rising))
    }
}
