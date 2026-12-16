import HalflitHooks
import SchedulerCore
import SwiftUI

// The Settings section in the "edge is the control" design (docs/design/Settings.dc.html): where the
// sun is, the display features, opening at login and what stays on this Mac.

struct EdgeSettingsSection: View {
    let model: AppModel
    /// Puts the location and the displays side by side.
    let isWide: Bool
    /// The space below the section names, so the footer sits at the bottom.
    let minHeight: CGFloat
    @Environment(\.edgeColors) private var colors

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Only on this Mac")
                    .font(Edge.display(Edge.windowTitle))
                    .tracking(Edge.displayTracking(Edge.windowTitle))
                    .accessibilityAddTraits(.isHeader)
                Text("Halflit has no account, no analytics and makes no network requests. Your rules, looks and location are kept in its folder in Application Support on this Mac.")
                    .foregroundStyle(colors.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 560, alignment: .leading)
            }
            .padding(EdgeInsets(top: 12, leading: 32, bottom: 32, trailing: 32))

            VStack(alignment: .leading, spacing: 24) {
                ForEach(model.problemsToShow, id: \.self) { problem in
                    EdgeNoticeView(notice: Notice(problem)) { model.perform($0) }
                }
                let layout = isWide ? AnyLayout(HStackLayout(alignment: .top, spacing: 64))
                    : AnyLayout(VStackLayout(alignment: .leading, spacing: 40))
                layout {
                    LocationSettingsView(model: model).frame(maxWidth: .infinity, alignment: .leading)
                    displays.frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(EdgeInsets(top: 0, leading: 32, bottom: 40, trailing: 32))
            Spacer(minLength: 0)
            footer
        }
        .frame(minHeight: minHeight, alignment: .top)
        .onAppear { model.checkPrivateFeatures() }
    }

    // MARK: Displays

    private var displays: some View {
        VStack(alignment: .leading, spacing: 0) {
            EdgeSectionTitle("Displays").padding(.bottom, 12)
            ForEach(model.privateFeatures) { feature in
                row(feature)
                    .overlay(alignment: .top) { Rectangle().fill(colors.divider).frame(height: 1) }
            }
            Text("These use parts of macOS that Apple does not document. Halflit reads each one back after every change, and makes no call at all for one that is off.")
                .foregroundStyle(colors.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 12)
            Button { model.checkPrivateFeatures() } label: { ActionLabel("Check again", symbol: "arrow.clockwise", size: 15) }
                .buttonStyle(PlainEdgeButtonStyle(color: colors.accent))
                .accessibilityLabel("Check the display features again")
        }
    }

    @ViewBuilder private func row(_ feature: PrivateFeatureStatus) -> some View {
        let isOn = model.isPrivateFeatureOn(feature.key)
        let state = isOn ? Self.describe(feature.state) : "Off"
        if feature.offersSwitch(isOn: isOn) {
            DiscToggle(title: feature.name, detail: state, font: Edge.body(Edge.windowBody, .semibold), minHeight: 60,
                       label: "Use \(feature.name)",
                       isOn: Binding(get: { isOn }, set: { model.setPrivateFeature(feature.key, on: $0) }))
        } else {
            // Nothing to switch on a Mac without it.
            HStack(spacing: 16) {
                Image(systemName: "minus").frame(width: DiscToggle.discSize).accessibilityHidden(true)
                Text(feature.name)
                Spacer(minLength: 0)
                Text(state).multilineTextAlignment(.trailing)
            }
            .foregroundStyle(colors.secondary)
            .frame(minHeight: 60)
            .accessibilityElement(children: .combine)
        }
    }

    static func describe(_ state: PrivateFeatureStatus.State) -> String {
        switch state {
        case .notChecked: "Not checked yet"
        case .available: "Available"
        case .untested: "Not yet tested on this macOS"
        case .unavailable(let reason): "Unavailable: \(reason)"
        case .degraded(let reason): "Stopped: \(reason)"
        }
    }

    // MARK: Footer

    private var footer: some View {
        let on = model.loginState.isOn
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 32) {
                DiscToggle(title: "Open at login: \(on ? "on" : "off")", font: Edge.body(Edge.windowBody, .semibold),
                           label: "Open Halflit at login",
                           isOn: Binding(get: { on }, set: { model.setLaunchAtLogin($0) }))
                Spacer(minLength: 0)
                Text(verbatim: "help@holyschmittstudios.dev").textSelection(.enabled)
            }
            if let message = model.loginState.message {
                Text(message).fixedSize(horizontal: false, vertical: true)
            }
        }
        .foregroundStyle(Edge.text)
        .padding(EdgeInsets(top: 16, leading: 32, bottom: 16, trailing: 32))
        .background(Edge.night)
        .environment(\.colorScheme, .dark)
    }
}

// MARK: - Location

/// Where sunrise and sunset come from: a city typed in large, this Mac's location, or coordinates.
private struct LocationSettingsView: View {
    let model: AppModel
    @State private var query = ""
    @State private var typingCoordinates = false
    @State private var latitude = ""
    @State private var longitude = ""
    @State private var problem: String?
    @FocusState private var focused: Field?
    @Environment(\.edgeColors) private var colors

    private enum Field { case city, latitude, longitude }

    var body: some View {
        let settings = model.config.schedule.location
        let status = model.locationStatus
        VStack(alignment: .leading, spacing: 0) {
            EdgeSectionTitle("Where the sun is").padding(.bottom, 12)
            Text("City").font(Edge.body(14)).foregroundStyle(colors.secondary).accessibilityHidden(true)
            TextField("City", text: $query, prompt: Text("Search cities").foregroundStyle(colors.secondary))
                .textFieldStyle(.roundedBorder)
                .font(Edge.body(Edge.windowBody))
                .frame(maxWidth: 360, alignment: .leading)
                .focused($focused, equals: .city)
                .focusEffectDisabled()
                .edgeFocusRing(focused == .city, radius: 6)
                .onSubmit { if let first = matches.first { pick(first) } }
                .onExitCommand { query = saved }
                .accessibilityLabel("City")
                .accessibilityHint("Type a name, then pick a city from the list.")
            suggestions
            if model.config.schedule.location.city == nil || status.text != saved {
                Label(status.text, systemImage: Self.symbol(status.kind))
                    .monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 12)
                    .accessibilityLabel("Location: \(status.text)")
            }
            FlowLayout(spacing: 24, lineSpacing: 0) {
                if settings.useSystemLocation, status.kind != .denied {
                    Button { model.setUseSystemLocation(false) } label: { ActionLabel("Stop using this Mac's location", symbol: "location.slash", size: 15) }
                } else {
                    Button { model.perform(.location) } label: { ActionLabel(status.kind == .denied ? "Open Location Services" : "Use this Mac's location", symbol: "location", size: 15) }
                        .accessibilityHint(SettingsFix.location.hint)
                }
                if settings.city != nil {
                    Button { model.choose(nil) } label: { ActionLabel("Clear the city", symbol: "xmark.circle", size: 15) }
                }
                if settings.manual != nil {
                    Button { model.clearManual() } label: { ActionLabel("Clear the coordinates", symbol: "xmark.circle", size: 15) }
                } else {
                    Button {
                        typingCoordinates.toggle()
                        if typingCoordinates { focused = .latitude }
                    } label: { ActionLabel("Type coordinates", symbol: "mappin.and.ellipse", size: 15) }
                }
            }
            .buttonStyle(PlainEdgeButtonStyle(color: colors.accent))
            .padding(.top, 8)
            if typingCoordinates { coordinates }
            Text("Used to calculate sunrise and sunset, rounded to about 1 km. It never leaves this Mac.")
                .foregroundStyle(colors.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
        }
        .onAppear { query = saved }
        .onChange(of: saved) { query = saved }
    }

    // MARK: City

    /// "Chicago, US", or empty without a city.
    private var saved: String { model.config.schedule.location.city.map(Self.name) ?? "" }

    private static func name(_ city: City) -> String { "\(city.name), \(city.countryCode)" }

    private var isSearching: Bool { query != saved && !query.trimmingCharacters(in: .whitespaces).isEmpty }

    /// The list matches names only, so a typed ", US" is left out.
    private var matches: [City] {
        isSearching ? Cities.search(String(query.prefix { $0 != "," }), limit: 5) : []
    }

    private func pick(_ city: City) {
        model.choose(city)
        // Picking the same city again changes nothing saved, so put its name back here.
        query = Self.name(city)
    }

    @ViewBuilder private var suggestions: some View {
        if isSearching {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(matches) { city in
                    Button { pick(city) } label: {
                        Text(Self.name(city))
                            .font(Edge.display(Edge.ruleName))
                            .frame(maxWidth: .infinity, minHeight: Edge.minHit, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(PlainEdgeButtonStyle())
                    .accessibilityLabel("Use \(Self.name(city))")
                    .overlay(alignment: .bottom) { Rectangle().fill(colors.divider).frame(height: 1) }
                }
                if matches.isEmpty {
                    Text("No city in Halflit's list starts with that. Try a larger one nearby, or type coordinates.")
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 12)
                }
            }
        }
    }

    private func underline(_ isFocused: Bool) -> some View {
        Rectangle().fill(isFocused ? Edge.text : Edge.sun).frame(height: 3).accessibilityHidden(true)
    }

    // MARK: Coordinates

    private var coordinates: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .bottom, spacing: 24) {
                number("Latitude", text: $latitude, field: .latitude)
                number("Longitude", text: $longitude, field: .longitude)
                Button(action: saveCoordinates) { ActionLabel("Save", symbol: "checkmark", size: 15) }
                    .buttonStyle(PillButtonStyle(height: Edge.minHit, hugs: true))
                    .accessibilityLabel("Save latitude and longitude")
            }
            if let problem {
                Label(problem, systemImage: "exclamationmark.circle").fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 8)
    }

    private func number(_ title: String, text: Binding<String>, field: Field) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(Edge.body(14)).foregroundStyle(colors.secondary).accessibilityHidden(true)
            TextField(title, text: text)
                .textFieldStyle(.plain)
                .font(Edge.display(Edge.ruleName))
                .monospacedDigit()
                .frame(height: Edge.minHit)
                .focused($focused, equals: field)
                .overlay(alignment: .bottom) { underline(focused == field) }
                .onSubmit(saveCoordinates)
                .accessibilityLabel("\(title) in degrees")
        }
    }

    private func saveCoordinates() {
        func value(_ text: String) -> Double? {
            Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "."))
        }
        guard let lat = value(latitude), let lon = value(longitude), model.setManual(latitude: lat, longitude: lon) else {
            problem = "Enter a latitude from -90 to 90 and a longitude from -180 to 180."
            return
        }
        problem = nil
        typingCoordinates = false
    }

    private static func symbol(_ kind: LocationStatus.Kind) -> String {
        switch kind {
        case .precise: "location.fill"
        case .approximate: "location"
        case .denied: "location.slash"
        case .none: "questionmark.circle"
        }
    }
}
