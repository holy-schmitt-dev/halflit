import Foundation
import HalflitHooks
import SchedulerCore

// The popover's view-model logic, kept free of SwiftUI so tests can check it.

// MARK: - Light / Dark / Auto

/// The popover's segmented control. Light and Dark apply now and stay until the next switch; Auto
/// drops those picks so the schedule decides again.
enum AppearanceMode: String, CaseIterable, Identifiable, Sendable {
    case light, dark, auto

    var id: String { rawValue }

    var title: String {
        switch self {
        case .light: "Light"
        case .dark: "Dark"
        case .auto: "Auto"
        }
    }

    var help: String {
        switch self {
        case .light: "Switch to light mode now, until the next switch"
        case .dark: "Switch to dark mode now, until the next switch"
        case .auto: "Follow the schedule"
        }
    }

    init(_ appearance: Appearance) { self = appearance == .dark ? .dark : .light }

    /// The segment to show: the user's pick while it lasts. With no pick it is Auto, unless no rule sets
    /// light or dark mode, in which case it is whatever Halflit last applied.
    static func selected(override: Appearance?, scheduleSetsAppearance: Bool, applied: Appearance?) -> AppearanceMode {
        if let override { return AppearanceMode(override) }
        if !scheduleSetsAppearance, let applied { return AppearanceMode(applied) }
        return .auto
    }
}

// MARK: - Pause

/// The pause menu's lengths, each one of the engine's existing `PauseLength`s.
enum PauseChoice: CaseIterable, Identifiable, Sendable {
    case thirtyMinutes, oneHour, untilNextSwitch, untilMidnight, untilResume

    var id: Self { self }

    var title: String {
        switch self {
        case .thirtyMinutes: "For 30 Minutes"
        case .oneHour: "For 1 Hour"
        case .untilNextSwitch: "Until the Next Switch"
        case .untilMidnight: "Until Midnight"
        case .untilResume: "Until I Resume"
        }
    }

    var length: PauseLength {
        switch self {
        case .thirtyMinutes: .duration(30 * 60)
        case .oneHour: .oneHour
        case .untilNextSwitch: .untilNextSwitch
        case .untilMidnight: .untilTomorrow
        case .untilResume: .indefinitely
        }
    }

    /// The outcome shown after pausing.
    var done: String {
        switch self {
        case .thirtyMinutes: "Schedule paused for 30 minutes."
        case .oneHour: "Schedule paused for 1 hour."
        case .untilNextSwitch: "Schedule paused until the next switch."
        case .untilMidnight: "Schedule paused until midnight."
        case .untilResume: "Schedule paused. Halflit switches nothing until you resume."
        }
    }
}

// MARK: - Header text

enum PopoverText {
    /// The quiet line above the headline: "Dark now", "Dark now · Paused until 8:30 PM".
    static func nowLine(appearance: Appearance?, current: String, hold: String?) -> String {
        let base = appearance.map { "\($0 == .dark ? "Dark" : "Light") now" } ?? current
        return hold.map { "\(base) · \($0)" } ?? base
    }

    /// "Paused until you resume", "Paused until 8:30 PM", "Paused until tomorrow at 12:00 AM".
    static func paused(until end: Date?, now: Date, timeZone: TimeZone) -> String {
        guard let end else { return "Paused until you resume" }
        let time = StatusText.clock(DayStripModel.localTime(of: end, in: timeZone))
        guard let day = day(of: end, now: now, timeZone: timeZone) else { return "Paused until \(time)" }
        return "Paused until \(day == "Tomorrow" ? "tomorrow" : day) at \(time)"
    }

    /// The loud line and the quiet line under it: ("Light at 7:02 AM, sunrise", "Tomorrow, in 11 hours").
    static func nextSwitch(_ transition: Transition?, rules: [Rule], now: Date, timeZone: TimeZone) -> (headline: String, detail: String?) {
        guard let transition else { return ("No switches scheduled", nil) }
        let (title, rule) = StatusText.headline(of: transition, rules: rules)
        var headline = "\(title) at \(StatusText.clock(DayStripModel.localTime(of: transition.at, in: timeZone)))"
        if let rule, case .solar = rule.trigger { headline += ", \(StatusText.describe(rule.trigger))" }
        let relative = StatusText.relative(from: now, to: transition.at)
        let detail = day(of: transition.at, now: now, timeZone: timeZone).map { "\($0), \(relative)" } ?? capitalized(relative)
        return (headline, detail)
    }

    /// Nil for today, "Tomorrow", or the weekday name for a later day.
    static func day(of date: Date, now: Date, timeZone: TimeZone) -> String? {
        let today = LocalDate(now, in: timeZone)
        let day = LocalDate(date, in: timeZone)
        if day == today { return nil }
        if day == today.adding(days: 1) { return "Tomorrow" }
        return RuleDraft.dayNames[(day.weekday - 1 + 7) % 7]
    }

    private static func capitalized(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }
}

// MARK: - Mini strip layout

enum MiniStripLayout {
    /// The row (0 on top, 1 below) for each chip, given their positions in order, so chips closer than
    /// `minGap` do not overlap.
    static func rows(_ fractions: [Double], minGap: Double) -> [Int] {
        var last: [Double] = [-.infinity, -.infinity]
        return fractions.map { fraction in
            let row = fraction - last[0] >= minGap ? 0 : fraction - last[1] >= minGap ? 1 : (last[0] <= last[1] ? 0 : 1)
            last[row] = fraction
            return row
        }
    }
}

// MARK: - Location

/// Where sunrise and sunset come from, in words, and whether "Use Precise Location" is offered.
struct LocationStatus: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        /// This Mac's location, a city or typed coordinates.
        case precise
        /// The rough default from the time zone.
        case approximate
        /// Location access is off for Halflit.
        case denied
        /// No location at all.
        case none
    }

    let kind: Kind
    let text: String

    var offersPreciseLocation: Bool { kind != .precise }

    static func make(resolved: ResolvedLocation?, settings: LocationSettings, permission: LocationPermission) -> LocationStatus {
        if let resolved, !resolved.isApproximate {
            switch resolved.source {
            case .approximateFix:
                return LocationStatus(kind: .precise, text: "This Mac's location, rounded to about 1 km")
            case .city:
                return LocationStatus(kind: .precise, text: settings.city.map { "\($0.name), \($0.countryCode)" } ?? "Your city")
            case .manual, .timeZoneDefault:
                return LocationStatus(kind: .precise, text: String(format: "%.2f, %.2f", resolved.coordinate.latitude,
                                                                   resolved.coordinate.longitude))
            }
        }
        if permission == .denied {
            return LocationStatus(kind: .denied, text: resolved == nil
                ? "Location access is off for Halflit, and no city is set."
                : "Location access is off for Halflit. Sunrise and sunset are estimated from your time zone.")
        }
        guard resolved != nil else { return LocationStatus(kind: .none, text: "No location set") }
        if settings.useSystemLocation, permission == .allowed {
            return LocationStatus(kind: .approximate,
                                  text: "Waiting for this Mac's location. Estimated from your time zone for now.")
        }
        return LocationStatus(kind: .approximate, text: "Approximate, from your time zone")
    }
}

/// What "Use Precise Location" did.
enum PreciseLocationStep: Equatable, Sendable {
    /// macOS shows its permission prompt.
    case askedPermission
    /// Permission is granted; a fix was requested.
    case locating
    /// Permission is off; the caller opens Location Services in System Settings.
    case openSettings
}
