import HalflitHooks
import SchedulerCore
import SwiftUI

// The Schedule section in the "edge is the control" design (docs/design/Schedule.dc.html): the
// countdown, today's day field with every rule on it, the rules, and the editor card.

// MARK: - Marks (pure, tested)

/// A rule on the window's day field: its name and time beside a grip.
struct ScheduleMark: Identifiable, Hashable, Sendable {
    let id: UUID
    /// "Dark", "Night Shift on".
    let title: String
    /// "4:00 PM".
    let time: String
    /// "20 min before sunset".
    let anchor: String
    let fraction: Double
    /// Light and Dark rules are edges of the sun fill; other rules hang from a stem.
    let side: EdgeSide?
    let isAdjustable: Bool
    /// Which row of labels it uses.
    var row = 0
    var labelOnLeft = true

    /// The top of each label row.
    static let rowTops: [CGFloat] = [16, 64, 132, 200]
    static let gripHeight: CGFloat = 44
    /// The gap between a mark and its label.
    static let labelGap: CGFloat = 16

    var top: CGFloat { Self.rowTops[row] }
    /// Edges keep their grips level; other grips sit beside their label.
    var gripTop: CGFloat { side == nil ? top - 2 : 88 }
    /// A generous guess at the label's width.
    var labelWidth: CGFloat { CGFloat(max(title.count, time.count)) * 8.5 }
    /// Where the middle of the label sits, as a fraction of the day.
    func labelMiddle(width: CGFloat) -> Double {
        let offset = Self.labelGap + labelWidth / 2
        return fraction + Double((labelOnLeft ? -offset : offset) / max(width, 1))
    }

    /// Today's rules on a field `width` wide, with rows and sides chosen so labels do not overlap.
    static func marks(strip: DayStripModel, width: CGFloat) -> [ScheduleMark] {
        let marks = strip.chips.compactMap { chip -> ScheduleMark? in
            guard let rule = strip.rules.first(where: { $0.id == chip.id }) else { return nil }
            return ScheduleMark(id: chip.id, title: title(of: rule.scene), time: chip.time,
                                anchor: chip.isAdjustable ? PopoverHeadline.anchor(rule.trigger) : chip.anchor.lowercasedFirst,
                                fraction: chip.fraction,
                                side: rule.scene.appearance.map { $0 == .dark ? .dark : .light },
                                isAdjustable: chip.isAdjustable)
        }
        // What each row already holds. Edge grips reach into the second row.
        var taken = [[ClosedRange<CGFloat>]](repeating: [], count: rowTops.count)
        for mark in marks where mark.side != nil {
            let x = CGFloat(mark.fraction) * width
            taken[1].append(x - 10...x + 10)
        }
        // Edges pick first, so they get the top row.
        return (marks.filter { $0.side != nil } + marks.filter { $0.side == nil }).map { mark in
            var mark = mark
            let x = CGFloat(mark.fraction) * width
            let room = labelGap + mark.labelWidth
            mark.labelOnLeft = mark.side == .dark ? x + room > width : x >= room
            let span = mark.labelOnLeft ? x - room...x + 10 : x - 10...x + room
            let rows = (mark.side == nil ? 1 : 0)..<rowTops.count
            mark.row = rows.first { row in !taken[row].contains { $0.overlaps(span) } } ?? rows.upperBound - 1
            taken[mark.row].append(span)
            return mark
        }
    }

    /// The first thing a scene sets: "Dark", "Night Shift on".
    static func title(of scene: SchedulerCore.Scene) -> String {
        SceneProperty.allCases.lazy.compactMap { StatusText.label(of: $0, in: scene) }.first ?? "Nothing"
    }
}

// MARK: - Model

extension AppModel {
    /// Saves an edit to an existing rule. Returns false for an invalid or unknown rule.
    @discardableResult
    func updateRule(_ rule: Rule) -> Bool {
        do { try rule.validate() } catch { return false }
        guard !rule.days.isEmpty, let index = config.schedule.rules.firstIndex(where: { $0.id == rule.id }) else { return false }
        var updated = config
        updated.schedule.rules[index] = rule
        save(updated)
        return true
    }

    /// Adds a rule that is off, so nothing switches while it is set up, and returns its id.
    func addDraftRule() -> UUID? {
        var draft = RuleDraft(newWith: look(.light))
        draft.when = .time
        draft.time = LocalTime(hour: 9, minute: 0)
        draft.days = .weekends
        draft.isEnabled = false
        guard let rule = draft.rule, saveRule(rule) else { return nil }
        return rule.id
    }

    /// The time a rule has today, whether or not it is on or runs today. Nil for a sun event with no
    /// time today and no fallback.
    func timeToday(of rule: Rule) -> LocalTime? {
        if case .fixed(let time) = rule.trigger { return time }
        let strip = dayStrip()
        var rule = rule
        rule.isEnabled = true
        rule.days = .everyDay
        return strip.chip(for: rule).map { DayStripModel.localTime(of: $0.instant, in: strip.timeZone) }
    }

    /// The window header's two lines: "Tuesday, 8:40 PM in Chicago", "Sunrise 7:11 AM, sunset 4:20 PM".
    var dayFacts: (now: String, sun: String) {
        let strip = dayStrip()
        func clock(_ date: Date) -> String { StatusText.clock(DayStripModel.localTime(of: date, in: strip.timeZone)) }
        var now = "\(RuleDraft.dayNames[strip.date.weekday - 1]), \(clock(strip.now))"
        if runner.location?.source == .city, let city = config.schedule.location.city { now += " in \(city.name)" }
        guard let location = strip.location else { return (now, "No location set") }
        let day = Solar.day(strip.date, at: location, in: strip.timeZone)
        let sunrise = day.time(of: .sunrise).date.map { "sunrise \(clock($0))" } ?? "no sunrise"
        let sunset = day.time(of: .sunset).date.map { "sunset \(clock($0))" } ?? "no sunset"
        return (now, "\(sunrise.prefix(1).uppercased())\(sunrise.dropFirst()), \(sunset)")
    }
}

// MARK: - Section

struct EdgeScheduleSection: View {
    let model: AppModel
    /// Puts the rules and the editor side by side.
    let isWide: Bool

    /// The rule being dragged. The field, the countdown and the editor preview it; release saves it.
    @State private var drag: EdgeDrag?
    @State private var selected: UUID?
    @Environment(\.edgeColors) private var colors

    var body: some View {
        let strip = model.dayStrip(previewing: drag)
        // A dragged rule shows its new time everywhere; the saved one changes on release.
        let rules = model.config.schedule.rules.map { rule in strip.rules.first { $0.id == rule.id } ?? rule }
        let current = rules.first { $0.id == selected } ?? rules.first
        VStack(alignment: .leading, spacing: 0) {
            header
            ScheduleField(strip: strip, selected: current?.id, heldDue: heldDue(strip), isFirstRun: rules.isEmpty,
                          select: { selected = $0 },
                          drag: { drag = EdgeDrag(id: $0, fraction: $1) },
                          move: { model.moveRule($0, to: $1); drag = nil },
                          nudge: { model.nudgeRule($0, byMinutes: $1) })
            VStack(alignment: .leading, spacing: 24) {
                messages
                if rules.isEmpty {
                    firstRun
                } else {
                    let layout = isWide ? AnyLayout(HStackLayout(alignment: .top, spacing: 48))
                        : AnyLayout(VStackLayout(alignment: .leading, spacing: 24))
                    layout {
                        list(rules, current: current).frame(maxWidth: .infinity, alignment: .leading)
                        if let current { editor(current) }
                    }
                }
            }
            .padding(EdgeInsets(top: 24, leading: 32, bottom: 32, trailing: 32))
        }
        .onDisappear { drag = nil }
    }

    private var header: some View {
        let headline = model.popoverHeadline(previewing: drag)
        let facts = model.dayFacts
        return HStack(alignment: .bottom, spacing: 32) {
            VStack(alignment: .leading, spacing: 0) {
                Text(headline.kicker)
                    .font(Edge.body(Edge.windowBody, .medium))
                    .foregroundStyle(colors.secondary)
                // Trailing spaces keep negative tracking from clipping the last glyph.
                Text(headline.big + "  ")
                    .font(Edge.display(Edge.windowCountdown))
                    .tracking(headline.bigIsCountdown ? Edge.numeralTracking(Edge.windowCountdown)
                        : Edge.displayTracking(Edge.windowCountdown, em: -0.055))
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .frame(minHeight: 92, alignment: .leading)
                // The countdown speaks for itself; held, paused for good and empty schedules explain.
                if !headline.bigIsCountdown, let detail = headline.detail {
                    Text(detail).fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel([headline.kicker, headline.big, headline.detail].compactMap { $0 }.joined(separator: ", "))
            .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: 4) {
                Text(facts.now)
                Text(facts.sun)
            }
            .foregroundStyle(colors.secondary)
            .fixedSize()
            .padding(.bottom, 12)
            .accessibilityElement(children: .combine)
        }
        .padding(EdgeInsets(top: 12, leading: 32, bottom: 28, trailing: 32))
    }

    @ViewBuilder private var messages: some View {
        if let permission = model.appearancePermission {
            AppearancePermissionCard(state: permission, allow: { model.allowAppearanceManagement() }, notNow: { model.dismissAppearancePermission() }, openSettings: { model.perform(.appearance) })
        }
        if let outcome = model.outcome { EdgeOutcomeView(outcome: outcome, openSettings: { model.perform($0) }) }
        ForEach(model.notices, id: \.self) { notice in EdgeNoticeView(notice: notice, openSettings: { model.perform($0) }) }
    }

    private var firstRun: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Nothing changes until your schedule has a rule. One tap adds two that run every day.")
                .fixedSize(horizontal: false, vertical: true)
            Button { model.addStarterRules() } label: { ActionLabel("Light at sunrise, dark at sunset", symbol: "sunrise", size: 15) }
                .buttonStyle(PillButtonStyle())
                .frame(maxWidth: 320)
                .accessibilityLabel("Add a Light at sunrise rule and a Dark at sunset rule")
                .accessibilityHint("Runs every day and switches to the right one now.")
            addButton
        }
    }

    private func list(_ rules: [Rule], current: Rule?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(rules) { rule in
                EdgeRuleRow(rule: rule, title: model.title(of: rule), time: model.timeToday(of: rule), isSelected: rule.id == current?.id,
                            setEnabled: { model.setRuleEnabled($0, forRule: rule.id) },
                            select: { selected = rule.id })
            }
            addButton
        }
    }

    private var addButton: some View {
        Button { selected = model.addDraftRule() ?? selected } label: { ActionLabel("Add a rule", symbol: "plus", size: 15) }
            .buttonStyle(PlainEdgeButtonStyle(color: colors.accent))
            .accessibilityHint("Adds a rule that stays off until you turn it on.")
    }

    private func editor(_ rule: Rule) -> some View {
        RuleCard(rule: rule, time: model.timeToday(of: rule),
                 sceneChoices: RuleDraft.sceneChoices(quickScenes: model.config.quickScenes, current: rule.scene),
                 update: { model.updateRule($0) },
                 nudge: { model.nudgeRule(rule.id, byMinutes: $0) },
                 delete: { model.deleteRule(id: rule.id) })
            .id(rule.id)
    }

    /// Where the held switch was due, so the field can stripe the time since.
    private func heldDue(_ strip: DayStripModel) -> Double? {
        guard let held = model.heldSwitch, held.appearance != nil, let since = held.since else { return nil }
        return strip.fraction(of: since)
    }
}

// MARK: - Day field

/// The window's day field: 280 pt tall, with a grip for every rule that runs today. Hovering previews
/// what the schedule wants at that time; nothing is applied.
struct ScheduleField: View {
    let strip: DayStripModel
    let selected: UUID?
    let heldDue: Double?
    let isFirstRun: Bool
    let select: (UUID) -> Void
    let drag: (UUID, Double) -> Void
    let move: (UUID, Double) -> Void
    let nudge: (UUID, Int) -> Void

    @State private var hover: Double?
    private static let space = "scheduleField"
    private static let size = DayFieldSize.window

    var body: some View {
        let layout = DayFieldLayout(strip: strip)
        GeometryReader { geo in
            let width = geo.size.width
            let marks = ScheduleMark.marks(strip: strip, width: width)
            ZStack(alignment: .topLeading) {
                DayFieldBackdrop(layout: layout, nightColor: Edge.nightField, heldDue: heldDue, size: Self.size)
                if let hover, !isFirstRun { preview(hover, layout: layout, width: width) }
                ForEach(marks) { mark in label(mark, layout: layout, width: width) }
                ForEach(marks) { mark in
                    grip(mark, width: width)
                        // The selected rule stays on top where two grips overlap.
                        .zIndex(mark.id == selected ? 1 : 0)
                }
            }
            .onContinuousHover(coordinateSpace: .local) { phase in
                if case .active(let point) = phase { hover = min(max(point.x / max(width, 1), 0), 1) } else { hover = nil }
            }
        }
        .frame(height: Self.size.height)
        .coordinateSpace(.named(Self.space))
        .clipped()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Today's day field")
        .accessibilityValue(strip.accessibilitySummary)
    }

    private func ink(_ layout: DayFieldLayout, at fraction: Double) -> Color {
        layout.isLit(at: fraction) ? Edge.curveOverSun : Edge.fieldLabel
    }

    @ViewBuilder private func label(_ mark: ScheduleMark, layout: DayFieldLayout, width: CGFloat) -> some View {
        let x = CGFloat(mark.fraction) * width
        if mark.side == nil {
            Rectangle()
                .fill(layout.isLit(at: mark.fraction) ? Edge.curveOverSun : Edge.curveOverNight)
                .frame(width: 2, height: mark.gripTop + 22)
                .offset(x: x - 1)
                .accessibilityHidden(true)
        }
        VStack(alignment: mark.labelOnLeft ? .trailing : .leading, spacing: 2) {
            Text(mark.title).font(Edge.body(14, .semibold))
            Text(mark.time).font(Edge.body(14))
        }
        .foregroundStyle(ink(layout, at: mark.labelMiddle(width: width)))
        .fixedSize()
        .frame(width: width, alignment: mark.labelOnLeft ? .trailing : .leading)
        .offset(x: mark.labelOnLeft ? x - ScheduleMark.labelGap - width : x + ScheduleMark.labelGap, y: mark.top)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder private func grip(_ mark: ScheduleMark, width: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(mark.id == selected ? Edge.handle : Edge.handleResting)
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(Edge.handleOutline, lineWidth: 3))
            .frame(width: 12, height: ScheduleMark.gripHeight)
            .position(x: Edge.minHit / 2, y: mark.gripTop + ScheduleMark.gripHeight / 2)
        if mark.isAdjustable {
            EdgeHandle(label: "\(mark.title) at \(mark.time), \(mark.anchor)", fraction: mark.fraction, width: width,
                       height: Self.size.height, space: Self.space,
                       press: { select(mark.id) },
                       drag: { drag(mark.id, $0) }, move: { move(mark.id, $0) },
                       nudge: { select(mark.id); nudge(mark.id, $0) }) { shape }
        } else {
            // On its fallback time today there is no sun event to move against.
            shape
                .frame(width: Edge.minHit, height: Self.size.height)
                .position(x: CGFloat(mark.fraction) * width, y: Self.size.height / 2)
                .accessibilityElement()
                .accessibilityLabel("\(mark.title) at \(mark.time), \(mark.anchor)")
        }
    }

    private func preview(_ fraction: Double, layout: DayFieldLayout, width: CGFloat) -> some View {
        let x = CGFloat(fraction) * width
        let onLeft = fraction > 0.5
        // Judged at the label's middle, so it reads on whichever color it sits on.
        let color = ink(layout, at: fraction + Double((onLeft ? -80 : 80) / max(width, 1)))
        return ZStack(alignment: .topLeading) {
            Rectangle().fill(ink(layout, at: fraction)).frame(width: 1, height: Self.size.height).offset(x: x)
            Text(strip.preview(at: fraction))
                .font(Edge.body(12, .medium))
                .foregroundStyle(color)
                .fixedSize()
                .frame(width: width, alignment: onLeft ? .trailing : .leading)
                .offset(x: onLeft ? x - 8 - width : x + 8, y: Self.size.height - 24)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Rule row

/// One rule: a disc that turns it on or off, and its name, time and days, which select it.
struct EdgeRuleRow: View {
    let rule: Rule
    /// "Dark" for a rule that switches to a look, else what it sets.
    let title: String
    let time: LocalTime?
    let isSelected: Bool
    let setEnabled: (Bool) -> Void
    let select: () -> Void

    @FocusState private var focused: Part?
    @Environment(\.edgeColors) private var colors

    private enum Part { case toggle, row }

    var body: some View {
        let clock = time.map(StatusText.clock) ?? "No time today"
        let days = RuleDraft.daysText(rule.days)
        HStack(spacing: 12) {
            Button { setEnabled(!rule.isEnabled) } label: {
                Circle()
                    .fill(rule.isEnabled ? Edge.sun : Color.clear)
                    .overlay(Circle().strokeBorder(rule.isEnabled ? colors.accent : colors.secondary, lineWidth: 2))
                    .frame(width: 26, height: 26)
                    .frame(width: 44, height: 64, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focused($focused, equals: .toggle)
            .focusEffectDisabled()
            .edgeFocusRing(focused == .toggle)
            .accessibilityRepresentation {
                Toggle("\(title) rule is on", isOn: Binding(get: { rule.isEnabled }, set: { setEnabled($0) }))
            }

            Button(action: select) {
                HStack(spacing: 16) {
                    Text(title)
                        .font(Edge.display(Edge.ruleName))
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(clock)
                        Text(days).font(Edge.body(13)).foregroundStyle(colors.secondary)
                    }
                }
                .foregroundStyle(rule.isEnabled ? Edge.text : colors.secondary)
                .frame(minHeight: 64)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focused($focused, equals: .row)
            .focusEffectDisabled()
            .edgeFocusRing(focused == .row)
            .accessibilityLabel("\(title), \(clock), \(days)")
            .accessibilityHint("Shows this rule in the editor.")
            .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        }
        .overlay(alignment: .bottom) { Rectangle().fill(colors.divider).frame(height: 1) }
    }
}

// MARK: - Editor card

/// Edits the selected rule. Each change is saved at once, like a drag on the day field. The card uses
/// the opposite appearance of the window, so it stands out on it.
struct RuleCard: View {
    let rule: Rule
    let time: LocalTime?
    let sceneChoices: [QuickScene]
    /// Saves the rule; false when it could not be saved.
    let update: (Rule) -> Bool
    let nudge: (Int) -> Void
    let delete: () -> Void

    @State private var problem: String?
    @State private var confirmingDelete = false

    var body: some View {
        content
    }

    private var content: some View {
        RuleCardContent(rule: rule, time: time, sceneChoices: sceneChoices, problem: problem, edit: edit,
                        nudge: { problem = nil; nudge($0) }, delete: { confirmingDelete = true })
            .confirmationDialog("Delete this rule?", isPresented: $confirmingDelete) {
                Button("Delete", role: .destructive, action: delete)
            } message: {
                Text("The schedule stops making this switch.")
            }
    }

    private func edit(_ change: (inout RuleDraft) -> Void) {
        var draft = RuleDraft(rule: rule)
        change(&draft)
        problem = draft.problem
        guard let edited = draft.rule, edited != rule else { return }
        if !update(edited) { problem = "The rule could not be saved." }
    }
}

private struct RuleCardContent: View {
    let rule: Rule
    let time: LocalTime?
    let sceneChoices: [QuickScene]
    let problem: String?
    let edit: ((inout RuleDraft) -> Void) -> Void
    let nudge: (Int) -> Void
    let delete: () -> Void

    @State private var pickingTime = false
    @Environment(\.edgeColors) private var colors

    var body: some View {
        let draft = RuleDraft(rule: rule)
        VStack(alignment: .leading, spacing: 20) {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                Text(sceneChoices.first { $0.scene == rule.scene }?.name ?? StatusText.summary(rule.scene))
                    .font(Edge.display(28))
                    .tracking(Edge.displayTracking(28, em: -0.02))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                Text(when).foregroundStyle(colors.secondary)
            }

            if !rule.isEnabled {
                VStack(alignment: .leading, spacing: 12) {
                    Text("This rule is off. It switches nothing until you turn it on.")
                        .fixedSize(horizontal: false, vertical: true)
                    Button { edit { $0.isEnabled = true } } label: { ActionLabel("Turn on this rule", symbol: "power", size: 15) }
                        .buttonStyle(PillButtonStyle(kind: .sun, height: Edge.minHit))
                }
            }

            if sceneChoices.count > 1 {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Switch to").font(Edge.body(13, .medium)).foregroundStyle(colors.secondary)
                    WordPicker(title: "Switch to", options: sceneChoices, name: \.name, selection: Binding(
                        get: { sceneChoices.first { $0.scene == rule.scene } ?? sceneChoices[0] },
                        set: { choice in edit { $0.scene = choice.scene } }))
                }
            }

            WordPicker(title: "When", options: RuleDraft.When.allCases, name: \.title, selection: Binding(
                get: { draft.when },
                set: { when in
                    edit { draft in
                        guard when != draft.when else { return }
                        // A fixed time starts from the time the rule has today; a sun event starts on it.
                        if when == .time { draft.time = time ?? draft.time } else { draft.offsetMinutes = 0 }
                        draft.when = when
                    }
                }))

            HStack(spacing: 12) {
                step("5 minutes earlier", symbol: "minus", minutes: -StripEdit.snapMinutes)
                Spacer(minLength: 0)
                clock
                Spacer(minLength: 0)
                step("5 minutes later", symbol: "plus", minutes: StripEdit.snapMinutes)
            }

            DayPills(days: draft.days) { day in
                edit { if $0.days.contains(day) { $0.days.remove(day) } else { $0.days.insert(day) } }
            }

            if let problem {
                Label(problem, systemImage: "exclamationmark.circle")
            }

            Button(action: delete) { ActionLabel("Delete rule…", symbol: "trash", size: 15) }
                .buttonStyle(PlainEdgeButtonStyle())
        }
        .font(Edge.body(Edge.windowBody))
        .foregroundStyle(Edge.text)
        .padding(24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Edge.background, in: RoundedRectangle(cornerRadius: Edge.Radius.editorCard, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Edit rule")
    }

    private var when: String {
        guard case .solar = rule.trigger else { return "At a fixed time" }
        let text = PopoverHeadline.anchor(rule.trigger)
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    /// The time. For a fixed time it is a button, to type one to the minute.
    @ViewBuilder private var clock: some View {
        let text = Text(time.map(StatusText.clock) ?? "No time today")
            .font(Edge.display(40))
            .tracking(Edge.numeralTracking(40))
            .lineLimit(1)
            .minimumScaleFactor(0.6)
        if case .fixed(let fixed) = rule.trigger {
            Button { pickingTime = true } label: { text.frame(minHeight: 48).contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .help("Type a time")
                .accessibilityLabel("Time, \(StatusText.clock(fixed))")
                .accessibilityHint("Opens a field to type a time.")
                .popover(isPresented: $pickingTime) {
                    DatePicker("Time", selection: Self.date(fixed) { new in edit { $0.time = new } },
                               displayedComponents: .hourAndMinute)
                        .environment(\.timeZone, Self.utc)
                        .font(Edge.body(Edge.windowBody))
                        .padding(16)
                }
        } else {
            text.frame(minHeight: 48)
        }
    }

    private func step(_ label: String, symbol: String, minutes: Int) -> some View {
        Button { nudge(minutes) } label: {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Edge.background)
                .frame(width: 52, height: 52)
                .background(Circle().fill(Edge.text))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .buttonRepeatBehavior(.enabled)
        .accessibilityLabel(label)
    }

    private static let utc = TimeZone(identifier: "UTC") ?? .gmt

    /// A time as a Date on a fixed day in UTC, so the picker shows the wall-clock time unchanged.
    private static func date(_ time: LocalTime, set: @escaping (LocalTime) -> Void) -> Binding<Date> {
        Binding(
            get: { Date(timeIntervalSinceReferenceDate: TimeInterval(time.minutesSinceMidnight * 60)) },
            set: { date in
                let minutes = (Int(date.timeIntervalSinceReferenceDate / 60) % 1_440 + 1_440) % 1_440
                set(LocalTime(hour: minutes / 60, minute: minutes % 60))
            })
    }
}

/// Seven day buttons, in the order of the user's week.
private struct DayPills: View {
    let days: Weekdays
    let toggle: (Weekdays) -> Void
    @FocusState private var focused: Int?

    var body: some View {
        let first = Calendar.current.firstWeekday - 1
        HStack(spacing: 6) {
            ForEach((0..<7).map { (first + $0) % 7 }, id: \.self) { index in
                let day = Weekdays(rawValue: 1 << index)
                let on = days.contains(day)
                Button { toggle(day) } label: {
                    Text(RuleDraft.shortDayNames[index].prefix(2))
                        .font(Edge.body(Edge.windowBody, .semibold))
                        .foregroundStyle(on ? Edge.curveOverSun : Edge.text)
                        .frame(maxWidth: .infinity, minHeight: Edge.minHit)
                        .background(Capsule(style: .circular).fill(on ? Edge.sun : Color.clear))
                        .overlay(Capsule(style: .circular).strokeBorder(on ? Edge.sun : Edge.secondaryText, lineWidth: 2))
                        .contentShape(Capsule(style: .circular))
                }
                .buttonStyle(.plain)
                .focused($focused, equals: index)
                .focusEffectDisabled()
                .edgeFocusRing(focused == index, radius: 22)
                .accessibilityLabel(RuleDraft.dayNames[index])
                .accessibilityAddTraits(on ? [.isSelected] : [])
            }
        }
    }
}
