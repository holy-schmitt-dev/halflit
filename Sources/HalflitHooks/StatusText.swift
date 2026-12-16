import Foundation
import SchedulerCore

/// What the popover shows.
public struct PopoverStatus: Equatable, Sendable {
    /// The scene the schedule wants now, for example "Dark, Night Shift on".
    public var current: String
    /// Why the scene is not being applied, if it is not: "Paused", "Held: Camera on".
    public var hold: String?
    /// "Dark in 38 minutes (sunset - 20)".
    public var next: String
    public var banner: String?
    public var isPaused: Bool

    public init(current: String, hold: String?, next: String, banner: String?, isPaused: Bool) {
        self.current = current
        self.hold = hold
        self.next = next
        self.banner = banner
        self.isPaused = isPaused
    }
}

/// The menu bar symbol: sun.horizon for light, moon for dark, with a small badge when paused or held.
public struct MenuGlyph: Equatable, Sendable {
    public var symbol: String
    public var badge: String?
    public var accessibilityLabel: String

    public init(symbol: String, badge: String?, accessibilityLabel: String) {
        self.symbol = symbol
        self.badge = badge
        self.accessibilityLabel = accessibilityLabel
    }
}

/// Plain-English text for scenes, rules and switches, shared by the app and the halflit CLI.
/// App copy is English for now.
public enum StatusText {
    public static func glyph(appearance: Appearance?, isPaused: Bool, isHeld: Bool) -> MenuGlyph {
        let symbol = appearance == .dark ? "moon" : "sun.horizon"
        let badge: String? = isPaused ? "pause.fill" : isHeld ? "hand.raised.fill" : nil
        var label = "Halflit"
        if let appearance { label += ", \(appearance == .dark ? "Dark" : "Light")" }
        if isPaused { label += ", paused" } else if isHeld { label += ", switch held" }
        return MenuGlyph(symbol: symbol, badge: badge, accessibilityLabel: label)
    }

    public static func status(step: EngineStep?, rules: [Rule], now: Date, isPaused: Bool,
                              hasOverride: Bool, banner: String?) -> PopoverStatus {
        var hold: String?
        if isPaused {
            hold = "Paused"
        } else if let signals = step?.decision.hold, case .guardSignal(let names) = signals.reason {
            hold = "Held: \(names)"
        } else if hasOverride {
            hold = "Your change stays until the next switch"
        }
        return PopoverStatus(
            current: step.map { summary($0.state.scene) } ?? "Starting",
            hold: hold,
            next: step.map { next($0.state.next, rules: rules, now: now) } ?? "",
            banner: banner,
            isPaused: isPaused
        )
    }

    /// "Dark, Night Shift on, Brightness 40%". "Nothing scheduled" for an empty scene.
    public static func summary(_ scene: Scene) -> String {
        let parts = SceneProperty.allCases.compactMap { label(of: $0, in: scene) }
        return parts.isEmpty ? "Nothing scheduled" : parts.joined(separator: ", ")
    }

    /// "Dark in 38 minutes (sunset - 20)", or "No switches scheduled".
    public static func next(_ transition: Transition?, rules: [Rule], now: Date) -> String {
        guard let transition else { return "No switches scheduled" }
        let (title, rule) = headline(of: transition, rules: rules)
        let trigger = rule.map { " (\(describe($0.trigger)))" } ?? ""
        return "\(title) \(relative(from: now, to: transition.at))\(trigger)"
    }

    /// What a switch is named after ("Dark", or "Next switch") and the rule that causes it, if known.
    public static func headline(of transition: Transition, rules: [Rule]) -> (title: String, rule: Rule?) {
        let primary = SceneProperty.allCases.first {
            transition.changedProperties.contains($0) && label(of: $0, in: transition.scene) != nil
        }
        let title = primary.flatMap { label(of: $0, in: transition.scene) } ?? "Next switch"
        let fired = rules.filter { transition.ruleIDs.contains($0.id) }
        let rule = fired.last { rule in primary.map { rule.scene.isSet($0) } ?? true } ?? fired.last
        return (title, rule)
    }

    public static func label(of property: SceneProperty, in scene: Scene) -> String? {
        switch property {
        case .appearance: scene.appearance.map { $0 == .dark ? "Dark" : "Light" }
        case .trueTone: scene.trueTone.map { "True Tone \($0 ? "on" : "off")" }
        case .nightShift: scene.nightShift.map { if case .on = $0 { "Night Shift on" } else { "Night Shift off" } }
        case .wallpaper: scene.wallpaper.map { _ in "Wallpaper" }
        case .devThemes: scene.devThemes.map { _ in "App themes" }
        case .displayBrightness: scene.displayBrightness.map { "Brightness \($0)%" }
        case .keyboardBacklight: scene.keyboardBacklight.map { "Keyboard backlight \($0)%" }
        case .focusShortcut: scene.focusShortcut.map { "Shortcut \"\($0)\"" }
        case .rampSeconds: nil
        }
    }

    /// "in 38 minutes", "in 2 hours 5 minutes", "in 3 days". Rounds up to the whole minute.
    public static func relative(from now: Date, to date: Date) -> String {
        let minutes = Int((date.timeIntervalSince(now) / 60).rounded(.up))
        if minutes <= 0 { return "now" }
        func unit(_ n: Int, _ word: String) -> String { "\(n) \(word)\(n == 1 ? "" : "s")" }
        if minutes < 60 { return "in \(unit(minutes, "minute"))" }
        if minutes < 24 * 60 {
            let rest = minutes % 60
            return "in \(unit(minutes / 60, "hour"))" + (rest == 0 ? "" : " \(unit(rest, "minute"))")
        }
        return "in \(unit((minutes + 24 * 60 - 1) / (24 * 60), "day"))"
    }

    /// "sunset - 20", "sunrise", "civil dusk + 15", "7:30 PM".
    public static func describe(_ trigger: Trigger) -> String {
        switch trigger {
        case .fixed(let time):
            return clock(time)
        case .solar(let event, let offset, _):
            let name = switch event {
            case .civilDawn: "civil dawn"
            case .sunrise: "sunrise"
            case .sunset: "sunset"
            case .civilDusk: "civil dusk"
            }
            if offset == 0 { return name }
            return "\(name) \(offset < 0 ? "-" : "+") \(abs(offset))"
        }
    }

    /// "7:30 PM".
    public static func clock(_ time: LocalTime) -> String {
        let hour = time.hour % 12 == 0 ? 12 : time.hour % 12
        return "\(hour):\(time.minute < 10 ? "0" : "")\(time.minute) \(time.hour < 12 ? "AM" : "PM")"
    }

    /// "Every day at sunset - 20: Dark".
    public static func describe(_ rule: Rule) -> String {
        let days: String = switch rule.days {
        case .everyDay: "Every day"
        case .weekdays: "Weekdays"
        case .weekends: "Weekends"
        default: "Some days"
        }
        return "\(days) at \(describe(rule.trigger)): \(summary(rule.scene))"
    }
}
