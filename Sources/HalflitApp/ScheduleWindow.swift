import AppKit
import HalflitHooks
import SchedulerCore
import SwiftUI

/// The Schedule window (docs/SPEC.md 4.1): the Day Strip editor and the settings, in a sidebar of
/// sections. Panes are glass tinted with the sky at this moment.
struct ScheduleWindow: View {
    static let id = "schedule"

    enum Section: String, CaseIterable, Identifiable {
        case schedule = "Schedule"
        case scenes = "Scenes"
        case features = "Displays and features"
        case devThemes = "Dev themes"
        case automation = "Automation"
        case general = "General"
        case privacy = "Privacy"

        var id: String { rawValue }

        var symbol: String {
            switch self {
            case .schedule: "sun.horizon"
            case .scenes: "circle.lefthalf.filled"
            case .features: "display"
            case .devThemes: "chevron.left.forwardslash.chevron.right"
            case .automation: "hand.raised"
            case .general: "gearshape"
            case .privacy: "lock"
            }
        }
    }

    let model: AppModel
    @State private var section: Section? = .schedule

    var body: some View {
        NavigationSplitView {
            List(Section.allCases, selection: $section) { item in
                Label(item.rawValue, systemImage: item.symbol)
                    .tag(item)
                    .accessibilityLabel(item.rawValue)
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 210)
        } detail: {
            TimelineView(.everyMinute) { _ in
                let strip = model.dayStrip()
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text((section ?? .schedule).rawValue)
                            .font(Theme.title)
                            .accessibilityAddTraits(.isHeader)
                        detail(section ?? .schedule, strip: strip, sky: strip.sky(at: strip.nowFraction))
                    }
                    .padding(20)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .font(Theme.body)
        .frame(minWidth: 720, minHeight: 520)
        .onAppear { model.scheduleWindowOpened() }
        .onDisappear { model.scheduleWindowClosed() }
    }

    @ViewBuilder private func detail(_ section: Section, strip: DayStripModel, sky: SRGBColor?) -> some View {
        switch section {
        case .schedule: ScheduleSection(model: model, strip: strip, sky: sky)
        case .scenes: ScenesSection(model: model, sky: sky)
        case .features: FeaturesSection(model: model, sky: sky)
        case .devThemes: DevThemesSection(model: model, sky: sky)
        case .automation: AutomationSection(model: model, sky: sky)
        case .general: GeneralSection(model: model, sky: sky)
        case .privacy: PrivacySection(sky: sky)
        }
    }
}

/// A titled glass pane.
private struct Pane<Content: View>: View {
    let title: String?
    let sky: SRGBColor?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title {
                Text(title)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .accessibilityAddTraits(.isHeader)
            }
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(.pane, radius: Theme.Radius.pane, tint: sky)
    }
}

// MARK: - Schedule

private struct ScheduleSection: View {
    let model: AppModel
    let strip: DayStripModel
    let sky: SRGBColor?

    var body: some View {
        if !model.hasRules { FirstRunCard { model.addStarterRules() } }
        if let outcome = model.outcome { OutcomeView(outcome: outcome) { $0.open() } }
        Pane(title: nil, sky: sky) {
            DayStrip(strip: strip) { id, trigger in model.setTrigger(trigger, forRule: id) }
            Text("Drag a rule along the strip, or select it and press the Left and Right Arrow keys, to move it by 5 minutes. Hover over the sky to see what the schedule wants at that time. Nothing changes on your Mac until a rule's time comes.")
                .quietText()
                .fixedSize(horizontal: false, vertical: true)
        }
        Pane(title: "Rules", sky: sky) {
            if model.config.schedule.rules.isEmpty {
                Text("No rules yet. Halflit does not change anything until you add one.")
            } else {
                ForEach(model.config.schedule.rules) { rule in
                    Toggle(isOn: Binding(get: { rule.isEnabled }, set: { model.setRuleEnabled($0, forRule: rule.id) })) {
                        Text(StatusText.describe(rule))
                            .monospacedDigit()
                    }
                    .accessibilityLabel("\(StatusText.describe(rule)), \(rule.isEnabled ? "on" : "off")")
                    .padding(.vertical, 6)
                    .padding(.horizontal, 10)
                    .glassSurface(.pane, radius: Theme.Radius.row)
                }
            }
            Text("Other rule changes are made in config.json in ~/Library/Application Support/Halflit/ for now.")
                .quietText()
        }
        LocationPane(model: model, sky: sky)
    }
}

private struct LocationPane: View {
    static let locationSettingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices")

    let model: AppModel
    let sky: SRGBColor?
    @State private var query = ""
    @State private var latitude = ""
    @State private var longitude = ""
    @State private var manualError: String?

    var body: some View {
        Pane(title: "Location", sky: sky) {
            LabeledContent("Using", value: model.locationDescription)
                .monospacedDigit()
                .accessibilityLabel("Location in use: \(model.locationDescription)")
            if let banner = model.status().banner {
                Label(banner, systemImage: "location").accessibilityLabel("Location notice: \(banner)")
            }
            Toggle("Use my approximate location", isOn: Binding(
                get: { model.config.schedule.location.useSystemLocation },
                set: { model.setUseSystemLocation($0) }
            ))
            .tint(Theme.accent)
            Text("Used on this Mac only to calculate sunrise and sunset. Your location is never sent anywhere.")
                .quietText()
            if model.config.schedule.location.useSystemLocation, model.locationPermission == .denied {
                Text("Location access is off for Halflit, so it uses your city, your coordinates or your time zone instead.")
                if let url = Self.locationSettingsURL {
                    Button("Open Location Services Settings") { NSWorkspace.shared.open(url) }
                        .buttonStyle(.glass)
                        .accessibilityLabel("Open Location Services settings")
                }
            }

            TextField("City", text: $query, prompt: Text("Search cities"))
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel("Search cities")
            ForEach(Cities.search(query)) { city in
                Button("\(city.name), \(city.countryCode)") {
                    model.choose(city)
                    query = ""
                }
                .buttonStyle(.glass)
                .accessibilityLabel("Use \(city.name), \(city.countryCode)")
            }
            if let city = model.config.schedule.location.city {
                Button("Clear City (\(city.name))") { model.choose(nil) }
                    .buttonStyle(.glass)
                    .accessibilityLabel("Clear the city \(city.name)")
            }

            HStack {
                TextField("Latitude", text: $latitude, prompt: Text("Latitude"))
                    .accessibilityLabel("Latitude in degrees")
                TextField("Longitude", text: $longitude, prompt: Text("Longitude"))
                    .accessibilityLabel("Longitude in degrees")
                Button("Save") { saveManual() }
                    .buttonStyle(.glass)
                    .accessibilityLabel("Save latitude and longitude")
            }
            .textFieldStyle(.roundedBorder)
            .monospacedDigit()
            if let manualError { Text(manualError) }
            if model.config.schedule.location.manual != nil {
                Button("Clear Coordinates") { model.clearManual() }
                    .buttonStyle(.glass)
                    .accessibilityLabel("Clear the typed latitude and longitude")
            }
        }
    }

    private func saveManual() {
        func number(_ text: String) -> Double? {
            Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "."))
        }
        guard let lat = number(latitude), let lon = number(longitude), model.setManual(latitude: lat, longitude: lon) else {
            manualError = "Enter a latitude from -90 to 90 and a longitude from -180 to 180."
            return
        }
        manualError = nil
    }
}

// MARK: - Scenes

private struct ScenesSection: View {
    let model: AppModel
    let sky: SRGBColor?

    var body: some View {
        Pane(title: "Quick scenes", sky: sky) {
            Text("Quick scenes appear in the menu bar popover. Picking one applies it now and keeps it until the schedule's next switch.")
                .quietText()
                .fixedSize(horizontal: false, vertical: true)
            if let outcome = model.outcome { OutcomeView(outcome: outcome) { $0.open() } }
            ForEach(model.config.quickScenes) { quick in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(quick.name).font(.system(size: 13, weight: .semibold))
                        Text(StatusText.summary(quick.scene)).quietText()
                    }
                    Spacer()
                    Button("Apply Now") { model.pick(quick) }
                        .buttonStyle(.glass)
                        .accessibilityLabel("Apply \(quick.name) now")
                }
                .padding(10)
                .glassSurface(.pane, radius: Theme.Radius.row)
            }
        }
    }
}

// MARK: - Displays and features

private struct FeaturesSection: View {
    let model: AppModel
    let sky: SRGBColor?

    var body: some View {
        Pane(title: "Night Shift, True Tone and brightness", sky: sky) {
            Text("These use parts of macOS that Apple does not document, through a helper. Each one is checked before use and read back after every change. Turn one off and Halflit makes no call for it at all.")
                .quietText()
                .fixedSize(horizontal: false, vertical: true)
            ForEach(model.privateFeatures) { feature in
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(feature.name).font(.system(size: 13, weight: .semibold))
                        Label(Self.describe(feature.state), systemImage: Self.symbol(feature.state))
                            .quietText()
                    }
                    Spacer()
                    Toggle("On", isOn: Binding(get: { model.isPrivateFeatureOn(feature.key) },
                                               set: { model.setPrivateFeature(feature.key, on: $0) }))
                        .toggleStyle(.switch)
                        .tint(Theme.accent)
                        .labelsHidden()
                        .accessibilityLabel("Use \(feature.name)")
                }
                .padding(10)
                .glassSurface(.ink, radius: Theme.Radius.row)
                .accessibilityElement(children: .contain)
            }
            Button("Check Again") { model.checkPrivateFeatures() }
                .buttonStyle(.glass)
                .accessibilityLabel("Check Night Shift, True Tone and brightness again")
        }
        .onAppear { model.checkPrivateFeatures() }
    }

    static func describe(_ state: PrivateFeatureStatus.State) -> String {
        switch state {
        case .notChecked: "Not checked yet"
        case .available: "Available"
        case .untested: "Found, but not yet tested on this macOS version"
        case .unavailable(let reason): "Unavailable: \(reason)"
        case .degraded(let reason): "Stopped: \(reason)"
        }
    }

    static func symbol(_ state: PrivateFeatureStatus.State) -> String {
        switch state {
        case .notChecked: "circle.dashed"
        case .available: "checkmark.circle"
        case .untested: "questionmark.circle"
        case .unavailable: "minus.circle"
        case .degraded: "exclamationmark.triangle"
        }
    }
}

// MARK: - Dev themes

private struct DevThemesSection: View {
    let model: AppModel
    let sky: SRGBColor?

    var body: some View {
        let themed = model.config.schedule.rules.filter { $0.scene.devThemes != nil }
        Pane(title: "App themes in your rules", sky: sky) {
            Text("Rules can switch Terminal, iTerm2, VS Code, Cursor and Xcode themes. An app is changed only when a rule names a theme for it.")
                .quietText()
                .fixedSize(horizontal: false, vertical: true)
            if themed.isEmpty {
                Text("No rule sets an app theme.")
            }
            ForEach(themed) { rule in
                VStack(alignment: .leading, spacing: 2) {
                    Text(StatusText.describe(rule)).monospacedDigit()
                    Text(Self.themes(rule.scene.devThemes)).quietText()
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassSurface(.pane, radius: Theme.Radius.row)
                .accessibilityElement(children: .combine)
            }
        }
    }

    static func themes(_ themes: DevThemes?) -> String {
        guard let themes else { return "" }
        let parts: [(String, String?)] = [("Terminal", themes.terminal), ("iTerm2", themes.iTerm2), ("VS Code", themes.vsCode),
                                          ("Cursor", themes.cursor), ("Xcode", themes.xcode)]
        return parts.compactMap { app, theme in theme.map { "\(app): \($0)" } }.joined(separator: ", ")
    }
}

// MARK: - Automation

private struct AutomationSection: View {
    let model: AppModel
    let sky: SRGBColor?

    var body: some View {
        Pane(title: "Don't interrupt", sky: sky) {
            Text("Hold a switch while one of these is on, and apply it when it ends.")
                .quietText()
            ForEach(GuardSignal.allCases, id: \.self) { signal in
                Toggle(signal.displayName, isOn: Binding(
                    get: { model.config.guardSettings.enabled.contains(signal) },
                    set: { model.setGuardSignal(signal, enabled: $0) }))
                    .tint(Theme.accent)
                    .accessibilityLabel("Hold switches for \(signal.displayName)")
            }
            Picker("Maximum hold", selection: Binding(
                get: { model.config.guardPolicy.maxDeferral },
                set: { model.setMaxHold($0) })) {
                ForEach(AppModel.maxHoldChoices(including: model.config.guardPolicy.maxDeferral), id: \.self) { seconds in
                    Text(AppModel.maxHoldName(seconds)).tag(seconds)
                }
            }
            .pickerStyle(.menu)
            .tint(Theme.accent)
            .monospacedDigit()
            .accessibilityHint("After this long, the switch applies even if one of these is still on.")
            Text("After the maximum hold, the switch applies even if one of these is still on.")
                .quietText()
                .fixedSize(horizontal: false, vertical: true)
        }
        Pane(title: "Changes you make by hand", sky: sky) {
            Toggle("Keep my change until the next switch", isOn: Binding(
                get: { model.config.detectsManualChanges },
                set: { model.setDetectsManualChanges($0) }))
                .tint(Theme.accent)
            Text("When you switch light or dark mode yourself, Halflit leaves it until the schedule's next switch.")
                .quietText()
        }
        Pane(title: "Shortcuts, links and the command line", sky: sky) {
            Text("Not in this build yet.")
                .quietText()
        }
    }
}

// MARK: - General

private struct GeneralSection: View {
    let model: AppModel
    let sky: SRGBColor?

    var body: some View {
        Pane(title: nil, sky: sky) {
            Toggle("Open at Login", isOn: Binding(get: { model.loginState.isOn }, set: { model.setLaunchAtLogin($0) }))
                .tint(Theme.accent)
                .accessibilityLabel("Open Halflit at login")
            if let message = model.loginState.message { Text(message) }
            ForEach(model.problemsToShow, id: \.self) { problem in
                Label(problem, systemImage: "exclamationmark.triangle").accessibilityLabel("Problem: \(problem)")
            }
        }
    }
}

// MARK: - Privacy

private struct PrivacySection: View {
    let sky: SRGBColor?

    var body: some View {
        Pane(title: nil, sky: sky) {
            Text("Halflit runs only on this Mac. It has no account, no analytics and makes no network requests.")
            Text("Your rules, scenes and location choices are kept in config.json, and what Halflit needs after a restart in state.json, both in ~/Library/Application Support/Halflit/.")
                .quietText()
                .fixedSize(horizontal: false, vertical: true)
            Text("Your location is used only to calculate sunrise and sunset, rounded to about 1 km, and never leaves this Mac.")
                .quietText()
                .fixedSize(horizontal: false, vertical: true)
            Text("Questions: help@holyschmittstudios.dev")
                .textSelection(.enabled)
        }
    }
}
