import AppKit
import SwiftUI

/// The Schedule window (docs/SPEC.md 4.1): native macOS toolbar tabs, an icon with its label under it,
/// for Schedule, Looks, Hold and Settings, and one section below the toolbar.
struct ScheduleWindow: View {
    static let id = "schedule"

    enum Section: String, CaseIterable, Identifiable {
        case schedule = "Schedule"
        case looks = "Looks"
        case hold = "Hold"
        case settings = "Settings"

        var id: String { rawValue }

        /// The SF Symbol on the tab.
        var symbol: String {
            switch self {
            case .schedule: "calendar"
            case .looks: "circle.lefthalf.filled"
            case .hold: "hand.raised"
            case .settings: "gearshape"
            }
        }

        var toolbarID: NSToolbarItem.Identifier { NSToolbarItem.Identifier("halflit.section.\(rawValue)") }

        init?(toolbarID: NSToolbarItem.Identifier) {
            guard let match = Self.allCases.first(where: { $0.toolbarID == toolbarID }) else { return nil }
            self = match
        }
    }

    let model: AppModel
    @State var section = Section.schedule

    /// Two columns of rules and editor need this much; the other sections' columns need less.
    private static let wideWidth: CGFloat = 980
    private static let columnsWidth: CGFloat = 860

    var body: some View {
        GeometryReader { geo in
            TimelineView(.everyMinute) { _ in
                ScrollView { content(width: geo.size.width, height: geo.size.height) }
            }
        }
        .font(Edge.body(Edge.windowBody))
        .foregroundStyle(Edge.text)
        .background(Edge.background)
        .background(SectionToolbar(section: $section))
        .background(sectionShortcuts)
        .navigationTitle(section.rawValue)
        .frame(minWidth: 720, minHeight: 520)
        .edgeNoSystemFocusEffect()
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

    /// Cmd-1 to Cmd-4 switch sections.
    private var sectionShortcuts: some View {
        ZStack {
            ForEach(Array(Section.allCases.enumerated()), id: \.element) { index, item in
                Button(item.rawValue) { section = item }
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: .command)
            }
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }
}

/// Puts the native preference-style toolbar on the window: selectable items with the standard
/// selection highlight, centered like Safari and Mail settings.
private struct SectionToolbar: NSViewRepresentable {
    @Binding var section: ScheduleWindow.Section

    func makeCoordinator() -> Coordinator { Coordinator(section: $section) }

    func makeNSView(context: Context) -> NSView {
        let view = HostView()
        view.coordinator = context.coordinator
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        context.coordinator.section = $section
        DispatchQueue.main.async {
            context.coordinator.install(on: view.window)
            context.coordinator.syncSelection()
        }
    }

    /// Installs the toolbar once the view is in its window, whenever that happens.
    final class HostView: NSView {
        weak var coordinator: Coordinator?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.coordinator?.install(on: self.window)
            }
        }
    }

    @MainActor final class Coordinator: NSObject, NSToolbarDelegate {
        var section: Binding<ScheduleWindow.Section>
        private weak var toolbar: NSToolbar?

        init(section: Binding<ScheduleWindow.Section>) { self.section = section }

        func install(on window: NSWindow?) {
            guard let window else { return }
            window.toolbarStyle = .preference
            if window.toolbar?.identifier != Self.identifier {
                let bar = NSToolbar(identifier: Self.identifier)
                bar.delegate = self
                bar.displayMode = .iconAndLabel
                bar.allowsUserCustomization = false
                window.toolbar = bar
            }
            toolbar = window.toolbar
            syncSelection()
        }

        func syncSelection() {
            guard let toolbar, toolbar.selectedItemIdentifier != section.wrappedValue.toolbarID else { return }
            toolbar.selectedItemIdentifier = section.wrappedValue.toolbarID
        }

        static let identifier = NSToolbar.Identifier("halflit.sections")

        private var itemIDs: [NSToolbarItem.Identifier] { ScheduleWindow.Section.allCases.map(\.toolbarID) }

        func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
            [.flexibleSpace] + itemIDs + [.flexibleSpace]
        }

        func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
            itemIDs + [.flexibleSpace]
        }

        func toolbarSelectableItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { itemIDs }

        func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
                     willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
            guard let item = ScheduleWindow.Section(toolbarID: itemIdentifier) else { return nil }
            let toolbarItem = NSToolbarItem(itemIdentifier: itemIdentifier)
            toolbarItem.label = item.rawValue
            toolbarItem.paletteLabel = item.rawValue
            toolbarItem.image = NSImage(systemSymbolName: item.symbol, accessibilityDescription: item.rawValue)
            toolbarItem.target = self
            toolbarItem.action = #selector(select(_:))
            toolbarItem.isBordered = false
            return toolbarItem
        }

        @objc private func select(_ sender: NSToolbarItem) {
            guard let item = ScheduleWindow.Section(toolbarID: sender.itemIdentifier) else { return }
            section.wrappedValue = item
        }
    }
}

