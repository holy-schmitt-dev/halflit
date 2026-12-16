import HalflitHooks
import SchedulerCore
import SwiftUI

// MARK: - Draft (pure, tested)

/// A rule being added or edited in the Schedule window. `rule` is nil until the draft is valid.
struct RuleDraft: Hashable, Identifiable, Sendable {
    /// A fixed time or one of the sun events.
    enum When: String, CaseIterable, Identifiable, Hashable, Sendable {
        case time, civilDawn, sunrise, sunset, civilDusk

        var id: String { rawValue }

        var title: String {
            switch self {
            case .time: "At a time"
            case .civilDawn: "Civil dawn"
            case .sunrise: "Sunrise"
            case .sunset: "Sunset"
            case .civilDusk: "Civil dusk"
            }
        }

        var event: SolarEvent? {
            switch self {
            case .time: nil
            case .civilDawn: .civilDawn
            case .sunrise: .sunrise
            case .sunset: .sunset
            case .civilDusk: .civilDusk
            }
        }

        init(_ event: SolarEvent) {
            switch event {
            case .civilDawn: self = .civilDawn
            case .sunrise: self = .sunrise
            case .sunset: self = .sunset
            case .civilDusk: self = .civilDusk
            }
        }
    }

    static let offsetStep = 5
    static let dayNames = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
    static let shortDayNames = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]

    let id: UUID
    let name: String
    let isNew: Bool
    var scene: SchedulerCore.Scene
    var when: When
    /// The time for `.time`, and the fallback for sun events on days without one (polar day or night).
    var time: LocalTime
    var offsetMinutes: Int
    var days: Weekdays
    var isEnabled: Bool

    init(rule: Rule) {
        id = rule.id
        name = rule.name
        isNew = false
        scene = rule.scene
        days = rule.days
        isEnabled = rule.isEnabled
        switch rule.trigger {
        case .fixed(let time):
            when = .time
            self.time = time
            offsetMinutes = 0
        case .solar(let event, let offset, let fallback):
            when = When(event)
            time = fallback ?? LocalTime(hour: 19, minute: 0)
            offsetMinutes = offset
        }
    }

    /// A new rule: the scene at sunset, every day.
    init(newWith scene: SchedulerCore.Scene) {
        id = UUID()
        name = ""
        isNew = true
        self.scene = scene
        when = .sunset
        time = LocalTime(hour: 19, minute: 0)
        offsetMinutes = 0
        days = .everyDay
        isEnabled = true
    }

    var trigger: Trigger {
        guard let event = when.event else { return .fixed(time: time) }
        return .solar(event: event, offsetMinutes: offsetMinutes, fallback: time)
    }

    /// Why the draft cannot be saved yet, if it cannot.
    var problem: String? {
        if days.isEmpty { return "Pick at least one day." }
        if scene.isEmpty { return "Pick a scene." }
        if abs(offsetMinutes) > Trigger.maxOffsetMinutes { return "Offsets can be up to 12 hours." }
        return nil
    }

    var rule: Rule? {
        guard problem == nil else { return nil }
        let rule = Rule(id: id, name: name, trigger: trigger, days: days, scene: scene, isEnabled: isEnabled)
        do { try rule.validate() } catch { return nil }
        return rule
    }

    // MARK: Text

    /// "At sunset", "20 minutes before sunset", "1 hour 5 minutes after sunrise".
    static func offsetText(_ minutes: Int, when: When) -> String {
        let event = when.title.lowercased()
        guard minutes != 0 else { return "At \(event)" }
        let size = abs(minutes)
        func unit(_ n: Int, _ word: String) -> String { "\(n) \(word)\(n == 1 ? "" : "s")" }
        var amount = size >= 60 ? unit(size / 60, "hour") : ""
        if size % 60 != 0 { amount += (amount.isEmpty ? "" : " ") + unit(size % 60, "minute") }
        return "\(amount) \(minutes < 0 ? "before" : "after") \(event)"
    }

    /// "Every day", "Weekdays", "Weekends", "Mon, Wed, Fri", "No days".
    static func daysText(_ days: Weekdays) -> String {
        switch days {
        case .everyDay: return "Every day"
        case .weekdays: return "Weekdays"
        case .weekends: return "Weekends"
        case []: return "No days"
        default:
            return (0..<7).filter { days.contains(Weekdays(rawValue: 1 << $0)) }.map { shortDayNames[$0] }.joined(separator: ", ")
        }
    }

    /// When a rule runs, for its row: "Sunset - 20 min · Every day", "7:30 PM · Weekdays".
    static func whenText(_ rule: Rule) -> String {
        let at: String = switch rule.trigger {
        case .fixed(let time): StatusText.clock(time)
        case .solar: DayStripModel.anchor(rule.trigger)
        }
        return "\(at) · \(daysText(rule.days))"
    }

    /// The scenes a rule can switch to: the quick scenes, plus the rule's own scene first when it is
    /// none of them (a scene set up by hand, for example with Night Shift).
    static func sceneChoices(quickScenes: [QuickScene], current: SchedulerCore.Scene) -> [QuickScene] {
        let known = quickScenes.filter { !$0.scene.isEmpty }
        guard !current.isEmpty, !known.contains(where: { $0.scene == current }) else { return known }
        return [QuickScene(name: StatusText.summary(current), scene: current)] + known
    }
}

// MARK: - Editor sheet

/// Adds or edits one rule. Nothing is saved until Save; Cancel and Escape leave the schedule as it was.
struct RuleEditor: View {
    @State var draft: RuleDraft
    let sceneChoices: [QuickScene]
    /// Saves the rule; false when it could not be saved.
    let save: (Rule) -> Bool
    let delete: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @State private var confirmingDelete = false
    @State private var saveFailed = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            Text(draft.isNew ? "New Rule" : "Edit Rule")
                .font(Theme.title)
                .accessibilityAddTraits(.isHeader)

            Form {
                Picker("Switch to", selection: $draft.scene) {
                    ForEach(sceneChoices) { choice in Text(choice.name).tag(choice.scene) }
                }
                .accessibilityHint("The scene this rule applies.")

                Picker("When", selection: $draft.when) {
                    ForEach(RuleDraft.When.allCases) { when in Text(when.title).tag(when) }
                }

                if draft.when == .time {
                    DatePicker("Time", selection: timeBinding, displayedComponents: .hourAndMinute)
                        .environment(\.timeZone, Self.utc)
                        .monospacedDigit()
                } else {
                    Stepper(value: $draft.offsetMinutes, in: -Trigger.maxOffsetMinutes...Trigger.maxOffsetMinutes,
                            step: RuleDraft.offsetStep) {
                        LabeledContent("Offset", value: RuleDraft.offsetText(draft.offsetMinutes, when: draft.when))
                            .monospacedDigit()
                    }
                    .accessibilityLabel("Offset")
                    .accessibilityValue(RuleDraft.offsetText(draft.offsetMinutes, when: draft.when))
                    .accessibilityHint("Moves the rule by 5 minutes.")
                }

                LabeledContent("Days") { DayToggles(days: $draft.days) }

                Toggle("Rule is on", isOn: $draft.isEnabled)
                    .tint(Theme.accent)
            }
            .formStyle(.grouped)
            .frame(minHeight: 250)

            if let problem = draft.problem {
                Label(problem, systemImage: "exclamationmark.circle").quietText()
            } else if saveFailed {
                Label("The rule could not be saved.", systemImage: "exclamationmark.triangle").quietText()
            }

            HStack(spacing: Theme.Space.s) {
                if let delete {
                    Button("Delete Rule…", role: .destructive) { confirmingDelete = true }
                        .buttonStyle(.glass)
                        .confirmationDialog("Delete this rule?", isPresented: $confirmingDelete) {
                            Button("Delete", role: .destructive) {
                                delete()
                                dismiss()
                            }
                        } message: {
                            Text("The schedule stops making this switch.")
                        }
                }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .buttonStyle(.glass)
                    .keyboardShortcut(.cancelAction)
                Button("Save") {
                    guard let rule = draft.rule else { return }
                    if save(rule) { dismiss() } else { saveFailed = true }
                }
                .buttonStyle(.glassProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(draft.rule == nil)
            }
        }
        .font(Theme.body)
        .padding(Theme.Space.xl)
        .frame(width: 420)
    }

    private static let utc = TimeZone(identifier: "UTC") ?? .gmt

    /// The time as a Date on a fixed day in UTC, so the picker shows the wall-clock time unchanged.
    private var timeBinding: Binding<Date> {
        Binding(
            get: { Date(timeIntervalSinceReferenceDate: TimeInterval(draft.time.minutesSinceMidnight * 60)) },
            set: { date in
                let minutes = Int(date.timeIntervalSinceReferenceDate / 60) % 1_440
                let wrapped = (minutes + 1_440) % 1_440
                draft.time = LocalTime(hour: wrapped / 60, minute: wrapped % 60)
            }
        )
    }
}

/// Seven toggle buttons, in the order of the user's week.
private struct DayToggles: View {
    @Binding var days: Weekdays

    var body: some View {
        let first = Calendar.current.firstWeekday - 1
        HStack(spacing: Theme.Space.xs) {
            ForEach((0..<7).map { (first + $0) % 7 }, id: \.self) { index in
                let day = Weekdays(rawValue: 1 << index)
                Toggle(isOn: Binding(get: { days.contains(day) },
                                     set: { on in if on { days.insert(day) } else { days.remove(day) } })) {
                    Text(RuleDraft.shortDayNames[index].prefix(2))
                        .frame(minWidth: 22)
                }
                .toggleStyle(.button)
                .accessibilityLabel(RuleDraft.dayNames[index])
            }
        }
    }
}
