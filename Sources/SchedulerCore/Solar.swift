import Foundation

/// A sun event a rule can be anchored to.
public enum SolarEvent: String, Codable, CaseIterable, Sendable {
    case civilDawn, sunrise, sunset, civilDusk

    /// Zenith angle of the sun's center at the event: 90.833 degrees (refraction plus solar radius)
    /// for sunrise and sunset, 96 degrees for civil twilight.
    var zenith: Double {
        switch self {
        case .sunrise, .sunset: 90.833
        case .civilDawn, .civilDusk: 96
        }
    }

    var isMorning: Bool { self == .civilDawn || self == .sunrise }
}

/// When an event happens on a given day, or why it does not.
public enum SolarEventTime: Hashable, Sendable {
    case at(Date)
    /// The sun stays above the event's threshold all day (polar day, or civil twilight all night).
    case sunAlwaysAbove
    /// The sun stays below the event's threshold all day (polar night).
    case sunAlwaysBelow

    public var date: Date? {
        if case .at(let d) = self { return d }
        return nil
    }
}

/// Sun events for one local calendar day. Each event belongs to the solar day around that date's
/// local noon, so a sunset just after midnight (Reykjavik in June) is reported on the day it ends.
public struct SolarDay: Hashable, Sendable {
    public let date: LocalDate
    public let solarNoon: Date
    public let civilDawn: SolarEventTime
    public let sunrise: SolarEventTime
    public let sunset: SolarEventTime
    public let civilDusk: SolarEventTime

    public func time(of event: SolarEvent) -> SolarEventTime {
        switch event {
        case .civilDawn: civilDawn
        case .sunrise: sunrise
        case .sunset: sunset
        case .civilDusk: civilDusk
        }
    }
}

/// Offline implementation of the NOAA Solar Calculator equations (based on Meeus, "Astronomical Algorithms").
public enum Solar {
    public static func day(_ date: LocalDate, at coordinate: Coordinate, in timeZone: TimeZone) -> SolarDay {
        let localNoon = julianDay(ZoneMath.instant(date, LocalTime(hour: 12, minute: 0), in: timeZone))
        let noon = transit(near: localNoon, longitude: coordinate.longitude)
        func event(_ e: SolarEvent) -> SolarEventTime {
            eventTime(e, transit: noon, coordinate: coordinate)
        }
        return SolarDay(
            date: date,
            solarNoon: instant(julianDay: noon),
            civilDawn: event(.civilDawn),
            sunrise: event(.sunrise),
            sunset: event(.sunset),
            civilDusk: event(.civilDusk)
        )
    }

    /// Geometric elevation of the sun's center above the horizon in degrees (no refraction correction),
    /// from -90 to 90.
    public static func elevation(at instant: Date, coordinate: Coordinate) -> Double {
        let jd = julianDay(instant)
        let sun = position(julianDay: jd)
        let minutesUTC = (jd + 0.5 - (jd + 0.5).rounded(.down)) * 1440
        let trueSolarMinutes = minutesUTC + sun.equationOfTime + 4 * coordinate.longitude
        let hourAngle = radians(trueSolarMinutes / 4 - 180)
        let lat = radians(clampedLatitude(coordinate.latitude))
        let cosZenith = sin(lat) * sin(sun.declination) + cos(lat) * cos(sun.declination) * cos(hourAngle)
        return 90 - degrees(acos(min(1, max(-1, cosZenith))))
    }

    // MARK: - NOAA equations

    struct SunPosition {
        /// Radians.
        let declination: Double
        /// Minutes.
        let equationOfTime: Double
    }

    static func position(julianDay jd: Double) -> SunPosition {
        let t = (jd - 2_451_545.0) / 36_525.0
        let meanLongitude = (280.46646 + t * (36_000.76983 + t * 0.0003032)).truncatingRemainder(dividingBy: 360)
        let meanAnomaly = radians(357.52911 + t * (35_999.05029 - 0.0001537 * t))
        let eccentricity = 0.016708634 - t * (0.000042037 + 0.0000001267 * t)
        let center = sin(meanAnomaly) * (1.914602 - t * (0.004817 + 0.000014 * t))
            + sin(2 * meanAnomaly) * (0.019993 - 0.000101 * t)
            + sin(3 * meanAnomaly) * 0.000289
        let omega = radians(125.04 - 1934.136 * t)
        let apparentLongitude = radians(meanLongitude + center - 0.00569 - 0.00478 * sin(omega))
        let meanObliquity = 23 + (26 + (21.448 - t * (46.815 + t * (0.00059 - t * 0.001813))) / 60) / 60
        let obliquity = radians(meanObliquity + 0.00256 * cos(omega))
        let declination = asin(sin(obliquity) * sin(apparentLongitude))
        let y = pow(tan(obliquity / 2), 2)
        let l0 = radians(meanLongitude)
        let e = eccentricity, m = meanAnomaly
        let equationOfTime = 4 * degrees(
            y * sin(2 * l0) - 2 * e * sin(m) + 4 * e * y * sin(m) * cos(2 * l0)
                - 0.5 * y * y * sin(4 * l0) - 1.25 * e * e * sin(2 * m)
        )
        return SunPosition(declination: declination, equationOfTime: equationOfTime)
    }

    /// Julian day of the solar transit (solar noon) closest to `reference`.
    static func transit(near reference: Double, longitude: Double) -> Double {
        var noon = reference
        for _ in 0..<3 {
            let utcMidnight = (noon - 0.5).rounded(.down) + 0.5
            var candidate = utcMidnight + (720 - 4 * longitude - position(julianDay: noon).equationOfTime) / 1440
            while candidate - reference > 0.5 { candidate -= 1 }
            while candidate - reference < -0.5 { candidate += 1 }
            noon = candidate
        }
        return noon
    }

    /// Polar status is decided from the sun at transit so the morning and evening events always agree;
    /// the time itself is then refined with the sun's position at the event.
    static func eventTime(_ event: SolarEvent, transit: Double, coordinate: Coordinate) -> SolarEventTime {
        let lat = radians(clampedLatitude(coordinate.latitude))
        func cosHourAngle(_ jd: Double) -> Double {
            let d = position(julianDay: jd).declination
            return cos(radians(event.zenith)) / (cos(lat) * cos(d)) - tan(lat) * tan(d)
        }
        let atNoon = cosHourAngle(transit)
        guard atNoon.isFinite else { return .sunAlwaysBelow }
        if atNoon > 1 { return .sunAlwaysBelow }
        if atNoon < -1 { return .sunAlwaysAbove }

        let sign: Double = event.isMorning ? -1 : 1
        // Solar noon with the equation of time removed, so it can be re-applied at the event's instant.
        let meanNoon = transit + position(julianDay: transit).equationOfTime / 1440
        var jd = transit + sign * degrees(acos(atNoon)) * 4 / 1440
        for _ in 0..<3 {
            let hourAngle = degrees(acos(min(1, max(-1, cosHourAngle(jd)))))
            jd = meanNoon - position(julianDay: jd).equationOfTime / 1440 + sign * hourAngle * 4 / 1440
        }
        return .at(instant(julianDay: jd))
    }

    // MARK: - Helpers

    static func julianDay(_ date: Date) -> Double { date.timeIntervalSince1970 / 86_400 + 2_440_587.5 }
    static func instant(julianDay jd: Double) -> Date { Date(timeIntervalSince1970: (jd - 2_440_587.5) * 86_400) }
    /// Keeps the hour-angle formula finite at the poles.
    static func clampedLatitude(_ lat: Double) -> Double { min(89.99, max(-89.99, lat)) }
    static func radians(_ deg: Double) -> Double { deg * .pi / 180 }
    static func degrees(_ rad: Double) -> Double { rad * 180 / .pi }
}
