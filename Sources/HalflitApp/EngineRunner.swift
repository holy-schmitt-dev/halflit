import AppKit
import os
import PlatformKit
import SchedulerCore

// MARK: - Seams

/// Arms one wall-clock wake-up, replacing any earlier one. Tests use a fake.
@MainActor protocol WakeScheduler: AnyObject {
    func schedule(at date: Date, _ action: @escaping @MainActor @Sendable () -> Void)
}

@MainActor final class TimerWakeScheduler: WakeScheduler {
    private var timer: Timer?

    func schedule(at date: Date, _ action: @escaping @MainActor @Sendable () -> Void) {
        timer?.invalidate()
        // A timer does not fire during sleep; the wake notification re-evaluates instead.
        let timer = Timer(fire: date, interval: 0, repeats: false) { _ in
            MainActor.assumeIsolated { action() }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }
}

/// One feature's result after an apply.
struct AppliedFeature: Hashable, Sendable {
    let property: SceneProperty
    let name: String
    let result: FeatureResult
}

/// Reads and changes the system for the engine. The app uses `SystemSceneApplier`; tests use a fake.
@MainActor protocol SceneApplying: AnyObject {
    /// What the system shows now, for the properties that can be read without side effects.
    func observe() -> Scene
    /// Applies the properties `scene` sets. `completion` may run more than once (private features
    /// report later), always on the main actor.
    func apply(_ scene: Scene, completion: @escaping @MainActor @Sendable ([AppliedFeature]) -> Void)
    /// What the adapters took over, to persist for a restore after relaunch.
    var originals: Originals { get }
    /// Turns off macOS Appearance Auto because the user chose Allow. Throws when it
    /// could not be turned off. Appliers that cannot change it throw by default.
    func turnOffMacOSAuto() throws
}

extension SceneApplying {
    func turnOffMacOSAuto() throws {
        throw PlatformError("This build cannot turn off macOS Auto")
    }
}

// MARK: - Engine

/// Runs the schedule (docs/SPEC.md 5.1): steps the pure engine in SchedulerCore, applies the result,
/// and arms one timer for the next step. Re-evaluates on wake, clock change, time zone change, screen
/// change and config change. Logs with os.Logger only.
@MainActor final class EngineRunner {
    enum Reason: String, Sendable {
        case launch, timer, wake, clockChange, timeZoneChange, screenChange, configChange, user
    }

    /// The longest the runner sleeps between steps, so a day rollover or a missed notification is
    /// caught within the hour.
    static let maxSleep: TimeInterval = 3_600

    private(set) var config: AppConfig
    private(set) var state: RuntimeState
    private(set) var lastStep: EngineStep?
    private(set) var lastReports: [AppliedFeature] = []
    private(set) var armedAt: Date?
    private(set) var saveError: String?

    /// Runs after every evaluation and every apply result.
    var onChange: (() -> Void)?
    /// Runs with each batch of apply results, before `onChange`.
    var onReports: (([AppliedFeature]) -> Void)?
    /// Runs on a system event, before the evaluation it triggers.
    var onSystemEvent: ((Reason) -> Void)?

    private let applier: any SceneApplying
    private let signals: any GuardSignals
    private let wake: any WakeScheduler
    private let now: () -> Date
    private let timeZone: () -> TimeZone
    private let saveState: (RuntimeState) throws -> Void
    private var observers: [(NotificationCenter, any NSObjectProtocol)] = []
    private let log = Logger(subsystem: "com.holyschmittstudios.Halflit", category: "engine")

    init(config: AppConfig, state: RuntimeState, applier: any SceneApplying, signals: any GuardSignals,
         wake: any WakeScheduler, now: @escaping () -> Date, timeZone: @escaping () -> TimeZone,
         saveState: @escaping (RuntimeState) throws -> Void) {
        self.config = config
        self.state = state
        self.applier = applier
        self.signals = signals
        self.wake = wake
        self.now = now
        self.timeZone = timeZone
        self.saveState = saveState
    }

    /// The location solar rules use now, walked down the ladder in SchedulerCore.
    var location: ResolvedLocation? { config.schedule.location.resolve(timeZoneID: timeZone().identifier) }

    var isPaused: Bool { !state.pauses.isEmpty }

    func hasOverride(at date: Date) -> Bool { state.overrides.contains { $0.isActive(at: date) } }

    // MARK: Events

    /// Re-evaluates on the system notifications. Pass `NSWorkspace.shared.notificationCenter` and
    /// `NotificationCenter.default` in the app; tests pass fresh centers.
    func observe(workspace: NotificationCenter, local: NotificationCenter) {
        add(workspace, NSWorkspace.didWakeNotification, .wake)
        add(local, .NSSystemClockDidChange, .clockChange)
        add(local, .NSSystemTimeZoneDidChange, .timeZoneChange)
        add(local, NSApplication.didChangeScreenParametersNotification, .screenChange)
    }

    func stopObserving() {
        for (center, token) in observers { center.removeObserver(token) }
        observers = []
    }

    private func add(_ center: NotificationCenter, _ name: Notification.Name, _ reason: Reason) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.handle(reason) }
        }
        observers.append((center, token))
    }

    func handle(_ reason: Reason) {
        switch reason {
        case .timeZoneChange:
            NSTimeZone.resetSystemTimeZone()
        case .screenChange:
            // A new display has not had the wallpaper yet; forget it so the pair is applied again.
            // The controller leaves displays that already show the right picture alone.
            state.lastApplied.wallpaper = nil
        default:
            break
        }
        onSystemEvent?(reason)
        evaluate(reason)
    }

    /// A new config takes effect at once.
    func update(config: AppConfig) {
        self.config = config
        evaluate(.configChange)
    }

    // MARK: Step

    /// One engine step: notice manual changes, decide with the guard, apply, arm the next wake.
    /// - Parameter force: the user chose "apply anyway" while a guard signal is on.
    func evaluate(_ reason: Reason, force: Bool = false) {
        let now = now()
        let timeZone = timeZone()
        let coordinate = config.schedule.location.resolve(timeZoneID: timeZone.identifier)?.coordinate
        let rules = config.schedule.rules
        var controls = controls()

        let observed = applier.observe()
        noticeManualChanges(observed: observed, controls: &controls, coordinate: coordinate, timeZone: timeZone, now: now)
        let current = state.lastApplied.merging(observed)

        // Read the guard signals only when there is something to apply (docs/SPEC.md 6.6).
        let preview = DesiredState.evaluate(rules: rules, location: coordinate, timeZone: timeZone, now: now,
                                            holds: controls.holds(at: now))
        let pending = !preview.toApply.differences(from: current).isEmpty
        let active = pending ? signals.activeSignals() : []

        let step = controls.step(rules: rules, location: coordinate, timeZone: timeZone, now: now,
                                 current: current, signals: active, force: force)
        store(controls)
        lastStep = step
        log.info("Step (\(reason.rawValue, privacy: .public)): \(Self.describe(step.decision), privacy: .public)")

        if let scene = step.decision.toApply { apply(scene) }
        arm(now: now, wakeAt: step.wakeAt)
        persist()
        onChange?()
    }

    /// The user paused or resumed the schedule from the popover.
    func setPaused(_ paused: Bool) {
        if paused { pause(.indefinitely) } else { resume() }
    }

    /// Pauses for `length` (from the popover, the CLI, a URL or an intent). Returns false when there
    /// was nothing to pause, for example "until the next switch" with no switch coming.
    @discardableResult
    func pause(_ length: PauseLength) -> Bool {
        var controls = controls()
        let now = now()
        let timeZone = timeZone()
        let desired = config.schedule.desiredState(now: now, timeZone: timeZone, holds: controls.holds(at: now))
        let added = controls.pause(length, now: now, timeZone: timeZone, state: desired)
        store(controls)
        log.info("Paused: \(added, privacy: .public)")
        evaluate(.user)
        return added
    }

    func resume() {
        var controls = controls()
        controls.resume()
        store(controls)
        log.info("Resumed")
        evaluate(.user)
    }

    /// The user picked a quick scene: apply it now and keep it until a rule next sets those properties.
    func pick(_ scene: Scene) {
        let now = now()
        let timeZone = timeZone()
        let coordinate = config.schedule.location.resolve(timeZoneID: timeZone.identifier)?.coordinate
        var controls = controls()
        if let override = ManualOverride.picked(scene, rules: config.schedule.rules, location: coordinate,
                                                timeZone: timeZone, now: now) {
            controls.add(override)
            store(controls)
        }
        var changes = scene.differences(from: state.lastApplied.merging(applier.observe()))
        // Appearance is always tried, so a pick that cannot take effect (macOS on Auto) says why even
        // when the system already shows that appearance. An unchanged appearance reports "Already".
        if changes.appearance == nil { changes.appearance = scene.appearance }
        if !changes.isEmpty { apply(changes) }
        evaluate(.user)
    }

    /// The user chose Auto: drop their picks and hand changes so the schedule decides again. Pauses
    /// stay; the schedule's scene applies when they end.
    func followSchedule() {
        state.overrides = []
        log.info("Following the schedule")
        evaluate(.user)
    }

    /// The user chose Allow on the Appearance permission card: turn Auto off, then apply what
    /// the schedule (or the user's pick) calls for now. Returns why Auto could not be turned off, or nil.
    func allowAppearanceManagement() -> String? {
        do {
            try applier.turnOffMacOSAuto()
        } catch {
            log.error("Could not turn off macOS Auto: \(String(describing: error), privacy: .public)")
            return "\(error)"
        }
        log.info("Turned off macOS Auto at the user's request")
        // Apply again even when the last step already wanted this appearance: it was refused while Auto was on.
        lastReports = lastReports.filter { $0.property != .appearance }
        var again = lastStep?.state.toApply ?? Scene()
        // Appearance is always retried, as a pick does, so the result replaces the old Auto refusal.
        if again.appearance == nil {
            again.appearance = lastStep?.state.scene.appearance ?? overrideAppearance(at: now())
        }
        if !again.setProperties.isEmpty { apply(again) }
        evaluate(.user)
        return nil
    }

    /// The appearance the user picked or set by hand, while that lasts.
    func overrideAppearance(at date: Date) -> Appearance? {
        state.overrides.last { override in
            override.scene.appearance != nil && (override.until[.appearance].map { date < $0 } ?? false)
        }?.scene.appearance
    }

    func noteLocationFix(at date: Date) {
        state.lastLocationFix = date
        persist()
    }

    // MARK: Helpers

    private func controls() -> ScheduleControls {
        ScheduleControls(pauses: state.pauses, overrides: state.overrides, guardPolicy: config.guardPolicy,
                         guardState: state.guardState, detectsManualChanges: config.detectsManualChanges)
    }

    private func store(_ controls: ScheduleControls) {
        state.pauses = controls.pauses
        state.overrides = controls.overrides
        state.guardState = controls.guardState
    }

    /// A property Halflit set that the system now shows differently was changed by hand. It becomes an
    /// override (if that setting is on), and what the system shows becomes the new baseline, so the
    /// same change is not detected again and the next rule firing applies the schedule.
    private func noticeManualChanges(observed: Scene, controls: inout ScheduleControls, coordinate: Coordinate?,
                                     timeZone: TimeZone, now: Date) {
        let changed = state.lastApplied.setProperties.filter {
            observed.isSet($0) && observed.only($0) != state.lastApplied.only($0)
        }
        guard !changed.isEmpty else { return }
        controls.noticeManualChanges(lastApplied: state.lastApplied, observed: observed, rules: config.schedule.rules,
                                     location: coordinate, timeZone: timeZone, now: now)
        for property in changed { state.lastApplied.copy(property, from: observed) }
        log.info("Changed outside Halflit: \(changed.sorted().map(\.rawValue).joined(separator: ", "), privacy: .public)")
    }

    private func apply(_ scene: Scene) {
        log.info("Applying \(scene.setProperties.sorted().map(\.rawValue).joined(separator: ", "), privacy: .public)")
        applier.apply(scene) { [weak self] reports in self?.record(reports, from: scene) }
    }

    /// Remembers what took effect. A property that failed stays pending and is tried again on the next step.
    private func record(_ reports: [AppliedFeature], from scene: Scene) {
        for (property, results) in Dictionary(grouping: reports, by: \.property)
        where results.allSatisfy({ Self.settles(property, $0.result) }) {
            state.lastApplied.copy(property, from: scene)
        }
        for report in reports {
            switch report.result {
            case .failed(let reason):
                log.error("\(report.name, privacy: .public) failed: \(reason, privacy: .public)")
            case .unavailable(let reason):
                log.notice("\(report.name, privacy: .public) unavailable: \(reason, privacy: .public)")
            case .applied, .skipped:
                log.info("\(report.name, privacy: .public): \(Self.describe(report.result), privacy: .public)")
            }
        }
        let names = Set(reports.map(\.name))
        lastReports = lastReports.filter { !names.contains($0.name) } + reports
        state.originals = applier.originals
        persist()
        onReports?(reports)
        onChange?()
    }

    /// Whether a result means the engine should stop trying this value. Unavailable appearance stays
    /// pending: the system still shows the old value, and recording it would look like a manual change.
    static func settles(_ property: SceneProperty, _ result: FeatureResult) -> Bool {
        switch result {
        case .applied, .skipped: true
        case .unavailable: property != .appearance
        case .failed: false
        }
    }

    private func arm(now: Date, wakeAt: Date?) {
        let target = min(wakeAt ?? .distantFuture, now.addingTimeInterval(Self.maxSleep))
        armedAt = target
        wake.schedule(at: target) { [weak self] in self?.handle(.timer) }
    }

    private func persist() {
        do {
            try saveState(state)
            saveError = nil
        } catch {
            saveError = "\(error)"
            log.error("Could not save the runtime state: \(String(describing: error), privacy: .public)")
        }
    }

    private static func describe(_ decision: GuardDecision) -> String {
        switch decision {
        case .nothingPending: "nothing to change"
        case .apply(let scene): "apply \(scene.setProperties.sorted().map(\.rawValue).joined(separator: ", "))"
        case .applyAnyway(let scene): "apply anyway \(scene.setProperties.sorted().map(\.rawValue).joined(separator: ", "))"
        case .deferred(let signals, _, _): "held for \(signals.sorted().map(\.rawValue).joined(separator: ", "))"
        }
    }

    private static func describe(_ result: FeatureResult) -> String {
        switch result {
        case .applied: "applied"
        case .skipped(let reason), .unavailable(let reason), .failed(let reason): reason
        }
    }
}

// MARK: - The real applier

/// Applies scenes on this Mac: appearance, wallpaper and dev themes through PlatformKit, and the
/// private features through the helper. Built only by the app, never by tests.
@MainActor final class SystemSceneApplier: SceneApplying {
    private let appearance: any AppearanceAdapter
    private let wallpaper: WallpaperController
    private let terminal: TerminalThemeAdapter
    private let xcode: XcodeThemeAdapter
    private let editors: [EditorSettingsAdapter]
    private let platform: SceneApplier
    private let privateFeatures: PrivateFeatureApplier

    init(originals: Originals, disabledPrivateFeatures: Set<String>, home: URL) {
        let scripts = NSAppleScriptRunner()
        let defaults = SystemDefaultsStore()
        let apps = WorkspaceAppEnvironment()
        appearance = SystemAppearanceAdapter(scripts: scripts, defaults: defaults)
        wallpaper = WallpaperController(adapter: WorkspaceWallpaperAdapter(), originals: originals.wallpapers)
        terminal = TerminalThemeAdapter(scripts: scripts, apps: apps, originalProfile: originals.terminalProfile)
        xcode = XcodeThemeAdapter(defaults: defaults, apps: apps, snapshots: originals.xcode)
        editors = [DevApp.vsCode, .cursor].compactMap { app in
            EditorSettingsAdapter.defaultSettingsURL(for: app, home: home).map {
                EditorSettingsAdapter(app: app, settingsURL: $0, snapshots: originals.editors[app.rawValue] ?? [:])
            }
        }
        platform = SceneApplier(appearance: appearance, wallpaper: wallpaper,
                                devThemes: [terminal, ITerm2ThemeAdapter(), xcode] + editors,
                                shortcuts: ProcessShortcutsRunner())
        privateFeatures = PrivateFeatureApplier(disabled: disabledPrivateFeatures)
    }

    func update(disabledPrivateFeatures: Set<String>) { privateFeatures.update(disabled: disabledPrivateFeatures) }

    func observe() -> Scene { Scene(appearance: try? appearance.current()) }

    func turnOffMacOSAuto() throws { try appearance.turnOffMacOSAuto() }

    func apply(_ scene: Scene, completion: @escaping @MainActor @Sendable ([AppliedFeature]) -> Void) {
        let publicPart = scene.removing(PrivateFeatureApplier.properties)
        var reports = platform.apply(publicPart).map(Self.report)
        if scene.rampSeconds != nil {
            reports.append(AppliedFeature(property: .rampSeconds, name: "Ramp", result: .skipped("Ramps are not in this build")))
        }
        if !reports.isEmpty { completion(reports) }
        privateFeatures.apply(scene.removing(Set(SceneProperty.allCases).subtracting(PrivateFeatureApplier.properties))) { changes in
            completion(changes.map(Self.report))
        }
    }

    var originals: Originals {
        Originals(wallpapers: wallpaper.originals, terminalProfile: terminal.originalProfile, xcode: xcode.snapshots,
                  editors: Dictionary(uniqueKeysWithValues: editors.map { ($0.app.rawValue, $0.snapshots) }))
    }

    private static func report(_ outcome: FeatureOutcome) -> AppliedFeature {
        let property: SceneProperty
        let name: String
        switch outcome.feature {
        case .appearance: (property, name) = (.appearance, "Appearance")
        case .trueTone: (property, name) = (.trueTone, "True Tone")
        case .nightShift: (property, name) = (.nightShift, "Night Shift")
        case .wallpaper: (property, name) = (.wallpaper, "Wallpaper")
        case .devTheme(let app): (property, name) = (.devThemes, "\(app.displayName) theme")
        case .displayBrightness: (property, name) = (.displayBrightness, "Display brightness")
        case .keyboardBacklight: (property, name) = (.keyboardBacklight, "Keyboard backlight")
        case .focusShortcut: (property, name) = (.focusShortcut, "Focus Shortcut")
        }
        return AppliedFeature(property: property, name: name, result: outcome.result)
    }

    private static func report(_ change: PrivateChange) -> AppliedFeature {
        let result: FeatureResult = switch change.result {
        case .verified: .applied
        case .unavailable(let reason): .unavailable(reason)
        case .failed(let reason): .failed(reason)
        }
        return AppliedFeature(property: change.property, name: change.name, result: result)
    }
}
