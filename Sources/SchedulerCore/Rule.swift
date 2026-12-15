import Foundation

/// A set of weekdays. Bit 0 is Sunday through bit 6 Saturday, matching `LocalDate.weekday` minus one.
public struct Weekdays: OptionSet, Codable, Hashable, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let sunday = Weekdays(rawValue: 1 << 0)
    public static let monday = Weekdays(rawValue: 1 << 1)
    public static let tuesday = Weekdays(rawValue: 1 << 2)
    public static let wednesday = Weekdays(rawValue: 1 << 3)
    public static let thursday = Weekdays(rawValue: 1 << 4)
    public static let friday = Weekdays(rawValue: 1 << 5)
    public static let saturday = Weekdays(rawValue: 1 << 6)

    public static let weekdays: Weekdays = [.monday, .tuesday, .wednesday, .thursday, .friday]
    public static let weekends: Weekdays = [.saturday, .sunday]
    public static let everyDay: Weekdays = [.weekdays, .weekends]

    public func contains(_ date: LocalDate) -> Bool {
        contains(Weekdays(rawValue: 1 << (date.weekday - 1)))
    }
}

public enum Trigger: Codable, Hashable, Sendable {
    /// A wall-clock time in the current time zone.
    case fixed(time: LocalTime)
    /// A sun event plus an offset in minutes (negative is before). `fallback` is used on days the
    /// event does not happen (polar day or night); with no fallback the rule is skipped that day.
    case solar(event: SolarEvent, offsetMinutes: Int, fallback: LocalTime?)

    /// Offsets are limited to 12 hours either way, which keeps the schedule window bounded.
    public static let maxOffsetMinutes = 720
}

/// A trigger, the days it runs on and the scene it applies.
///
/// `days` filters the anchor day: the local date of the fixed time or of the sun event, even when an
/// offset moves the firing time across midnight (a Friday "sunset + 5 hours" rule fires early Saturday).
public struct Rule: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var trigger: Trigger
    public var days: Weekdays
    public var scene: Scene
    public var isEnabled: Bool

    public init(id: UUID = UUID(), name: String = "", trigger: Trigger, days: Weekdays = .everyDay, scene: Scene, isEnabled: Bool = true) {
        self.id = id
        self.name = name
        self.trigger = trigger
        self.days = days
        self.scene = scene
        self.isEnabled = isEnabled
    }

    public enum Firing: Hashable, Sendable {
        case at(Date, usedFallback: Bool)
        /// Not on this anchor day's weekday filter.
        case notToday
        /// A solar rule with no location to compute the sun from.
        case needsLocation
        /// The sun event does not happen that day and the rule has no fallback time.
        case noSolarEvent
    }

    /// When this rule fires for the given anchor day.
    public func firing(on anchor: LocalDate, location: Coordinate?, timeZone: TimeZone) -> Firing {
        guard days.contains(anchor) else { return .notToday }
        switch trigger {
        case .fixed(let time):
            return .at(ZoneMath.instant(anchor, time, in: timeZone), usedFallback: false)
        case .solar(let event, let offset, let fallback):
            guard let location else { return .needsLocation }
            if let sun = Solar.day(anchor, at: location, in: timeZone).time(of: event).date {
                return .at(sun.addingTimeInterval(Double(offset) * 60), usedFallback: false)
            }
            guard let fallback else { return .noSolarEvent }
            return .at(ZoneMath.instant(anchor, fallback, in: timeZone), usedFallback: true)
        }
    }

    public func validate() throws(ValidationError) {
        switch trigger {
        case .fixed(let time):
            if !time.isValid { throw .invalidTime(time) }
        case .solar(_, let offset, let fallback):
            if abs(offset) > Trigger.maxOffsetMinutes { throw .offsetOutOfRange(offset) }
            if let fallback, !fallback.isValid { throw .invalidTime(fallback) }
        }
        try scene.validate()
    }
}
