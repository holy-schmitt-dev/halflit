import HalflitHooks
import SchedulerCore
import SwiftUI

// MARK: - Model (pure, tested)

/// One rule placed on today's strip.
struct StripChip: Identifiable, Hashable, Sendable {
    let id: UUID
    /// What the rule switches to: "Dark", "Night Shift on".
    let title: String
    let instant: Date
    /// 0 at local midnight, 1 at the next; clamped for rules that fire on another day.
    let fraction: Double
    /// "Sunset - 20 min", "Sunrise", "Fixed time".
    let anchor: String
    /// "4:17 PM".
    let time: String
    /// Solar rules using their fallback time today cannot be dragged (there is no sun event to offset).
    let isAdjustable: Bool

    /// "Sunset - 20 min, 4:17 PM".
    var label: String { "\(anchor), \(time)" }
}

/// Today's strip: the sky from real solar elevation, the now marker and a chip per rule.
struct DayStripModel: Sendable {
    let date: LocalDate
    let start: Date
    let end: Date
    let timeZone: TimeZone
    let location: Coordinate?
    let rules: [Rule]
    let now: Date
    /// Empty when no location is known; the strip is then drawn plain.
    let samples: [SkySample]
    private(set) var chips: [StripChip] = []
    private(set) var nowFraction: Double = 0

    init(rules: [Rule], location: Coordinate?, timeZone: TimeZone, now: Date) {
        let date = LocalDate(now, in: timeZone)
        self.date = date
        self.now = now
        self.start = ZoneMath.instant(date, LocalTime(hour: 0, minute: 0), in: timeZone)
        self.end = ZoneMath.instant(date.adding(days: 1), LocalTime(hour: 0, minute: 0), in: timeZone)
        self.timeZone = timeZone
        self.location = location
        self.rules = rules
        self.samples = location.map { Sky.samples(on: date, at: $0, in: timeZone) } ?? []
        nowFraction = fraction(of: now)
        chips = rules.compactMap { chip(for: $0) }.sorted { ($0.instant, $0.title) < ($1.instant, $1.title) }
    }

    func fraction(of instant: Date) -> Double {
        let length = end.timeIntervalSince(start)
        guard length > 0 else { return 0 }
        return min(1, max(0, instant.timeIntervalSince(start) / length))
    }

    func instant(at fraction: Double) -> Date {
        start.addingTimeInterval(min(1, max(0, fraction)) * end.timeIntervalSince(start))
    }

    /// The chip for a rule on today's anchor day, or nil when it does not fire today.
    func chip(for rule: Rule) -> StripChip? {
        guard rule.isEnabled, !rule.scene.isEmpty,
              case .at(let instant, let usedFallback) = rule.firing(on: date, location: location, timeZone: timeZone)
        else { return nil }
        var anchor = DayStripModel.anchor(rule.trigger)
        if usedFallback, case .solar(let event, _, _) = rule.trigger {
            anchor = "No \(DayStripModel.name(event).lowercased()) today"
        }
        return StripChip(id: rule.id, title: StatusText.summary(rule.scene), instant: instant, fraction: fraction(of: instant),
                         anchor: anchor, time: StatusText.clock(Self.localTime(of: instant, in: timeZone)),
                         isAdjustable: !usedFallback)
    }

    /// "Light at 7:02 AM, Dark at 4:17 PM".
    var summary: String {
        guard !chips.isEmpty else { return "No switches today" }
        return chips.map { "\($0.title) at \($0.time)" }.joined(separator: ", ")
    }

    /// What VoiceOver reads for the strip: "Now 8:00 PM. Light at 7:02 AM, Dark at 4:17 PM."
    var accessibilitySummary: String {
        "Now \(StatusText.clock(Self.localTime(of: now, in: timeZone))). \(summary)."
    }

    /// The hour labels along the strip (6 AM, 12 PM, 6 PM) and where they sit. A label closer than
    /// `gap` to the now marker is left out, so the two do not overlap.
    func hourMarks(avoidingNowBy gap: Double = 0) -> [(label: String, fraction: Double)] {
        [6, 12, 18].compactMap { hour in
            let fraction = fraction(of: ZoneMath.instant(date, LocalTime(hour: hour, minute: 0), in: timeZone))
            guard abs(fraction - nowFraction) >= gap else { return nil }
            return (Self.hourLabel(hour), fraction)
        }
    }

    /// "6 AM", "12 PM", "12 AM".
    static func hourLabel(_ hour: Int) -> String {
        let wrapped = (hour % 24 + 24) % 24
        return "\(wrapped % 12 == 0 ? 12 : wrapped % 12) \(wrapped < 12 ? "AM" : "PM")"
    }

    /// The sky color at a point of the strip, blended between samples.
    func sky(at fraction: Double) -> SRGBColor? {
        guard let first = samples.first else { return nil }
        guard let upper = samples.firstIndex(where: { $0.fraction >= fraction }) else { return samples.last?.color }
        guard upper > 0 else { return first.color }
        let a = samples[upper - 1], b = samples[upper]
        let span = b.fraction - a.fraction
        return a.color.mixed(with: b.color, span > 0 ? (fraction - a.fraction) / span : 0)
    }

    /// What the schedule wants at a point of the strip, for the in-app preview: "At 9:40 PM: Dark".
    /// Computed only; nothing is applied.
    func preview(at fraction: Double) -> String {
        let instant = instant(at: fraction)
        let scene = DesiredState.evaluate(rules: rules, location: location, timeZone: timeZone, now: instant).scene
        return "At \(StatusText.clock(Self.localTime(of: instant, in: timeZone))): \(StatusText.summary(scene))"
    }

    // MARK: Text

    static func name(_ event: SolarEvent) -> String {
        switch event {
        case .civilDawn: "Civil dawn"
        case .sunrise: "Sunrise"
        case .sunset: "Sunset"
        case .civilDusk: "Civil dusk"
        }
    }

    /// "Sunset - 20 min", "Sunrise + 1 h 5 min", "Sunrise", "Fixed time".
    static func anchor(_ trigger: Trigger) -> String {
        switch trigger {
        case .fixed:
            return "Fixed time"
        case .solar(let event, let offset, _):
            guard offset != 0 else { return name(event) }
            let size = abs(offset)
            let amount = size < 60 ? "\(size) min" : "\(size / 60) h" + (size % 60 == 0 ? "" : " \(size % 60) min")
            return "\(name(event)) \(offset < 0 ? "-" : "+") \(amount)"
        }
    }

    /// The wall-clock time of an instant in a time zone.
    static func localTime(of instant: Date, in timeZone: TimeZone) -> LocalTime {
        let local = instant.timeIntervalSince1970 + Double(timeZone.secondsFromGMT(for: instant))
        let seconds = Int(local.rounded(.down)) % 86_400
        let wrapped = (seconds + 86_400) % 86_400
        return LocalTime(hour: wrapped / 3_600, minute: wrapped % 3_600 / 60)
    }
}

/// Edits made on the strip, as new triggers. The caller saves them; nothing here touches the system.
enum StripEdit {
    static let snapMinutes = 5

    /// The trigger for `rule` dragged to `instant` on the strip's day, snapped to 5 minutes. Solar rules
    /// keep their event and change the offset (limited to 12 hours); fixed rules change their time.
    static func trigger(for rule: Rule, movedTo instant: Date, in strip: DayStripModel) -> Trigger? {
        switch rule.trigger {
        case .fixed:
            let minutes = DayStripModel.localTime(of: instant, in: strip.timeZone).minutesSinceMidnight
            let snapped = min(snap(minutes), 24 * 60 - snapMinutes)
            return .fixed(time: LocalTime(hour: snapped / 60, minute: snapped % 60))
        case .solar(let event, _, let fallback):
            guard let location = strip.location,
                  let sun = Solar.day(strip.date, at: location, in: strip.timeZone).time(of: event).date else { return nil }
            let offset = snap(Int((instant.timeIntervalSince(sun) / 60).rounded()))
            return .solar(event: event, offsetMinutes: clampOffset(offset), fallback: fallback)
        }
    }

    /// The trigger moved by `minutes` (arrow keys and VoiceOver adjust). Fixed times wrap around midnight.
    static func nudge(_ trigger: Trigger, byMinutes minutes: Int) -> Trigger {
        switch trigger {
        case .fixed(let time):
            let total = ((time.minutesSinceMidnight + minutes) % 1_440 + 1_440) % 1_440
            return .fixed(time: LocalTime(hour: total / 60, minute: total % 60))
        case .solar(let event, let offset, let fallback):
            return .solar(event: event, offsetMinutes: clampOffset(offset + minutes), fallback: fallback)
        }
    }

    /// Past either end of the strip a dragged chip moves at a falling rate and stops within 4 percent,
    /// so the edge feels like a rubber band rather than a wall.
    static func rubberBand(_ fraction: Double) -> Double {
        let reach = 0.04
        if fraction < 0 { return -reach * (1 - 1 / (1 - fraction / reach * 0.55)) }
        if fraction > 1 { return 1 + reach * (1 - 1 / (1 + (fraction - 1) / reach * 0.55)) }
        return fraction
    }

    private static func snap(_ minutes: Int) -> Int {
        Int((Double(minutes) / Double(snapMinutes)).rounded()) * snapMinutes
    }

    private static func clampOffset(_ offset: Int) -> Int {
        min(Trigger.maxOffsetMinutes, max(-Trigger.maxOffsetMinutes, offset))
    }
}

// MARK: - View

/// The hero: a 24-hour sky gradient for today at the user's location, a now marker and a glass chip
/// per rule. Drag a chip, or focus it and press the arrow keys, to move it. Hovering or dragging on the
/// sky previews the schedule at that time in the app only.
struct DayStrip: View {
    let strip: DayStripModel
    /// Saves a rule's new trigger.
    let onChange: (UUID, Trigger) -> Void
    var height: CGFloat = 132

    @State private var drag: (id: UUID, fraction: Double)?
    @State private var scrub: Double?
    @FocusState private var focused: UUID?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { geo in
                ZStack(alignment: .topLeading) {
                    sky
                        .contentShape(Rectangle())
                        .onContinuousHover { phase in
                            if case .active(let point) = phase { scrub = point.x / geo.size.width } else { scrub = nil }
                        }
                        .gesture(DragGesture(minimumDistance: 0)
                            .onChanged { scrub = min(1, max(0, $0.location.x / geo.size.width)) }
                            .onEnded { _ in scrub = nil })
                        .accessibilityElement()
                        .accessibilityLabel("Today's sky")
                        .accessibilityValue(strip.accessibilitySummary)
                    hourTicks(width: geo.size.width)
                    nowMarker(width: geo.size.width)
                    if let scrub { scrubMarker(scrub, width: geo.size.width) }
                    GlassEffectContainer(spacing: 8) {
                        ZStack(alignment: .topLeading) {
                            ForEach(Array(strip.chips.enumerated()), id: \.element.id) { index, chip in
                                chipView(chip, row: index % 2, width: geo.size.width)
                            }
                        }
                    }
                }
            }
            .frame(height: height)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.pane, style: .continuous))

            Text(scrub.map(strip.preview(at:)) ?? strip.summary)
                .monospacedDigit()
                .quietText()
                .accessibilityLabel(scrub == nil ? "Today: \(strip.summary)" : "Preview: \(strip.preview(at: scrub ?? 0))")
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Day strip")
    }

    @ViewBuilder private var sky: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.pane, style: .continuous)
        if strip.samples.isEmpty {
            shape.fill(Theme.base)
        } else {
            shape.fill(LinearGradient(
                stops: strip.samples.map { Gradient.Stop(color: Theme.color($0.color), location: $0.fraction) },
                startPoint: .leading, endPoint: .trailing))
        }
    }

    private func ink(at fraction: Double) -> Color {
        Theme.color(strip.sky(at: fraction).map(Sky.ink(on:)) ?? .black)
    }

    private func hourTicks(width: CGFloat) -> some View {
        ForEach(strip.hourMarks(), id: \.label) { mark in
            Text(mark.label)
                .font(Theme.caption)
                .monospacedDigit()
                .foregroundStyle(ink(at: mark.fraction))
                .fixedSize()
                .position(x: mark.fraction * width, y: height - 10)
                .accessibilityHidden(true)
        }
    }

    private func nowMarker(width: CGFloat) -> some View {
        let color = ink(at: strip.nowFraction)
        return Rectangle()
            .fill(color)
            .frame(width: 2, height: height)
            .overlay(alignment: .top) {
                Circle().fill(color).frame(width: 8, height: 8)
            }
            .position(x: strip.nowFraction * width, y: height / 2)
            .accessibilityHidden(true)
    }

    private func scrubMarker(_ fraction: Double, width: CGFloat) -> some View {
        Rectangle()
            .fill(ink(at: fraction))
            .frame(width: 1, height: height)
            .position(x: fraction * width, y: height / 2)
            .accessibilityHidden(true)
    }

    private func chipView(_ chip: StripChip, row: Int, width: CGFloat) -> some View {
        let rule = strip.rules.first { $0.id == chip.id }
        let live = liveChip(chip, rule: rule)
        let shown = drag?.id == chip.id ? StripEdit.rubberBand(drag?.fraction ?? live.fraction) : live.fraction
        let sky = strip.sky(at: min(1, max(0, shown))) ?? Palette.light.base
        let x = min(max(shown * width, 70), width - 70)
        return RuleChip(chip: live, sky: sky, isFocused: focused == chip.id)
            .focusable(chip.isAdjustable)
            .focused($focused, equals: chip.id)
            .onKeyPress(.leftArrow) { nudge(rule, by: -StripEdit.snapMinutes) }
            .onKeyPress(.rightArrow) { nudge(rule, by: StripEdit.snapMinutes) }
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: _ = nudge(rule, by: StripEdit.snapMinutes)
                case .decrement: _ = nudge(rule, by: -StripEdit.snapMinutes)
                @unknown default: break
                }
            }
            .gesture(dragGesture(chip, rule: rule, width: width), including: chip.isAdjustable ? .all : .none)
            .position(x: x, y: row == 0 ? 34 : 80)
            .animation(drag?.id == chip.id ? nil : Theme.motion(reduceMotion: reduceMotion), value: live.fraction)
    }

    /// The chip with its label updated while it is dragged.
    private func liveChip(_ chip: StripChip, rule: Rule?) -> StripChip {
        guard let drag, drag.id == chip.id, var moved = rule,
              let trigger = StripEdit.trigger(for: moved, movedTo: strip.instant(at: drag.fraction), in: strip)
        else { return chip }
        moved.trigger = trigger
        return strip.chip(for: moved) ?? chip
    }

    private func dragGesture(_ chip: StripChip, rule: Rule?, width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                focused = chip.id
                drag = (chip.id, chip.fraction + value.translation.width / max(width, 1))
            }
            .onEnded { _ in
                defer { drag = nil }
                guard let drag, let rule,
                      let trigger = StripEdit.trigger(for: rule, movedTo: strip.instant(at: drag.fraction), in: strip),
                      trigger != rule.trigger else { return }
                onChange(rule.id, trigger)
            }
    }

    private func nudge(_ rule: Rule?, by minutes: Int) -> KeyPress.Result {
        guard let rule, strip.chip(for: rule)?.isAdjustable == true else { return .ignored }
        onChange(rule.id, StripEdit.nudge(rule.trigger, byMinutes: minutes))
        return .handled
    }
}

/// The popover's read-only strip: today's sky, a marker and a label per rule, the now marker, and hour
/// labels under it. VoiceOver reads it as one summary.
struct MiniDayStrip: View {
    let strip: DayStripModel

    static let height: CGFloat = 60
    /// Chips closer than this share no row.
    static let chipGap = 0.32

    var body: some View {
        VStack(spacing: Theme.Space.xs) {
            GeometryReader { geo in
                let width = geo.size.width
                let rows = MiniStripLayout.rows(strip.chips.map(\.fraction), minGap: Self.chipGap)
                ZStack(alignment: .topLeading) {
                    sky
                    ForEach(Array(strip.chips.enumerated()), id: \.element.id) { index, chip in
                        Rectangle()
                            .fill(ink(at: chip.fraction).opacity(0.55))
                            .frame(width: 1, height: Self.height)
                            .position(x: chip.fraction * width, y: Self.height / 2)
                    }
                    nowMarker(width: width)
                    ForEach(Array(strip.chips.enumerated()), id: \.element.id) { index, chip in
                        RuleChip(chip: chip, sky: strip.sky(at: chip.fraction) ?? Palette.light.base, isFocused: false,
                                 compact: true)
                            .position(x: clamp(chip.fraction * width, 46, width - 46),
                                      y: rows[index] == 0 ? 14 : Self.height - 14)
                    }
                }
            }
            .frame(height: Self.height)
            .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous))

            GeometryReader { geo in
                let width = geo.size.width
                ZStack(alignment: .topLeading) {
                    ForEach(strip.hourMarks(avoidingNowBy: 0.1), id: \.label) { mark in
                        Text(mark.label)
                            .quietText(Theme.caption)
                            .monospacedDigit()
                            .fixedSize()
                            .position(x: clamp(mark.fraction * width, 16, width - 16), y: 7)
                    }
                    Text("Now")
                        .font(Theme.chip)
                        .foregroundStyle(Theme.accent)
                        .fixedSize()
                        .position(x: clamp(strip.nowFraction * width, 14, width - 14), y: 7)
                }
            }
            .frame(height: 14)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Today's schedule")
        .accessibilityValue(strip.accessibilitySummary)
    }

    @ViewBuilder private var sky: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.control, style: .continuous)
        if strip.samples.isEmpty {
            shape.fill(Theme.base)
        } else {
            shape.fill(LinearGradient(
                stops: strip.samples.map { Gradient.Stop(color: Theme.color($0.color), location: $0.fraction) },
                startPoint: .leading, endPoint: .trailing))
        }
    }

    private func nowMarker(width: CGFloat) -> some View {
        let color = ink(at: strip.nowFraction)
        return Capsule()
            .fill(color)
            .frame(width: 2.5, height: Self.height)
            .overlay(alignment: .bottom) { Circle().fill(color).frame(width: 7, height: 7) }
            .position(x: clamp(strip.nowFraction * width, 2, width - 2), y: Self.height / 2)
    }

    /// Black or white on the sky; the theme's ink on the plain strip drawn without a location.
    private func ink(at fraction: Double) -> Color {
        strip.sky(at: fraction).map { Theme.color(Sky.ink(on: $0)) } ?? Theme.ink
    }

    private func clamp(_ x: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat { min(max(x, low), max(low, high)) }
}
