import AppKit
import SchedulerCore
import SwiftUI

// Plain, functional views. The Liquid Glass design and the day strip come in a later job.

/// The menu bar popover (docs/SPEC.md 4.1): current scene, next switch, pause, quick scenes, Quit.
struct MenuPopover: View {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        TimelineView(.everyMinute) { _ in
            let status = model.status()
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(status.current)
                        .font(.title3.bold())
                        .accessibilityLabel("Current scene: \(status.current)")
                    if let hold = status.hold {
                        Text(hold)
                            .foregroundStyle(.secondary)
                            .accessibilityLabel("Status: \(hold)")
                    }
                    Text(status.next)
                        .monospacedDigit()
                        .accessibilityLabel("Next switch: \(status.next)")
                }
                .accessibilityElement(children: .contain)

                if let banner = status.banner {
                    Label(banner, systemImage: "location")
                        .font(.callout)
                        .accessibilityLabel("Location notice: \(banner)")
                }
                ForEach(model.problemsToShow + model.applyProblems, id: \.self) { problem in
                    Label(problem, systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .accessibilityLabel("Problem: \(problem)")
                }

                Divider()

                Toggle("Pause schedule", isOn: Binding(get: { status.isPaused }, set: { model.setPaused($0) }))
                    .accessibilityLabel("Pause schedule")
                    .accessibilityHint("While paused, Halflit does not switch anything.")

                if !model.config.quickScenes.isEmpty {
                    HStack {
                        ForEach(model.config.quickScenes) { quick in
                            Button(quick.name) { model.pick(quick) }
                                .accessibilityLabel("Switch to \(quick.name) now")
                                .accessibilityHint("Keeps it until the schedule's next switch.")
                        }
                    }
                }

                Divider()

                Button("Open Schedule…") {
                    openWindow(id: ScheduleWindow.id)
                }
                .accessibilityLabel("Open Schedule window")
                Button("Quit Halflit") { NSApplication.shared.terminate(nil) }
                    .keyboardShortcut("q")
                    .accessibilityLabel("Quit Halflit")
            }
            .padding(14)
            .frame(width: 300, alignment: .leading)
        }
    }
}

/// The Schedule window: rules (read-only for now), location ladder and Open at Login.
struct ScheduleWindow: View {
    static let id = "schedule"
    static let locationSettingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices")

    let model: AppModel
    @State private var query = ""
    @State private var latitude = ""
    @State private var longitude = ""
    @State private var manualError: String?

    var body: some View {
        Form {
            Section("Schedule") {
                if model.config.schedule.rules.isEmpty {
                    Text("No rules yet. Halflit does not change anything until you add one.")
                    Button("Add Light at Sunrise and Dark at Sunset") { model.addStarterRules() }
                        .accessibilityLabel("Add a Light at sunrise rule and a Dark at sunset rule")
                } else {
                    ForEach(model.config.schedule.rules) { rule in
                        Text(StatusText.describe(rule))
                            .monospacedDigit()
                            .foregroundStyle(rule.isEnabled ? .primary : .secondary)
                    }
                }
                Text("The schedule editor is coming. Until then, rules live in config.json in ~/Library/Application Support/Halflit/.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Section("Location") {
                LabeledContent("Using", value: model.locationDescription)
                    .accessibilityLabel("Location in use: \(model.locationDescription)")
                if let banner = model.status().banner {
                    Label(banner, systemImage: "location").accessibilityLabel("Location notice: \(banner)")
                }
                Toggle("Use my approximate location", isOn: Binding(
                    get: { model.config.schedule.location.useSystemLocation },
                    set: { model.setUseSystemLocation($0) }
                ))
                .accessibilityLabel("Use my approximate location")
                Text("Used on this Mac only to calculate sunrise and sunset. Your location is never sent anywhere.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                if model.config.schedule.location.useSystemLocation, model.locationPermission == .denied {
                    Text("Location access is off for Halflit, so it uses your city, your coordinates or your time zone instead.")
                    if let url = Self.locationSettingsURL {
                        Button("Open Location Services Settings") { NSWorkspace.shared.open(url) }
                            .accessibilityLabel("Open Location Services settings")
                    }
                }

                TextField("City", text: $query, prompt: Text("Search cities"))
                    .accessibilityLabel("Search cities")
                ForEach(Cities.search(query)) { city in
                    Button("\(city.name), \(city.countryCode)") {
                        model.choose(city)
                        query = ""
                    }
                    .accessibilityLabel("Use \(city.name), \(city.countryCode)")
                }
                if let city = model.config.schedule.location.city {
                    Button("Clear City (\(city.name))") { model.choose(nil) }
                        .accessibilityLabel("Clear the city \(city.name)")
                }

                HStack {
                    TextField("Latitude", text: $latitude, prompt: Text("Latitude"))
                        .accessibilityLabel("Latitude in degrees")
                    TextField("Longitude", text: $longitude, prompt: Text("Longitude"))
                        .accessibilityLabel("Longitude in degrees")
                    Button("Save") { saveManual() }
                        .accessibilityLabel("Save latitude and longitude")
                }
                .monospacedDigit()
                if let manualError { Text(manualError) }
                if model.config.schedule.location.manual != nil {
                    Button("Clear Coordinates") { model.clearManual() }
                        .accessibilityLabel("Clear the typed latitude and longitude")
                }
            }

            Section("General") {
                Toggle("Open at Login", isOn: Binding(get: { model.loginState.isOn }, set: { model.setLaunchAtLogin($0) }))
                    .accessibilityLabel("Open Halflit at login")
                if let message = model.loginState.message { Text(message) }
                ForEach(model.problemsToShow, id: \.self) { problem in
                    Label(problem, systemImage: "exclamationmark.triangle").accessibilityLabel("Problem: \(problem)")
                }
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 460, minHeight: 480)
        .onAppear { model.scheduleWindowOpened() }
        .onDisappear { model.scheduleWindowClosed() }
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
