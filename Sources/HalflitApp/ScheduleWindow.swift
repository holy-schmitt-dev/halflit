import AppKit
import SwiftUI

/// The Schedule window (docs/SPEC.md 4.1): a row of section names beside the window buttons, and one
/// section below it, in the design in docs/DESIGN.md.
struct ScheduleWindow: View {
    static let id = "schedule"

    enum Section: String, CaseIterable, Identifiable {
        case schedule = "Schedule"
        case looks = "Looks"
        case hold = "Hold"
        case settings = "Settings"

        var id: String { rawValue }
    }

    let model: AppModel
    @State var section = Section.schedule
    @FocusState private var focused: Section?
    @Environment(\.edgeColors) private var colors

    /// Two columns of rules and editor need this much; the other sections' columns need less.
    private static let wideWidth: CGFloat = 980
    private static let columnsWidth: CGFloat = 860

    var body: some View {
        GeometryReader { geo in
            VStack(alignment: .leading, spacing: 0) {
                navigation(titleBar: geo.safeAreaInsets.top)
                GeometryReader { area in
                    TimelineView(.everyMinute) { _ in
                        ScrollView { content(width: geo.size.width, height: area.size.height) }
                    }
                }
            }
            .ignoresSafeArea(edges: .top)
        }
        .font(Edge.body(Edge.windowBody))
        .foregroundStyle(Edge.text)
        .background(Edge.background)
        .frame(minWidth: 720, minHeight: 520)
        .onAppear { model.scheduleWindowOpened() }
        .onDisappear {
            model.clearOutcome()
            model.scheduleWindowClosed()
        }
    }

    @ViewBuilder private func content(width: CGFloat, height: CGFloat) -> some View {
        switch section {
        case .schedule:
            EdgeScheduleSection(model: model, isWide: width >= Self.wideWidth)
        case .looks:
            EdgeLooksSection(model: model, width: width, minHeight: height)
        case .hold:
            EdgeHoldSection(model: model, isWide: width >= Self.columnsWidth)
        case .settings:
            EdgeSettingsSection(model: model, isWide: width >= Self.columnsWidth, minHeight: height)
        }
    }

    /// The section names, level with the window buttons when they sit in a title bar.
    private func navigation(titleBar: CGFloat) -> some View {
        HStack(spacing: 28) {
            ForEach(Section.allCases) { item in
                let on = item == section
                Button { section = item } label: {
                    Text(item.rawValue)
                        .font(Edge.body(Edge.windowBody, on ? .semibold : .medium))
                        .foregroundStyle(on ? colors.accent : Edge.text)
                        .frame(height: max(titleBar, 28))
                        .frame(minHeight: Edge.minHit, alignment: .top)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focused($focused, equals: item)
                .focusEffectDisabled()
                .edgeFocusRing(focused == item)
                .accessibilityAddTraits(on ? [.isSelected] : [])
            }
            Spacer(minLength: 0)
        }
        // Clear of the window buttons.
        .padding(.leading, 96)
        .background { Color.clear.contentShape(Rectangle()).gesture(WindowDragGesture()) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Sections")
    }
}
