import Foundation

/// A wall-clock time of day (hour 0 to 23, minute 0 to 59) with no date or time zone.
public struct LocalTime: Codable, Hashable, Comparable, Sendable {
    public var hour: Int
    public var minute: Int

    public init(hour: Int, minute: Int) {
        self.hour = hour
        self.minute = minute
    }

    public var isValid: Bool { (0...23).contains(hour) && (0...59).contains(minute) }
    public var minutesSinceMidnight: Int { hour * 60 + minute }

    public static func < (lhs: LocalTime, rhs: LocalTime) -> Bool {
        lhs.minutesSinceMidnight < rhs.minutesSinceMidnight
    }
}

/// A proleptic Gregorian calendar date with no time zone. Day arithmetic uses
/// Howard Hinnant's public-domain civil-date algorithms, so no `Calendar` is involved.
public struct LocalDate: Codable, Hashable, Comparable, Sendable {
    public var year: Int
    public var month: Int
    public var day: Int

    public init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    /// Days since 1970-01-01.
    public var dayNumber: Int {
        let y = month <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let mp = (month + 9) % 12
        let doy = (153 * mp + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + doe - 719_468
    }

    public init(dayNumber: Int) {
        let z = dayNumber + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let doe = z - era * 146_097
        let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146_096) / 365
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let m = mp < 10 ? mp + 3 : mp - 9
        self.init(year: yoe + era * 400 + (m <= 2 ? 1 : 0), month: m, day: doy - (153 * mp + 2) / 5 + 1)
    }

    /// The local calendar date of `instant` in `timeZone`.
    public init(_ instant: Date, in timeZone: TimeZone) {
        let local = instant.timeIntervalSince1970 + Double(timeZone.secondsFromGMT(for: instant))
        self.init(dayNumber: Int((local / 86_400).rounded(.down)))
    }

    public func adding(days: Int) -> LocalDate { LocalDate(dayNumber: dayNumber + days) }

    /// 1 = Sunday through 7 = Saturday (the same numbering as `Calendar`).
    public var weekday: Int { ((dayNumber + 4) % 7 + 7) % 7 + 1 }

    public static func < (lhs: LocalDate, rhs: LocalDate) -> Bool { lhs.dayNumber < rhs.dayNumber }
}

public enum ZoneMath {
    /// The instant at which wall-clock `time` on `date` occurs in `timeZone`.
    ///
    /// - A time that occurs twice (clocks fall back) resolves to the first occurrence, so a rule fires once.
    /// - A time that does not exist (clocks spring forward) resolves to the same wall time shifted by the gap
    ///   (2:30 on a 2:00 to 3:00 jump becomes 3:30), matching Foundation's default policy, so a rule still fires once.
    public static func instant(_ date: LocalDate, _ time: LocalTime, in timeZone: TimeZone) -> Date {
        let wall = Double(date.dayNumber * 86_400 + time.hour * 3_600 + time.minute * 60)
        // Offsets a full day before and after are guaranteed to sit on either side of the wall time.
        let before = Double(timeZone.secondsFromGMT(for: Date(timeIntervalSince1970: wall - 86_400)))
        let after = Double(timeZone.secondsFromGMT(for: Date(timeIntervalSince1970: wall + 86_400)))
        let early = wall - before
        let late = wall - after
        let earlyValid = Double(timeZone.secondsFromGMT(for: Date(timeIntervalSince1970: early))) == before
        let lateValid = Double(timeZone.secondsFromGMT(for: Date(timeIntervalSince1970: late))) == after
        switch (earlyValid, lateValid) {
        case (true, true): return Date(timeIntervalSince1970: min(early, late))
        case (false, true): return Date(timeIntervalSince1970: late)
        default: return Date(timeIntervalSince1970: early)
        }
    }
}
