import Foundation
import HalflitHooks
import SchedulerCore

// The popover's view-model logic, kept free of SwiftUI so tests can check it.

// MARK: - Light / Dark / Schedule

/// The popover's segmented control. Light and Dark apply now and stay until the next switch; Schedule
/// drops those picks so the schedule decides again.
enum AppearanceMode: String, CaseIterable, Identifiable, Sendable {
    case light, dark, auto

    var id: String { rawValue }

    var title: String {
        switch self {
        case .light: "Light"
        case .dark: "Dark"
        case .auto: "Schedule"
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

// MARK: - Edge popover

/// Which of the popover's drawn layouts to show.
enum PopoverLayout: Equatable, Sendable {
    case main, firstRun, held
}

/// An edge being dragged: the rule and where the pointer is, as a fraction of the day.
struct EdgeDrag: Equatable, Sendable {
    let id: UUID
    let fraction: Double
}

/// The countdown block at the top of the popover: a quiet kicker, one big line, one line of detail.
struct PopoverHeadline: Equatable, Sendable {
    var kicker: String
    var big: String
    var detail: String?
    /// The big line is a countdown (76 pt) or words (60 pt, as in the held state).
    var bigIsCountdown = true

    /// "38 min", "2h", "2h 5m". Rounds up to the whole minute.
    static func countdown(from now: Date, to date: Date) -> String {
        let minutes = max(0, Int((date.timeIntervalSince(now) / 60).rounded(.up)))
        if minutes < 60 { return "\(minutes) min" }
        let rest = minutes % 60
        return "\(minutes / 60)h" + (rest == 0 ? "" : " \(rest)m")
    }

    /// "4:00 PM", "7:11 AM tomorrow", "8:00 PM Friday".
    static func when(_ date: Date, now: Date, timeZone: TimeZone) -> String {
        let clock = StatusText.clock(DayStripModel.localTime(of: date, in: timeZone))
        guard let day = PopoverText.day(of: date, now: now, timeZone: timeZone) else { return clock }
        return "\(clock) \(day == "Tomorrow" ? "tomorrow" : day)"
    }

    /// "at sunset", "20 min before sunset", "1 h 5 min after sunrise", "fixed time".
    static func anchor(_ trigger: Trigger) -> String {
        guard case .solar(let event, let offset, _) = trigger else { return "fixed time" }
        let name = DayStripModel.name(event).lowercased()
        guard offset != 0 else { return "at \(name)" }
        let size = abs(offset)
        let amount = size < 60 ? "\(size) min" : "\(size / 60) h" + (size % 60 == 0 ? "" : " \(size % 60) min")
        return "\(amount) \(offset < 0 ? "before" : "after") \(name)"
    }

    static func layout(hasRules: Bool, isHeld: Bool) -> PopoverLayout {
        if !hasRules { return .firstRun }
        return isHeld ? .held : .main
    }
}

extension AppModel {
    /// The switch waiting behind the guard, if one is held now.
    var heldSwitch: (reason: String, since: Date?, title: String, appearance: Appearance?)? {
        _ = revision
        guard !runner.isPaused, let step = runner.lastStep, case .guardSignal(let names)? = step.decision.hold?.reason else {
            return nil
        }
        // The rule behind the waiting light or dark switch, or else the latest rule to fire.
        let state = step.state
        let target = state.scene.appearance == currentAppearance ? nil : state.scene.appearance
        let strip = dayStrip()
        let id = target == nil ? state.latest?.ruleID : state.sources[.appearance]
        let rule = strip.rules.first { $0.id == id }
        let firedToday = rule.flatMap { strip.chip(for: $0)?.instant }.flatMap { $0 <= strip.now ? $0 : nil }
        let title = target.map { $0 == .dark ? "Dark" : "Light" } ?? rule.map { StatusText.summary($0.scene) } ?? "A switch"
        return (names, firedToday ?? state.latest?.at, title, target)
    }

    /// The popover's top block, in the design's words.
    var popoverHeadline: PopoverHeadline { popoverHeadline(previewing: nil) }

    /// The top block, or what it would say with `preview`'s edge where it is being dragged. A preview is
    /// computed only: nothing is saved or applied.
    func popoverHeadline(previewing preview: EdgeDrag?) -> PopoverHeadline {
        _ = revision
        let strip = dayStrip(previewing: preview)
        let now = strip.now
        let zone = strip.timeZone
        let status = status()
        let next = preview == nil ? runner.lastStep?.state.next
            : DesiredState.evaluate(rules: strip.rules, location: strip.location, timeZone: zone, now: now).next
        let appearance = currentAppearance

        if let held = heldSwitch {
            let staying = appearance == .dark ? "Still dark" : "Still light"
            var detail: String?
            // What waits is the scene the schedule wants now, not the switch after it.
            if let due = held.since {
                let ends = held.reason.isEmpty ? "the interruption ends" : "your \(held.reason.lowercased()) ends"
                detail = "\(held.title) was due at \(PopoverHeadline.when(due, now: now, timeZone: zone)). It switches when \(ends)."
            }
            return PopoverHeadline(kicker: held.reason.isEmpty ? "Held" : "Held: \(held.reason.lowercased())",
                                   big: staying, detail: detail, bigIsCountdown: false)
        }

        if status.isPaused {
            let end = pauseEnd
            let big = end.map { PopoverHeadline.countdown(from: now, to: $0) } ?? "Paused"
            let detail = end.map { "Nothing switches before \(PopoverHeadline.when($0, now: now, timeZone: zone))" }
                ?? "Nothing switches until you resume"
            return PopoverHeadline(kicker: end == nil ? "Paused" : "Paused for", big: big, detail: detail,
                                   bigIsCountdown: end != nil)
        }

        guard let next else {
            let current = appearance.map { $0 == .dark ? "Dark" : "Light" } ?? status.current
            return PopoverHeadline(kicker: "Now", big: current, detail: "No switches scheduled", bigIsCountdown: false)
        }
        let (title, rule) = StatusText.headline(of: next, rules: strip.rules)
        let big = PopoverHeadline.countdown(from: now, to: next.at)
        var when = PopoverHeadline.when(next.at, now: now, timeZone: zone)
        if let rule { when += ", \(PopoverHeadline.anchor(rule.trigger))" }

        if appearanceMode != .auto, runner.hasOverride(at: now) {
            return PopoverHeadline(kicker: "\(appearanceMode.title) by hand for", big: big,
                                   detail: "Back on schedule at \(when)")
        }
        return PopoverHeadline(kicker: "\(title) in", big: big, detail: when)
    }

    /// Today's strip, with `preview`'s edge where it is being dragged.
    func dayStrip(previewing preview: EdgeDrag?) -> DayStripModel {
        let strip = dayStrip()
        guard let preview, let trigger = trigger(for: preview, in: strip) else { return strip }
        let rules = strip.rules.map { rule in
            var rule = rule
            if rule.id == preview.id { rule.trigger = trigger }
            return rule
        }
        return DayStripModel(rules: rules, location: strip.location, timeZone: strip.timeZone, now: strip.now)
    }

    /// The trigger a drag leads to. It stays one snap step inside the day, so an edge cannot leave today.
    private func trigger(for drag: EdgeDrag, in strip: DayStripModel) -> Trigger? {
        guard let rule = strip.rules.first(where: { $0.id == drag.id }) else { return nil }
        let step = Double(StripEdit.snapMinutes) / (24 * 60)
        return StripEdit.trigger(for: rule, movedTo: strip.instant(at: min(max(drag.fraction, step), 1 - step)), in: strip)
    }

    /// The day field for the popover, with `preview`'s edge where it is being dragged.
    func dayField(previewing preview: EdgeDrag? = nil) -> DayFieldLayout {
        DayFieldLayout(strip: dayStrip(previewing: preview))
    }

    /// Moves a day field edge to `fraction` of today, snapped to 5 minutes. Solar rules keep their
    /// anchor and change the offset.
    func moveEdge(_ edge: FieldEdge, to fraction: Double) { moveRule(edge.id, to: fraction) }

    /// Moves any rule to `fraction` of today, the way `moveEdge` does.
    func moveRule(_ id: UUID, to fraction: Double) {
        guard let trigger = trigger(for: EdgeDrag(id: id, fraction: fraction), in: dayStrip()) else { return }
        setTrigger(trigger, forRule: id)
    }

    /// Moves a day field edge by `minutes`.
    func nudgeEdge(_ edge: FieldEdge, byMinutes minutes: Int) { nudgeRule(edge.id, byMinutes: minutes) }

    func nudgeRule(_ id: UUID, byMinutes minutes: Int) {
        guard let rule = config.schedule.rules.first(where: { $0.id == id }) else { return }
        setTrigger(StripEdit.nudge(rule.trigger, byMinutes: minutes), forRule: id)
    }

    /// "Go dark anyway" / "Go light anyway": applies the held switch even though a guard signal is on.
    func applyHeldAnyway() {
        begin(heldSwitch?.appearance.map { "\($0 == .dark ? "Dark" : "Light") applied." } ?? "The held switch was applied.", properties: nil)
        runner.evaluate(.user, force: true)
    }

    /// The held button's label.
    var heldActionSymbol: String {
        heldSwitch?.appearance.map { $0 == .light ? "sun.max" : "moon" } ?? "arrow.left.arrow.right"
    }

    var heldActionTitle: String {
        heldSwitch?.appearance.map { $0 == .light ? "Go light anyway" : "Go dark anyway" } ?? "Switch anyway"
    }
}
