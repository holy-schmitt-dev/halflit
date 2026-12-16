import HalflitHooks
import SchedulerCore
import SwiftUI

// The Hold section in the "edge is the control" design (docs/design/Hold.dc.html): what makes a
// switch wait, for how long, and what happens to changes made by hand.

/// One choice for the maximum hold; nil seconds is "No limit".
struct HoldLimit: Hashable, Identifiable {
    let seconds: TimeInterval?

    var id: Self { self }
    var name: String { AppModel.maxHoldName(seconds) }

    var explanation: String {
        seconds == nil ? "The switch waits as long as one of these is on."
            : "After \(name), the switch applies even if one of these is still on."
    }
}

struct EdgeHoldSection: View {
    let model: AppModel
    /// Puts the signals and the settings side by side.
    let isWide: Bool
    @Environment(\.edgeColors) private var colors

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            HoldExample()
            let layout = isWide ? AnyLayout(HStackLayout(alignment: .top, spacing: 64))
                : AnyLayout(VStackLayout(alignment: .leading, spacing: 32))
            layout {
                signals.frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: 36) {
                    limit
                    byHand
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(32)
        }
    }

    private var header: some View {
        let layout = isWide ? AnyLayout(HStackLayout(alignment: .bottom, spacing: 32))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
        return layout {
            Text("Don't interrupt")
                .font(Edge.display(Edge.windowTitle))
                .tracking(Edge.displayTracking(Edge.windowTitle))
                .accessibilityAddTraits(.isHeader)
            if isWide { Spacer(minLength: 0) }
            Text("Halflit holds a switch while one of these is on, and applies it when it ends.")
                .foregroundStyle(colors.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 380, alignment: .leading)
                .padding(.bottom, 12)
        }
        .padding(EdgeInsets(top: 12, leading: 32, bottom: 16, trailing: 32))
    }

    private var signals: some View {
        VStack(spacing: 0) {
            ForEach(GuardSignal.allCases, id: \.self) { signal in
                let on = model.config.guardSettings.enabled.contains(signal)
                DiscToggle(title: signal.displayName, detail: on ? "On" : "Off", font: Edge.display(Edge.ruleName),
                           minHeight: 64, label: "Hold switches for \(signal.displayName)",
                           isOn: Binding(get: { on }, set: { model.setGuardSignal(signal, enabled: $0) }))
                    .overlay(alignment: .bottom) { Rectangle().fill(colors.divider).frame(height: 1) }
            }
        }
    }

    private var limit: some View {
        let current = HoldLimit(seconds: model.config.guardPolicy.maxDeferral)
        return VStack(alignment: .leading, spacing: 4) {
            EdgeSectionTitle("Hold for up to")
            WordPicker(title: "Hold for up to",
                       options: AppModel.maxHoldChoices(including: current.seconds).map { HoldLimit(seconds: $0) },
                       name: \.name, selection: Binding(get: { current }, set: { model.setMaxHold($0.seconds) }))
            Text(current.explanation)
                .foregroundStyle(colors.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
        }
    }

    private var byHand: some View {
        let on = model.config.detectsManualChanges
        return VStack(alignment: .leading, spacing: 4) {
            EdgeSectionTitle("Changes you make by hand")
            DiscToggle(title: "Keep my change until the next switch", detail: on ? "On" : "Off", minHeight: 56,
                       isOn: Binding(get: { on }, set: { model.setDetectsManualChanges($0) }))
            Text("When you switch light or dark mode yourself, Halflit leaves it until the schedule's next switch.")
                .foregroundStyle(colors.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A held switch, drawn as a day field: light, striped while a call runs past the switch, then dark.
private struct HoldExample: View {
    private static let four = StatusText.clock(LocalTime(hour: 16, minute: 0))
    private static let ended = StatusText.clock(LocalTime(hour: 16, minute: 25))

    var body: some View {
        GeometryReader { geo in
            let held = max(geo.size.width * 0.24, 120)
            let light = (geo.size.width - held) * 48 / 76
            ZStack(alignment: .topLeading) {
                Edge.sun
                HeldStripes(stripe: Edge.holdExampleStripe, width: 10)
                    .frame(width: held)
                    .overlay(alignment: .leading) {
                        Line().stroke(Edge.curveOverSun, style: StrokeStyle(lineWidth: 2, dash: [6, 4])).frame(width: 2)
                    }
                    .offset(x: light)
                Edge.night.frame(width: geo.size.width - light - held).offset(x: light + held)
                Text("Light").foregroundStyle(Edge.curveOverSun).offset(x: 32, y: 20)
                Text("Held: call")
                    .font(Edge.body(14, .semibold))
                    .foregroundStyle(Theme.color(EdgePalette.light.background))
                    .padding(.horizontal, 12)
                    .frame(height: 28)
                    .background(Capsule().fill(Edge.curveOverSun))
                    .offset(x: light + 16, y: 18)
                Text("Dark").foregroundStyle(Theme.color(EdgePalette.dark.text)).offset(x: light + held + 16, y: 20)
                Text("A \(Self.four) switch waits for your call to end")
                    .font(Edge.body(Edge.windowBody))
                    .foregroundStyle(Edge.curveOverSun)
                    .offset(x: 32, y: 180 - 16 - 20)
            }
            .font(Edge.body(Edge.windowBody, .semibold))
        }
        .frame(height: 180)
        .clipped()
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isImage)
        .accessibilityLabel("Example: a \(Self.four) switch to dark held during a call, applied when the call ends at \(Self.ended)")
    }

    private struct Line: Shape {
        func path(in rect: CGRect) -> Path {
            Path { $0.move(to: CGPoint(x: rect.midX, y: 0)); $0.addLine(to: CGPoint(x: rect.midX, y: rect.maxY)) }
        }
    }
}
