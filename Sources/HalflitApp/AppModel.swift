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
    ///   - onConfigSaved: passes a new config to the adapters built above.
    init(store: ConfigStore, makeApplier: (RuntimeState, AppConfig) -> any SceneApplying,
         makeSignals: (AppConfig) -> any GuardSignals, wake: any WakeScheduler, fixer: any LocationFixing,
         loginService: any LoginItemService, activation: any ActivationPolicyControlling, now: @escaping () -> Date,
         timeZone: @escaping () -> TimeZone, prober: (any PrivateFeatureProbing)? = nil,
         onConfigSaved: @escaping (AppConfig) -> Void = { _ in }) {
        let loadedConfig = store.loadConfig()
        let loadedState = store.loadState()
        self.store = store
        self.config = loadedConfig.value
        self.loadProblems = [loadedConfig.error, loadedState.error].compactMap { $0?.description }
        self.location = LocationProvider(fixer: fixer)
        self.loginItem = LoginItem(service: loginService)
        self.loginState = loginItem.state
        self.locationPermission = fixer.permission
        self.dock = DockPresence(activation: activation)
        self.now = now
        self.timeZone = timeZone
        self.prober = prober
        self.onConfigSaved = onConfigSaved
        self.runner = EngineRunner(config: loadedConfig.value, state: loadedState.value,
                                   applier: makeApplier(loadedState.value, loadedConfig.value),
                                   signals: makeSignals(loadedConfig.value),
                                   wake: wake, now: now, timeZone: timeZone,
                                   saveState: { [store] in try store.saveState($0) })
        runner.onChange = { [weak self] in self?.revision += 1 }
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
            onConfigSaved: { config in
                applier?.update(disabledPrivateFeatures: config.disabledPrivateFeatures)
                signals?.settings = config.guardSettings
            }
        )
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
    var applyProblems: [String] {
        _ = revision
        return runner.lastReports.compactMap { report in
            switch report.result {
            case .failed(let reason): "\(report.name): \(reason)"
            case .unavailable(let reason) where report.property == .appearance: "\(report.name): \(reason)"
            default: nil
            }
        }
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

    func setPaused(_ paused: Bool) { runner.setPaused(paused) }

    /// A timed pause from the CLI, a URL or an intent. False when there is nothing to pause.
    func pause(_ length: PauseLength) -> Bool { runner.pause(length) }

    func resume() { runner.resume() }

    func pick(_ quick: QuickScene) { runner.pick(quick.scene) }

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

    func choose(_ city: City?) {
        var updated = config
        updated.schedule.location.city = city
        save(updated)
    }

    /// Saves typed coordinates. Returns false when they are out of range.
    @discardableResult
    func setManual(latitude: Double, longitude: Double) -> Bool {
        guard let coordinate = Coordinate(latitude: latitude, longitude: longitude) else { return false }
        var updated = config
        updated.schedule.location.manual = coordinate
        save(updated)
        return true
    }

    func clearManual() {
        var updated = config
        updated.schedule.location.manual = nil
        save(updated)
    }

    /// A starting schedule for an empty config: Light at sunrise, Dark at sunset.
    func addStarterRules() {
        guard config.schedule.rules.isEmpty else { return }
        var updated = config
        updated.schedule.rules = [
            Rule(name: "Morning", trigger: .solar(event: .sunrise, offsetMinutes: 0, fallback: LocalTime(hour: 7, minute: 0)),
                 scene: Scene(appearance: .light)),
            Rule(name: "Evening", trigger: .solar(event: .sunset, offsetMinutes: 0, fallback: LocalTime(hour: 19, minute: 0)),
                 scene: Scene(appearance: .dark))
        ]
        save(updated)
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
    static func maxHoldName(_ seconds: TimeInterval?) -> String {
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
            configSaveError = "\(ConfigStore.configName) could not be saved: \(error)"
        }
        // The change takes effect for this session even if it could not be saved.
        config = updated
        onConfigSaved(updated)
        runner.update(config: updated)
    }
}
