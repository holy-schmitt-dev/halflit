import HalflitHooks
import SchedulerCore
import SwiftUI

// The custom controls of the "edge is the control" design (docs/DESIGN.md "Custom controls"), and the
// pure layout logic behind them.

// MARK: - Day field layout (pure, tested)

/// Which appearance a day field edge switches to.
enum EdgeSide: Hashable, Sendable {
    case light, dark

    var name: String { self == .light ? "Light" : "Dark" }
}

/// One edge of the day field: the rule that switches the appearance at that point of the day.
struct FieldEdge: Identifiable, Hashable, Sendable {
    let id: UUID
    let side: EdgeSide
    /// 0 at local midnight, 1 at the next.
    let fraction: Double
    /// "7:11 AM".
    let time: String
    /// "at sunrise", "20 min before sunset", "fixed time".
    let anchor: String
    /// False for a solar rule using its fallback time today.
    let isAdjustable: Bool
}

/// Where the sun fill, the now dot and the edges sit on the day field, from today's Day Strip.
struct DayFieldLayout: Hashable, Sendable {
    var light: FieldEdge?
    var dark: FieldEdge?
    /// The appearance the schedule wants at the start of the day; nil when no rule sets it.
    var startAppearance: Appearance?
    var nowFraction: Double
    /// Solar elevation samples across the day, as (fraction, degrees). Empty with no location.
    var elevations: [(fraction: Double, elevation: Double)]

    static func == (a: DayFieldLayout, b: DayFieldLayout) -> Bool {
        a.light == b.light && a.dark == b.dark && a.startAppearance == b.startAppearance
            && a.nowFraction == b.nowFraction && a.elevations.map(\.fraction) == b.elevations.map(\.fraction)
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(light)
        hasher.combine(dark)
        hasher.combine(nowFraction)
    }

    init(strip: DayStripModel) {
        func edge(_ side: EdgeSide, _ appearance: Appearance) -> FieldEdge? {
            let candidates = strip.chips.filter { chip in
                strip.rules.first { $0.id == chip.id }?.scene.appearance == appearance
            }
            guard let chip = candidates.first else { return nil }
            let trigger = strip.rules.first { $0.id == chip.id }?.trigger
            return FieldEdge(id: chip.id, side: side, fraction: chip.fraction, time: chip.time,
                             anchor: chip.isAdjustable ? trigger.map(PopoverHeadline.anchor) ?? chip.anchor : chip.anchor,
                             isAdjustable: chip.isAdjustable)
        }
        light = edge(.light, .light)
        dark = edge(.dark, .dark)
        startAppearance = DesiredState.evaluate(rules: strip.rules, location: strip.location, timeZone: strip.timeZone,
                                                now: strip.start.addingTimeInterval(1)).scene.appearance
        nowFraction = strip.nowFraction
        elevations = strip.samples.map { ($0.fraction, $0.elevation) }
    }

    /// The stretches of the day that are sun, as fractions from 0 to 1.
    var litRanges: [ClosedRange<Double>] {
        switch (light?.fraction, dark?.fraction) {
        case let (l?, d?):
            if l <= d { return l < d ? [l...d] : [] }
            var ranges: [ClosedRange<Double>] = []
            if d > 0 { ranges.append(0...d) }
            if l < 1 { ranges.append(l...1) }
            return ranges
        case let (l?, nil):
            return l < 1 ? [l...1] : []
        case let (nil, d?):
            return d > 0 ? [0...d] : []
        case (nil, nil):
            return startAppearance == .light ? [0...1] : []
        }
    }

    func isLit(at fraction: Double) -> Bool { litRanges.contains { $0.contains(fraction) } }

    var edges: [FieldEdge] { [light, dark].compactMap { $0 } }

    /// "Now 3:22 PM. Light at 7:11 AM, Dark at 4:00 PM."
    var accessibilitySummary: String {
        let parts = edges.sorted { $0.fraction < $1.fraction }.map { "\($0.side.name) at \($0.time)" }
        return parts.isEmpty ? "No light or dark switches today" : parts.joined(separator: ", ")
    }
}

/// How tall a day field is, where its horizon sits and how thick its curve is.
struct DayFieldSize: Hashable, Sendable {
    let height: CGFloat
    let horizon: CGFloat
    let lineWidth: CGFloat

    static let popover = DayFieldSize(height: 148, horizon: 62, lineWidth: 1.5)
    static let window = DayFieldSize(height: 280, horizon: 110, lineWidth: 2)
}

/// The y of the solar curve on a day field.
enum DayFieldGeometry {
    static let height = DayFieldSize.popover.height
    /// The curve stays this far from the top and bottom.
    static let margin: CGFloat = 6

    /// Elevation 0 on the horizon, higher sun higher up, scaled so the day's highest and lowest sun
    /// fit the field.
    static func y(elevation: Double, maxElevation: Double, minElevation: Double, size: DayFieldSize = .popover) -> CGFloat {
        let horizon = size.horizon
        let above = horizon - margin
        let below = size.height - horizon - margin
        if elevation >= 0 {
            let top = max(maxElevation, 1)
            return horizon - CGFloat(min(elevation / top, 1)) * above
        }
        let bottom = min(minElevation, -1)
        return horizon + CGFloat(min(elevation / bottom, 1)) * below
    }

    /// While a switch is held, the band from the edge that was due to now, if now is past it.
    static func heldBand(due: Double?, now: Double) -> ClosedRange<Double>? {
        guard let due, now > due else { return nil }
        return due...now
    }
}

// MARK: - Day field

/// The day field: night, the sun fill between the edges, the solar curve, a white dot at now, and a
/// draggable handle on each edge.
struct DayField: View {
    let layout: DayFieldLayout
    var nightColor = Edge.night
    /// The edge a held switch was due at; the band from it to now is striped.
    var heldDue: Double?
    /// Shows the first-run dashed lines instead of edges.
    var isFirstRun = false
    /// Reports an edge while it is dragged. The caller passes back a layout with the edge moved, so its
    /// time, the sun fill and the countdown all follow the pointer.
    var drag: ((FieldEdge, Double) -> Void)?
    /// Moves an edge to a fraction of the day (end of a drag).
    var move: ((FieldEdge, Double) -> Void)?
    /// Moves an edge by minutes (arrow keys, VoiceOver).
    var nudge: ((FieldEdge, Int) -> Void)?

    private static let space = "dayField"

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            ZStack(alignment: .topLeading) {
                if isFirstRun {
                    nightColor
                    dashedLines(width: width)
                } else {
                    DayFieldBackdrop(layout: layout, nightColor: nightColor, heldDue: heldDue)
                    ForEach(layout.edges) { edge in
                        labels(edge, width: width)
                        if edge.isAdjustable, move != nil || nudge != nil {
                            handle(edge, width: width)
                        } else {
                            handleShape.position(x: edge.fraction * width, y: 74).accessibilityHidden(true)
                        }
                    }
                }
            }
        }
        .frame(height: DayFieldGeometry.height)
        .coordinateSpace(.named(Self.space))
        .clipped()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Today's day field")
        .accessibilityValue(layout.accessibilitySummary)
    }

    private func handle(_ edge: FieldEdge, width: CGFloat) -> some View {
        EdgeHandle(label: "\(edge.side.name) at \(edge.time), \(edge.anchor.lowercasedFirst)", fraction: edge.fraction,
                   width: width, height: DayFieldGeometry.height, space: Self.space,
                   drag: { drag?(edge, $0) }, move: { move?(edge, $0) }, nudge: { nudge?(edge, $0) }) { handleShape }
    }

    private var handleShape: some View {
        RoundedRectangle(cornerRadius: 5, style: .continuous)
            .fill(Edge.handle)
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).stroke(Edge.handleOutline, lineWidth: 3))
            .frame(width: 10, height: 36)
    }

    /// The light time sits left of its edge, the dark time right of its edge. Near an end of the day,
    /// where it would be cut off, it moves to the other side.
    @ViewBuilder private func labels(_ edge: FieldEdge, width: CGFloat) -> some View {
        let x = CGFloat(edge.fraction) * width
        let room: CGFloat = 12 + 60
        let onLeft = edge.side == .light ? x >= room : x + room > width
        let middle = Double((x + (onLeft ? -room / 2 : room / 2)) / width)
        Text(edge.time)
            .font(Edge.body(12, .medium))
            .foregroundStyle(layout.isLit(at: middle) ? Edge.curveOverSun : Edge.fieldLabel)
            .fixedSize()
            .padding(.top, 12)
            .frame(width: width, alignment: onLeft ? .trailing : .leading)
            .offset(x: onLeft ? x - 12 - width : x + 12)
            .accessibilityHidden(true)
    }

    private func dashedLines(width: CGFloat) -> some View {
        Path { path in
            for x in [108.0, 245.0] {
                path.move(to: CGPoint(x: x / 360 * width, y: 0))
                path.addLine(to: CGPoint(x: x / 360 * width, y: DayFieldGeometry.height))
            }
        }
        .stroke(Edge.sun, style: StrokeStyle(lineWidth: 2, dash: [6, 7]))
        .accessibilityHidden(true)
    }
}

/// What every day field draws behind its edges: night, the sun fill, the held band, the solar curve,
/// the horizon and a white dot at now.
struct DayFieldBackdrop: View {
    let layout: DayFieldLayout
    let nightColor: Color
    var heldDue: Double?
    var size = DayFieldSize.popover

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            ZStack(alignment: .topLeading) {
                nightColor
                fills(width: width)
                curve(width: width)
                horizon(width: width)
                nowDot(width: width)
            }
        }
        .frame(height: size.height)
    }

    private var litRanges: [ClosedRange<Double>] { layout.litRanges }

    private func fills(width: CGFloat) -> some View {
        ForEach(Array(litRanges.enumerated()), id: \.offset) { _, range in
            Rectangle().fill(Edge.sun)
                .frame(width: CGFloat(range.upperBound - range.lowerBound) * width)
                .offset(x: CGFloat(range.lowerBound) * width)
        }
        .overlay(alignment: .topLeading) {
            if let band = DayFieldGeometry.heldBand(due: heldDue, now: layout.nowFraction) {
                HeldStripes()
                    .frame(width: CGFloat(band.upperBound - band.lowerBound) * width)
                    .offset(x: CGFloat(band.lowerBound) * width)
            }
        }
    }

    private func curvePath(width: CGFloat) -> Path {
        var path = Path()
        let samples = layout.elevations
        guard samples.count > 1 else { return path }
        let maxE = samples.map(\.elevation).max() ?? 1
        let minE = samples.map(\.elevation).min() ?? -1
        for (index, sample) in samples.enumerated() {
            let point = CGPoint(x: CGFloat(sample.fraction) * width,
                                y: DayFieldGeometry.y(elevation: sample.elevation, maxElevation: maxE, minElevation: minE,
                                                      size: size))
            if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        return path
    }

    private func curve(width: CGFloat) -> some View {
        let path = curvePath(width: width)
        return ZStack(alignment: .topLeading) {
            path.stroke(Edge.curveOverNight, lineWidth: size.lineWidth)
            path.stroke(Edge.curveOverSun, lineWidth: size.lineWidth)
                .mask(alignment: .topLeading) {
                    ZStack(alignment: .topLeading) {
                        ForEach(Array(litRanges.enumerated()), id: \.offset) { _, range in
                            Rectangle()
                                .frame(width: CGFloat(range.upperBound - range.lowerBound) * width)
                                .offset(x: CGFloat(range.lowerBound) * width)
                        }
                    }
                }
        }
        .accessibilityHidden(true)
    }

    private func horizon(width: CGFloat) -> some View {
        Path { path in
            path.move(to: CGPoint(x: 0, y: size.horizon))
            path.addLine(to: CGPoint(x: width, y: size.horizon))
        }
        .stroke(Edge.curveOverNight, style: StrokeStyle(lineWidth: 1, dash: [1, 5]))
        .accessibilityHidden(true)
    }

    private func nowDot(width: CGFloat) -> some View {
        let samples = layout.elevations
        let y: CGFloat
        if samples.isEmpty {
            y = size.horizon
        } else {
            let elevation = interpolatedElevation(at: layout.nowFraction)
            y = DayFieldGeometry.y(elevation: elevation, maxElevation: samples.map(\.elevation).max() ?? 1,
                                   minElevation: samples.map(\.elevation).min() ?? -1, size: size)
        }
        return Circle().fill(Edge.handle)
            .overlay(Circle().strokeBorder(Edge.handleOutline, lineWidth: 3))
            .frame(width: 18, height: 18)
            .position(x: min(max(CGFloat(layout.nowFraction) * width, 9), width - 9), y: y)
            .accessibilityHidden(true)
    }

    private func interpolatedElevation(at fraction: Double) -> Double {
        let samples = layout.elevations
        guard let upper = samples.firstIndex(where: { $0.fraction >= fraction }) else { return samples.last?.elevation ?? 0 }
        guard upper > 0 else { return samples[0].elevation }
        let a = samples[upper - 1], b = samples[upper]
        let span = b.fraction - a.fraction
        return span > 0 ? a.elevation + (b.elevation - a.elevation) * (fraction - a.fraction) / span : a.elevation
    }
}

/// A grip on a day field, in a 44 pt wide hit area as tall as the field. Drag it, or focus it and use
/// the left and right arrow keys.
struct EdgeHandle<Grip: View>: View {
    /// What VoiceOver reads: "Dark at 4:00 PM, 20 min before sunset".
    let label: String
    let fraction: Double
    /// The field's size and coordinate space.
    let width: CGFloat
    let height: CGFloat
    let space: String
    /// Called on mouse down, before any movement.
    var press: () -> Void = {}
    /// Reports the fraction while dragging; `move` reports the last one on release.
    let drag: (Double) -> Void
    let move: (Double) -> Void
    /// Moves by minutes (arrow keys, VoiceOver).
    let nudge: (Int) -> Void
    @ViewBuilder let grip: Grip

    /// The last grab with the pointer. The focus ring is for the keyboard, so it stays hidden after a
    /// grab until a key is used.
    @State private var grab: Grab?
    @FocusState private var focused: Bool

    private struct Grab {
        let fraction: Double
        let start: CGPoint
        var moved = false
        var isDown = true
    }

    var body: some View {
        // Not a Button: its own press handling would keep the drag from reporting until release.
        grip
            .frame(width: Edge.minHit, height: height)
            .contentShape(Rectangle())
            .edgeFocusRing(focused && grab == nil, radius: 6)
            .focusable()
            .focused($focused)
            .focusEffectDisabled()
            .onKeyPress(.leftArrow) { grab = nil; nudge(-StripEdit.snapMinutes); return .handled }
            .onKeyPress(.rightArrow) { grab = nil; nudge(StripEdit.snapMinutes); return .handled }
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named(space))
                .onChanged { value in
                    if grab?.isDown != true || grab?.start != value.startLocation {
                        grab = Grab(fraction: fraction, start: value.startLocation)
                        press()
                    }
                    if value.translation.width != 0 { grab?.moved = true }
                    if grab?.moved == true { drag(dragged(value)) }
                }
                .onEnded { value in
                    // A click that never moved changes nothing.
                    if grab?.moved == true { move(dragged(value)) }
                    grab?.isDown = false
                })
            // The first grab works on a window that is not in front, as the buttons beside it do.
            .allowsWindowActivationEvents(true)
            .onChange(of: focused) { if !focused, grab?.isDown != true { grab = nil } }
            .position(x: CGFloat(fraction) * width, y: height / 2)
            .accessibilityLabel(label)
            .accessibilityHint("Use the left and right arrow keys to move it.")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: nudge(StripEdit.snapMinutes)
                case .decrement: nudge(-StripEdit.snapMinutes)
                @unknown default: break
                }
            }
    }

    /// Where a drag puts the edge: it moves as far as the pointer does, so grabbing the handle off
    /// center does not make it jump.
    private func dragged(_ value: DragGesture.Value) -> Double {
        (grab?.fraction ?? fraction) + Double(value.translation.width / width)
    }
}

/// Lays views out in rows, starting a new row when one is full.
struct FlowLayout: Layout {
    var spacing: CGFloat = 20
    var lineSpacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let frames = frames(width: proposal.width ?? .infinity, subviews: subviews)
        return CGSize(width: frames.map(\.maxX).max() ?? 0, height: frames.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, frame) in zip(subviews, frames(width: bounds.width, subviews: subviews)) {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: .unspecified)
        }
    }

    private func frames(width: CGFloat, subviews: Subviews) -> [CGRect] {
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0
        return subviews.map { subview in
            let size = subview.sizeThatFits(.unspecified)
            // Half a point of slack, so rounding does not wrap a row that fits.
            if x > 0, x + size.width > width + 0.5 {
                x = 0
                y += rowHeight + lineSpacing
                rowHeight = 0
            }
            defer {
                x += size.width + spacing
                rowHeight = max(rowHeight, size.height)
            }
            return CGRect(origin: CGPoint(x: x, y: y), size: size)
        }
    }
}

/// The held band: diagonal stripes of sun and darker gold.
struct HeldStripes: View {
    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Edge.sun))
            let step: CGFloat = 12 * 1.414
            var x = -size.height
            while x < size.width + size.height {
                var stripe = Path()
                stripe.move(to: CGPoint(x: x, y: size.height))
                stripe.addLine(to: CGPoint(x: x + size.height, y: 0))
                context.stroke(stripe, with: .color(Edge.heldStripe), lineWidth: 6 * 1.414 / 2)
                x += step
            }
        }
        .accessibilityHidden(true)
    }
}

extension String {
    var lowercasedFirst: String { prefix(1).lowercased() + dropFirst() }
}

// MARK: - Phase buttons

/// Light / Auto / Dark as discs: a full sun disc, a half-lit disc, a night disc. The selected one gets
/// an outer ring and a heavier label.
struct PhaseButtons: View {
    let selection: AppearanceMode
    let pick: (AppearanceMode) -> Void
    @FocusState private var focused: AppearanceMode?

    var body: some View {
        HStack(spacing: 8) {
            ForEach([AppearanceMode.light, .auto, .dark]) { mode in
                button(mode)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Appearance")
    }

    private func button(_ mode: AppearanceMode) -> some View {
        let on = selection == mode
        return Button { pick(mode) } label: {
            VStack(spacing: 10) {
                PhaseDisc(mode: mode, selected: on)
                Text(mode.title)
                    .font(Edge.body(14, on ? .semibold : .regular))
                    .foregroundStyle(Edge.text)
            }
            .frame(maxWidth: .infinity, minHeight: Edge.minHit)
            .contentShape(RoundedRectangle(cornerRadius: Edge.Radius.phase, style: .continuous))
        }
        .buttonStyle(.plain)
        .focused($focused, equals: mode)
        .focusEffectDisabled()
        .edgeFocusRing(focused == mode, radius: Edge.Radius.phase)
        .help(mode.help)
        .accessibilityLabel(mode.title)
        .accessibilityHint(mode.help)
        .accessibilityAddTraits(on ? [.isSelected] : [])
    }
}

struct PhaseDisc: View {
    let mode: AppearanceMode
    let selected: Bool

    var body: some View {
        ZStack {
            Circle().strokeBorder(selected ? Edge.text : Color.clear, lineWidth: 3)
                .frame(width: 76, height: 76)
            Circle().fill(mode == .light ? Edge.sun : Edge.night)
                .overlay(Circle().strokeBorder(Edge.text, lineWidth: 1.5))
                .frame(width: 56, height: 56)
            if mode == .auto {
                HalfDisc().fill(Edge.sun).frame(width: 56, height: 56)
            }
        }
        .frame(width: 76, height: 76)
        .accessibilityHidden(true)
    }
}

/// The right half of a disc.
struct HalfDisc: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addArc(center: CGPoint(x: rect.midX, y: rect.midY), radius: rect.width / 2,
                    startAngle: .degrees(-90), endAngle: .degrees(90), clockwise: false)
        path.closeSubpath()
        return path
    }
}

// MARK: - Disc toggle

/// A disc that is filled when on and outlined when off. Exposed as a toggle.
struct DiscToggle: View {
    let title: String
    @Binding var isOn: Bool
    @FocusState private var focused: Bool

    var body: some View {
        Button { isOn.toggle() } label: {
            HStack(spacing: 12) {
                Circle()
                    .fill(isOn ? Edge.text : Color.clear)
                    .overlay(Circle().strokeBorder(Edge.text, lineWidth: 2))
                    .frame(width: 24, height: 24)
                Text(title).font(Edge.body(15, isOn ? .medium : .regular)).foregroundStyle(Edge.text)
                Spacer(minLength: 0)
            }
            .frame(minHeight: Edge.minHit)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focused($focused)
        .focusEffectDisabled()
        .edgeFocusRing(focused)
        .accessibilityRepresentation {
            Toggle(title, isOn: $isOn)
        }
    }
}

// MARK: - Bar slider

/// 20 rising bars in 5% steps. Arrow keys and VoiceOver adjust it; clicking or dragging sets it.
struct BarSlider: View {
    let title: String
    /// 0 to 100.
    @Binding var value: Int
    @FocusState private var focused: Bool

    static let bars = 20

    static func snap(_ percent: Double) -> Int {
        Int((min(max(percent, 0), 100) / 5).rounded()) * 5
    }

    private var lit: Int { Self.snap(Double(value)) / 5 }

    var body: some View {
        GeometryReader { geo in
            HStack(alignment: .bottom, spacing: 4) {
                ForEach(0..<Self.bars, id: \.self) { index in
                    RoundedRectangle(cornerRadius: 2)
                        .fill(index < lit ? Edge.text : Edge.divider)
                        .frame(height: 12 + CGFloat(index) * (32 / CGFloat(Self.bars - 1)))
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(height: geo.size.height, alignment: .bottom)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value = Self.snap(Double($0.location.x / geo.size.width) * 100) })
        }
        .frame(height: Edge.minHit)
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .edgeFocusRing(focused)
        .onKeyPress(.leftArrow) { value = Self.snap(Double(value - 5)); return .handled }
        .onKeyPress(.downArrow) { value = Self.snap(Double(value - 5)); return .handled }
        .onKeyPress(.rightArrow) { value = Self.snap(Double(value + 5)); return .handled }
        .onKeyPress(.upArrow) { value = Self.snap(Double(value + 5)); return .handled }
        .accessibilityElement()
        .accessibilityLabel(title)
        .accessibilityValue("\(Self.snap(Double(value)))%")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: value = Self.snap(Double(value + 5))
            case .decrement: value = Self.snap(Double(value - 5))
            @unknown default: break
            }
        }
    }
}

// MARK: - Word picker

/// Plain words; the selected one is heavier with a 3 pt underline.
struct WordPicker<Option: Hashable & Identifiable>: View {
    let title: String
    let options: [Option]
    let name: (Option) -> String
    @Binding var selection: Option
    @FocusState private var focused: Option?

    var body: some View {
        FlowLayout {
            ForEach(options) { option in
                let on = option == selection
                Button { selection = option } label: {
                    Text(name(option))
                        .font(Edge.body(15, on ? .semibold : .regular))
                        .foregroundStyle(on ? Edge.text : Edge.secondaryText)
                        .padding(.bottom, 6)
                        .overlay(alignment: .bottom) {
                            Rectangle().fill(on ? Edge.text : Color.clear).frame(height: 3)
                        }
                        .frame(minHeight: Edge.minHit)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focused($focused, equals: option)
                .focusEffectDisabled()
                .edgeFocusRing(focused == option)
                .accessibilityAddTraits(on ? [.isSelected] : [])
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}

// MARK: - Buttons

/// A fully round, filled button: ink on the background, or sun with ink text.
struct PillButtonStyle: ButtonStyle {
    enum Kind { case ink, sun }
    var kind: Kind = .ink
    var height: CGFloat = 52

    func makeBody(configuration: Configuration) -> some View {
        PillLabel(configuration: configuration, kind: kind, height: height)
    }

    private struct PillLabel: View {
        let configuration: ButtonStyleConfiguration
        let kind: Kind
        let height: CGFloat
        @Environment(\.isFocused) private var focused

        var body: some View {
            configuration.label
                .font(Edge.body(14, .semibold))
                .foregroundStyle(kind == .sun ? Theme.color(Edge.curveOverSunRGB) : Edge.background)
                .frame(maxWidth: .infinity, minHeight: height)
                .background(Capsule(style: .circular).fill(kind == .sun ? Edge.sun : Edge.text))
                .opacity(configuration.isPressed ? 0.8 : 1)
                .contentShape(Capsule(style: .circular))
                .edgeFocusRing(focused, radius: height / 2)
        }
    }
}

/// A plain text button, semibold, at least 44 pt tall.
struct PlainEdgeButtonStyle: ButtonStyle {
    var color = Edge.text

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Edge.body(14, .semibold))
            .foregroundStyle(color)
            .frame(minHeight: Edge.minHit)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}
