import AppKit
import HalflitHooks
import Observation
import PlatformKit
import SchedulerCore

// PopoverStatus, MenuGlyph and StatusText live in HalflitHooks, so the halflit CLI prints the same text.

// MARK: - Dock icon

/// Switches the activation policy. Tests use a fake.
@MainActor protocol ActivationPolicyControlling: AnyObject {
    func setRegular(_ regular: Bool)
}

@MainActor final class AppActivation: ActivationPolicyControlling {
    func setRegular(_ regular: Bool) {
        NSApplication.shared.setActivationPolicy(regular ? .regular : .accessory)
        if regular { NSApplication.shared.activate() }
    }
}

/// Halflit is an accessory app with no Dock icon (docs/SPEC.md 4.1). While the Schedule window is
/// open it becomes a regular app, so the window gets a Dock icon and normal window behavior.
@MainActor final class DockPresence {
    private let activation: any ActivationPolicyControlling
    private var openWindows = 0

    init(activation: any ActivationPolicyControlling) { self.activation = activation }

    func windowOpened() {
        openWindows += 1
        if openWindows == 1 { activation.setRegular(true) }
    }

    func windowClosed() {
        guard openWindows > 0 else { return }
        openWindows -= 1
        if openWindows == 0 { activation.setRegular(false) }
    }
}

// MARK: - Notices and outcomes

/// What fixes a notice: a System Settings pane, or for location, asking macOS for it first.
enum SettingsFix: Hashable, Sendable {
    case appearance, automation
    /// Use this Mac's location: asks for permission, or opens Location Services when it is off.
    case location

    var symbol: String {
        switch self {
        case .appearance, .automation: "gearshape"
        case .location: "location"
        }
    }

    var buttonTitle: String {
        switch self {
        case .appearance: "Open Appearance Settings"
        case .automation: "Open Automation Settings"
        case .location: "Use Precise Location"
        }
    }

    var hint: String {
        switch self {
        case .appearance, .automation: "Opens System Settings."
        case .location: "Asks macOS for this Mac's location, or opens Location Services settings if it is off."
        }
    }

    /// The pane's public System Settings link.
    var url: URL? {
        switch self {
        case .appearance: URL(string: "x-apple.systempreferences:com.apple.Appearance-Settings.extension")
        case .automation: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")
        case .location: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices")
        }
    }

    /// Opens the pane, or System Settings itself when the link does not open.
    func open(openURL: (URL) -> Bool, openSystemSettings: () -> Void) {
        if let url, openURL(url) { return }
        openSystemSettings()
    }

    /// Opens the pane on this Mac, from a user's click.
    @MainActor func open() {
        open(openURL: { NSWorkspace.shared.open($0) }, openSystemSettings: {
            guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.systempreferences") else { return }
            NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
        })
    }
}

/// A message for the popover or the Schedule window, with the settings pane that fixes it, if any.
struct Notice: Hashable, Sendable {
    let text: String
    var fix: SettingsFix?
    /// True for the macOS Auto notice, which is shown as the "Let Halflit manage Appearance?" permission card.
    var asksAppearancePermission = false

    init(_ text: String, fix: SettingsFix? = nil, asksAppearancePermission: Bool = false) {
        self.text = text
        self.fix = fix
        self.asksAppearancePermission = asksAppearancePermission
    }

    /// Why a feature did not apply, or nil when it applied or had nothing to do.
    init?(_ report: AppliedFeature) {
        switch report.result {
        case .applied, .skipped:
            return nil
        case .unavailable(let reason) where reason == SceneApplier.macOSAutoReason:
            self.init(reason, asksAppearancePermission: true)
        case .failed(let reason) where reason == PlatformError.automationDenied.message:
            let text = report.property == .appearance
                ? "macOS did not let Halflit control System Events, which switches light and dark mode. Allow it in System Settings > Privacy & Security > Automation."
                : reason
            self.init("\(report.name): \(text)", fix: .automation)
        case .unavailable(let reason), .failed(let reason):
            self.init("\(report.name): \(reason)")
        }
    }
}

/// What the last popover or Schedule window action did: `done` when everything applied, otherwise
/// the reason each part did not.
struct ActionOutcome: Hashable, Sendable {
    let done: String
    let problems: [Notice]

    var succeeded: Bool { problems.isEmpty }
}

// MARK: - Model

/// The app's state for SwiftUI: loads the config, runs the engine and handles the popover and
/// Schedule window actions.
@MainActor @Observable final class AppModel {
    private(set) var config: AppConfig
    /// Problems loading the config or state at launch (a file kept aside, for example).
    private(set) var loadProblems: [String] = []
    private(set) var configSaveError: String?
    private(set) var loginState: LoginItemState
    private(set) var locationPermission: LocationPermission
    /// Bumped whenever the engine changes, so views that read status refresh.
    private(set) var revision = 0
    /// Each private feature's probe state, for the Schedule window.
    private(set) var privateFeatures = PrivateFeatureStatus.all

    /// The action whose outcome is shown: its message when everything applied, and the properties
    /// whose results belong to it (nil takes every result, for a resume or a new schedule).
    private var action: (done: String, properties: Set<SceneProperty>?)?
    /// What the action's features reported so far. Helper features report later, so this can grow.
    private var actionReports: [AppliedFeature] = []
    private var actionProblems: [Notice] = []

    /// The apps on this Mac whose theme Looks offers to set. iTerm2 is never one: it follows the
    /// appearance by itself and Halflit does not change it.
    @ObservationIgnored let themedApps: [DevApp]
    @ObservationIgnored let runner: EngineRunner
    @ObservationIgnored private let store: ConfigStore
    @ObservationIgnored private let location: LocationProvider
    @ObservationIgnored private let loginItem: LoginItem
    @ObservationIgnored private let dock: DockPresence
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let timeZone: () -> TimeZone
    @ObservationIgnored private let prober: (any PrivateFeatureProbing)?
    @ObservationIgnored private let onConfigSaved: (AppConfig) -> Void

    /// - Parameters:
    ///   - makeApplier: builds the scene applier from the loaded state and config.
    ///   - makeSignals: builds the guard signals from the loaded config.
    ///   - prober: probes the private features for the Schedule window; nil leaves them "not checked".
    ///   - themedApps: the apps on this Mac whose theme Halflit can set.
    ///   - onConfigSaved: passes a new config to the adapters built above.
    init(store: ConfigStore, makeApplier: (RuntimeState, AppConfig) -> any SceneApplying,
         makeSignals: (AppConfig) -> any GuardSignals, wake: any WakeScheduler, fixer: any LocationFixing,
         loginService: any LoginItemService, activation: any ActivationPolicyControlling, now: @escaping () -> Date,
         timeZone: @escaping () -> TimeZone, prober: (any PrivateFeatureProbing)? = nil,
         themedApps: [DevApp] = [.terminal, .vsCode],
         onConfigSaved: @escaping (AppConfig) -> Void = { _ in }) {
        let loadedConfig = store.loadConfig()
        let loadedState = store.loadState()
        self.store = store
        self.config = loadedConfig.value
        self.loadProblems = [loadedConfig.error, loadedState.error].compactMap { $0?.message }
        self.location = LocationProvider(fixer: fixer)
        self.loginItem = LoginItem(service: loginService)
        self.loginState = loginItem.state
        self.locationPermission = fixer.permission
        self.dock = DockPresence(activation: activation)
        self.now = now
        self.timeZone = timeZone
        self.prober = prober
        self.themedApps = themedApps
        self.onConfigSaved = onConfigSaved
        self.runner = EngineRunner(config: loadedConfig.value, state: loadedState.value,
                                   applier: makeApplier(loadedState.value, loadedConfig.value),
                                   signals: makeSignals(loadedConfig.value),
                                   wake: wake, now: now, timeZone: timeZone,
                                   saveState: { [store] in try store.saveState($0) })
        runner.onChange = { [weak self] in self?.revision += 1 }
        runner.onReports = { [weak self] in self?.collect($0) }
        runner.onSystemEvent = { [weak self] reason in
            switch reason {
            case .timeZoneChange: self?.refreshLocation(force: true)
            case .wake, .timer: self?.refreshLocation(force: false)
            default: break
            }
        }
        fixer.onPermissionChange = { [weak self] in
            guard let self else { return }
            locationPermission = location.permission
            refreshLocation(force: true)
        }
    }

    /// Builds the model with the real system adapters. Only the app calls this, never tests.
    static func live() -> AppModel {
        let now: () -> Date = { Date() }
        let store = ConfigStore(directory: ConfigStore.defaultDirectory(), now: now)
        var applier: SystemSceneApplier?
        var signals: SystemGuardSignals?
        return AppModel(
            store: store,
            makeApplier: { state, config in
                let made = SystemSceneApplier(originals: state.originals, disabledPrivateFeatures: config.disabledPrivateFeatures,
                                              home: FileManager.default.homeDirectoryForCurrentUser)
                applier = made
                return made
            },
            makeSignals: { config in
                let made = SystemGuardSignals(settings: config.guardSettings, fullscreen: WindowServerFullscreenProbe(),
                                              displaySleep: PowerAssertionDisplaySleepProbe(), processes: LibprocProcessNameProbe(),
                                              camera: CoreMediaIOCameraProbe(), microphone: CoreAudioMicrophoneProbe(),
                                              apps: WorkspaceAppEnvironment())
                signals = made
                return made
            },
            wake: TimerWakeScheduler(),
            fixer: CoreLocationFixer(),
            loginService: MainAppLoginItem(),
            activation: AppActivation(),
            now: now,
            timeZone: { TimeZone.current },
            prober: HelperFeatureProber(),
            themedApps: installedThemedApps(home: FileManager.default.homeDirectoryForCurrentUser),
            onConfigSaved: { config in
                applier?.update(disabledPrivateFeatures: config.disabledPrivateFeatures)
                signals?.settings = config.guardSettings
            }
        )
    }

    /// Terminal, plus the others when they are here, found the way their theme adapters find them.
    static func installedThemedApps(home: URL) -> [DevApp] {
        DevApp.allCases.filter { app in
            switch app {
            case .terminal: true
            // Xcode's setting names are not confirmed yet (spike S6).
            case .iTerm2, .xcode: false
            case .vsCode, .cursor:
                EditorSettingsAdapter.defaultSettingsURL(for: app, home: home).map {
                    FileManager.default.fileExists(atPath: $0.deletingLastPathComponent().path)
                } ?? false
            }
        }
    }

    /// Starts watching system events and runs the first step.
    func start(workspace: NotificationCenter, local: NotificationCenter) {
        runner.observe(workspace: workspace, local: local)
        refreshLocation(force: false)
        runner.evaluate(.launch)
    }

    // MARK: Popover

    func status() -> PopoverStatus {
        _ = revision
        let now = now()
        let resolved = runner.location
        let hasSolar = config.schedule.rules.contains { rule in
            guard rule.isEnabled, case .solar = rule.trigger else { return false }
            return true
        }
        return StatusText.status(step: runner.lastStep, rules: config.schedule.rules, now: now,
                                 isPaused: runner.isPaused, hasOverride: runner.hasOverride(at: now),
                                 banner: LocationProvider.banner(for: resolved, hasSolarRules: hasSolar))
    }

    var problemsToShow: [String] {
        _ = revision
        return loadProblems + [configSaveError, runner.saveError].compactMap { $0 }
    }

    /// Features that did not apply, for the popover.
    var applyProblems: [Notice] {
        _ = revision
        return runner.lastReports.compactMap { report in
            if case .unavailable = report.result, report.property != .appearance { return nil }
            return Notice(report)
        }
    }

    /// The popover's notices: the location banner, load and save problems, then features that did not
    /// apply. Problems the action outcome already shows are left out.
    var notices: [Notice] {
        let banner = status().banner.map { [Notice($0, fix: .location)] } ?? []
        let shown = Set(outcome?.problems ?? [])
        return (banner + problemsToShow.map { Notice($0) } + applyProblems)
            .filter { !shown.contains($0) && !$0.asksAppearancePermission }
    }

    /// The outcome of the last pause, resume, scene pick or schedule setup, until the next action or
    /// `clearOutcome()`.
    var outcome: ActionOutcome? {
        guard let action else { return nil }
        return ActionOutcome(done: action.done, problems: actionProblems + actionReports.compactMap(Notice.init))
    }

    /// The popover closed: the next time it opens it starts without the old outcome.
    func clearOutcome() {
        action = nil
        actionReports = []
        actionProblems = []
    }

    func begin(_ done: String, properties: Set<SceneProperty>?) {
        clearOutcome()
        action = (done, properties)
    }

    private func collect(_ reports: [AppliedFeature]) {
        guard let action else { return }
        let relevant = reports.filter { action.properties?.contains($0.property) ?? true }
        let names = Set(relevant.map(\.name))
        actionReports = actionReports.filter { !names.contains($0.name) } + relevant
    }

    /// The menu bar symbol for the scene the schedule wants now.
    var menuGlyph: MenuGlyph {
        _ = revision
        return StatusText.glyph(appearance: runner.lastStep?.state.scene.appearance, isPaused: runner.isPaused,
                                isHeld: runner.lastStep?.decision.hold != nil)
    }

    /// Today's Day Strip at the location in use.
    func dayStrip() -> DayStripModel {
        _ = revision
        return DayStripModel(rules: config.schedule.rules, location: runner.location?.coordinate,
                             timeZone: timeZone(), now: now())
    }

    /// Pause or resume from the popover, with an outcome to show.
    func setPaused(_ paused: Bool) {
        if paused {
            begin("Schedule paused. Halflit switches nothing until you resume.", properties: [])
            runner.setPaused(true)
            if !runner.isPaused { actionProblems.append(Notice("The schedule could not be paused: no switch is coming.")) }
        } else {
            // Resuming applies what the schedule wants now, so every result belongs to it.
            begin("Schedule resumed. Halflit switches on schedule again.", properties: nil)
            runner.setPaused(false)
        }
    }

    /// A timed pause from the CLI, a URL or an intent. False when there is nothing to pause.
    func pause(_ length: PauseLength) -> Bool { runner.pause(length) }

    func resume() { runner.resume() }

    func pick(_ quick: QuickScene) {
        begin("\(quick.name) is on until the next switch.", properties: quick.scene.setProperties)
        runner.pick(quick.scene)
    }

    var hasRules: Bool { !config.schedule.rules.isEmpty }

    /// The popover's quiet top line: "Dark now · Paused until 8:30 PM".
    var nowLine: String {
        let status = status()
        let hold = status.isPaused ? PopoverText.paused(until: pauseEnd, now: now(), timeZone: timeZone()) : status.hold
        return PopoverText.nowLine(appearance: currentAppearance, current: status.current, hold: hold)
    }

    /// The appearance in effect: the user's pick while it lasts, else what Halflit last applied, else
    /// what the schedule wants.
    var currentAppearance: Appearance? {
        _ = revision
        return runner.overrideAppearance(at: now()) ?? runner.state.lastApplied.appearance
            ?? runner.lastStep?.state.scene.appearance
    }

    /// When the pause ends; nil for "until I resume" or when not paused.
    var pauseEnd: Date? {
        _ = revision
        let pauses = runner.state.pauses
        guard !pauses.isEmpty, !pauses.contains(where: { $0.until == nil }) else { return nil }
        return pauses.compactMap(\.until).max()
    }

    /// The popover's loud line and the quiet line under it.
    var nextSwitch: (headline: String, detail: String?) {
        _ = revision
        return PopoverText.nextSwitch(runner.lastStep?.state.next, rules: config.schedule.rules, now: now(),
                                      timeZone: timeZone())
    }

    /// The segment the Light / Dark / Schedule control shows.
    var appearanceMode: AppearanceMode {
        _ = revision
        let setsAppearance = config.schedule.rules.contains { $0.isEnabled && $0.scene.appearance != nil }
        return AppearanceMode.selected(override: runner.overrideAppearance(at: now()), scheduleSetsAppearance: setsAppearance,
                                       applied: runner.state.lastApplied.appearance)
    }

    /// Light or Dark applies the quick scene of that name (or plain light or dark mode) until the next
    /// switch. Schedule drops the pick so the schedule decides again.
    func setAppearanceMode(_ mode: AppearanceMode) {
        switch mode {
        case .light, .dark:
            let appearance: Appearance = mode == .dark ? .dark : .light
            let quick = config.quickScenes.first { $0.name == mode.title && $0.scene.appearance == appearance }
            pick(quick ?? QuickScene(name: mode.title, scene: Scene(appearance: appearance)))
        case .auto:
            begin(runner.isPaused ? "Back on the schedule. It applies when you resume." : "Back on the schedule.",
                  properties: nil)
            runner.followSchedule()
        }
    }

    /// Quick scenes other than plain Light and Dark, which the segmented control covers.
    var otherQuickScenes: [QuickScene] {
        config.quickScenes.filter { quick in
            !AppearanceMode.allCases.contains { $0 != .auto && $0.title == quick.name }
        }
    }

    /// Pauses from the popover's menu, with an outcome to show.
    func pause(choice: PauseChoice) {
        begin(choice.done, properties: [])
        if !runner.pause(choice.length) {
            actionProblems.append(Notice("The schedule could not be paused: no switch is coming."))
        }
    }

    // MARK: Appearance permission

    /// What the "Let Halflit manage Appearance?" card shows.
    enum AppearancePermission: Hashable, Sendable {
        /// Asking: Allow or Not now.
        case ask
        /// Allow worked and Auto reads back as off: the green check.
        case allowed
        /// Allow did not turn Auto off: an error line and Try again.
        case failed(String)
    }

    /// How long the green check stays before the card goes away.
    static let appearanceAllowedDuration: Duration = .milliseconds(2500)

    private(set) var appearancePermissionResult: AppearancePermission?
    /// Not now: the card stays hidden until Halflit quits.
    private(set) var appearancePermissionDismissed = false
    @ObservationIgnored private var appearanceAllowedTimer: Task<Void, Never>?

    /// The permission card to show, or nil.
    var appearancePermission: AppearancePermission? {
        _ = revision
        if let appearancePermissionResult { return appearancePermissionResult }
        guard !appearancePermissionDismissed else { return nil }
        let asks = (outcome?.problems ?? []).contains { $0.asksAppearancePermission }
            || applyProblems.contains { $0.asksAppearancePermission }
        return asks ? .ask : nil
    }

    /// The user chose Allow: turns off macOS Auto, then applies the current schedule. Shows the green
    /// check only when Auto reads back as off. Only ever called from that button, never on its own.
    func allowAppearanceManagement() {
        clearOutcome()
        if let why = runner.allowAppearanceManagement() {
            appearancePermissionResult = .failed("Halflit could not turn off macOS Auto. \(why)")
            return
        }
        appearancePermissionResult = .allowed
        appearanceAllowedTimer?.cancel()
        appearanceAllowedTimer = Task { [weak self] in
            try? await Task.sleep(for: Self.appearanceAllowedDuration)
            guard !Task.isCancelled else { return }
            self?.finishAppearanceAllowed()
        }
    }

    /// The green check has been shown long enough: hide the card.
    func finishAppearanceAllowed() {
        guard appearancePermissionResult == .allowed else { return }
        appearancePermissionResult = nil
        appearancePermissionDismissed = true
    }

    /// Not now: hide the permission card for this session. Nothing on the Mac changes.
    func dismissAppearancePermission() {
        appearanceAllowedTimer?.cancel()
        appearancePermissionResult = nil
        appearancePermissionDismissed = true
        if outcome?.problems.contains(where: { $0.asksAppearancePermission }) == true { clearOutcome() }
    }

    /// Opens the fix for a notice. Location first asks macOS, and opens its settings only when it is off.
    func perform(_ fix: SettingsFix) {
        guard fix == .location else { return fix.open() }
        if usePreciseLocation() == .openSettings { fix.open() }
    }

    // MARK: Schedule window

    func scheduleWindowOpened() { dock.windowOpened() }

    func scheduleWindowClosed() { dock.windowClosed() }

    func setLaunchAtLogin(_ enabled: Bool) { loginState = loginItem.setEnabled(enabled) }

    var locationDescription: String {
        _ = revision
        return LocationProvider.describe(runner.location, settings: config.schedule.location)
    }

    /// Turns the approximate system location on or off. Turning it on asks for permission if needed.
    func setUseSystemLocation(_ use: Bool) {
        var updated = config
        updated.schedule.location.useSystemLocation = use
        if !use { updated.schedule.location.lastFix = nil }
        save(updated)
        guard use else { return }
        if location.permission == .notDetermined {
            location.fixer.requestPermission()
        } else {
            refreshLocation(force: true)
        }
    }

    /// Where sunrise and sunset come from, for the Location pane.
    var locationStatus: LocationStatus {
        _ = revision
        return LocationStatus.make(resolved: runner.location, settings: config.schedule.location,
                                   permission: locationPermission)
    }

    /// "Use Precise Location": turns on this Mac's location and asks macOS for permission, or for a fix
    /// when it is already allowed. When access is off it tells the caller to open Location Services.
    @discardableResult
    func usePreciseLocation() -> PreciseLocationStep {
        let permission = location.permission
        setUseSystemLocation(true)
        switch permission {
        case .notDetermined: return .askedPermission
        case .allowed: return .locating
        case .denied: return .openSettings
        }
    }

    /// Picks a city, or clears it. Picking one stops using this Mac's location, which would win over it.
    func choose(_ city: City?) {
        var updated = config
        updated.schedule.location.city = city
        if city != nil { updated.schedule.location.useSystemLocation = false; updated.schedule.location.lastFix = nil }
        save(updated)
    }

    /// Saves typed coordinates, in place of this Mac's location or a city, which would win over them.
    /// Returns false when they are out of range.
    @discardableResult
    func setManual(latitude: Double, longitude: Double) -> Bool {
        guard let coordinate = Coordinate(latitude: latitude, longitude: longitude) else { return false }
        var updated = config
        updated.schedule.location = LocationSettings(manual: coordinate)
        save(updated)
        return true
    }

    func clearManual() {
        var updated = config
        updated.schedule.location.manual = nil
        save(updated)
    }

    /// A starting schedule for an empty config: Light at sunrise, Dark at sunset, every day. Saving it
    /// applies the scene the schedule wants now.
    func addStarterRules() {
        guard config.schedule.rules.isEmpty else { return }
        begin("Added Light at sunrise and Dark at sunset.", properties: nil)
        var updated = config
        updated.schedule.rules = [
            Rule(name: "Morning", trigger: .solar(event: .sunrise, offsetMinutes: 0, fallback: LocalTime(hour: 7, minute: 0)),
                 scene: look(.light)),
            Rule(name: "Evening", trigger: .solar(event: .sunset, offsetMinutes: 0, fallback: LocalTime(hour: 19, minute: 0)),
                 scene: look(.dark))
        ]
        save(updated)
        if let configSaveError { actionProblems.insert(Notice(configSaveError), at: 0) }
    }

    /// Saves a rule's new trigger from the Day Strip. Returns false for an unknown rule or an invalid trigger.
    @discardableResult
    func setTrigger(_ trigger: Trigger, forRule id: UUID) -> Bool {
        guard let index = config.schedule.rules.firstIndex(where: { $0.id == id }) else { return false }
        var rule = config.schedule.rules[index]
        rule.trigger = trigger
        do { try rule.validate() } catch { return false }
        var updated = config
        updated.schedule.rules[index] = rule
        save(updated)
        return true
    }

    /// Adds a rule, or replaces the rule with the same id. Returns false for an invalid rule.
    @discardableResult
    func saveRule(_ rule: Rule) -> Bool {
        do { try rule.validate() } catch { return false }
        guard !rule.days.isEmpty else { return false }
        var updated = config
        if let index = updated.schedule.rules.firstIndex(where: { $0.id == rule.id }) {
            begin("Rule saved.", properties: nil)
            updated.schedule.rules[index] = rule
        } else {
            begin("Rule added.", properties: nil)
            updated.schedule.rules.append(rule)
        }
        save(updated)
        if let configSaveError { actionProblems.insert(Notice(configSaveError), at: 0) }
        return true
    }

    func deleteRule(id: UUID) {
        guard config.schedule.rules.contains(where: { $0.id == id }) else { return }
        begin("Rule deleted.", properties: nil)
        var updated = config
        updated.schedule.rules.removeAll { $0.id == id }
        save(updated)
        if let configSaveError { actionProblems.insert(Notice(configSaveError), at: 0) }
    }

    func setRuleEnabled(_ enabled: Bool, forRule id: UUID) {
        guard let index = config.schedule.rules.firstIndex(where: { $0.id == id }) else { return }
        var updated = config
        updated.schedule.rules[index].isEnabled = enabled
        save(updated)
    }

    func setGuardSignal(_ signal: GuardSignal, enabled: Bool) {
        var updated = config
        if enabled { updated.guardSettings.enabled.insert(signal) } else { updated.guardSettings.enabled.remove(signal) }
        save(updated)
    }

    /// The choices offered for the guard's maximum hold, in seconds; nil is "No limit".
    static let maxHoldChoices: [TimeInterval?] = [30 * 60, 3_600, GuardPolicy.defaultMaxDeferral, 4 * 3_600, nil]

    /// The choices, plus `current` when a hand-edited file holds another value, so the picker shows it.
    static func maxHoldChoices(including current: TimeInterval?) -> [TimeInterval?] {
        maxHoldChoices.contains(current) ? maxHoldChoices : [current] + maxHoldChoices
    }

    /// "30 minutes", "1 hour", "2 hours", "No limit". Other values are shown in minutes.
    nonisolated static func maxHoldName(_ seconds: TimeInterval?) -> String {
        guard let seconds else { return "No limit" }
        // Clamped so a hand-edited value cannot trap the Int conversion; the engine treats negatives as 0.
        let minutes = Int(min(max(seconds / 60, 0), 1_000_000_000).rounded())
        if minutes > 0, minutes % 60 == 0 { return minutes == 60 ? "1 hour" : "\(minutes / 60) hours" }
        return minutes == 1 ? "1 minute" : "\(minutes) minutes"
    }

    /// How long the guard may hold a switch before it applies anyway; nil holds as long as a signal is on.
    func setMaxHold(_ seconds: TimeInterval?) {
        var updated = config
        updated.guardPolicy.maxDeferral = seconds
        save(updated)
    }

    func setDetectsManualChanges(_ detects: Bool) {
        var updated = config
        updated.detectsManualChanges = detects
        save(updated)
    }

    func isPrivateFeatureOn(_ key: String) -> Bool { !config.disabledPrivateFeatures.contains(key) }

    /// A private feature's kill switch. Off means Halflit makes no private call for it at all.
    func setPrivateFeature(_ key: String, on: Bool) {
        var updated = config
        if on { updated.disabledPrivateFeatures.remove(key) } else { updated.disabledPrivateFeatures.insert(key) }
        save(updated)
        // The last answer was for the other setting.
        if let index = privateFeatures.firstIndex(where: { $0.key == key }) { privateFeatures[index].state = .notChecked }
        checkPrivateFeatures()
    }

    /// Probes the private features again. Probes only read.
    func checkPrivateFeatures() {
        guard let prober else { return }
        prober.probe(disabled: config.disabledPrivateFeatures) { [weak self] status in
            guard let self, let index = privateFeatures.firstIndex(where: { $0.key == status.key }) else { return }
            privateFeatures[index] = status
        }
    }

    func refreshLocation(force: Bool) {
        locationPermission = location.permission
        location.refresh(settings: config.schedule.location, lastFix: runner.state.lastLocationFix, now: now(),
                         force: force) { [weak self] fix in
            guard let self else { return }
            runner.noteLocationFix(at: now())
            var updated = config
            updated.schedule.location.lastFix = fix
            save(updated)
        }
    }

    /// Saves the config and hands it to the engine, which re-evaluates at once.
    func save(_ updated: AppConfig) {
        do {
            try store.saveConfig(updated)
            configSaveError = nil
        } catch {
            // No file name or path in the window; the reason is in the error itself.
            configSaveError = (error as? ConfigStoreError)?.message
                ?? "Your settings could not be saved. Your changes apply until Halflit quits."
        }
        // The change takes effect for this session even if it could not be saved.
        config = updated
        onConfigSaved(updated)
        runner.update(config: updated)
    }
}
