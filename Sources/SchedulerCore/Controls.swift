import Foundation

/// The user's hands on the schedule: pauses, manual overrides and the don't-interrupt guard, wired
/// into `DesiredState`. Pure state; the app persists it and calls `step` on every timer, wake, clock
/// or time zone change, config change and guard signal change.
public struct ScheduleControls: Codable, Hashable, Sendable {
    public var pauses: [Hold]
    public var overrides: [ManualOverride]
    public var guardPolicy: GuardPolicy
    public var guardState: GuardState
    /// Treat a change the user makes outside Halflit as an override (docs/SPEC.md 5.2). A setting.
    public var detectsManualChanges: Bool

    public init(pauses: [Hold] = [], overrides: [ManualOverride] = [], guardPolicy: GuardPolicy = GuardPolicy(),
                guardState: GuardState = GuardState(), detectsManualChanges: Bool = true) {
        self.pauses = pauses
        self.overrides = overrides
        self.guardPolicy = guardPolicy
        self.guardState = guardState
        self.detectsManualChanges = detectsManualChanges
    }

    /// Every pause and override hold still in effect at `now`.
    public func holds(at now: Date) -> [Hold] {
        (pauses + overrides.flatMap(\.holds)).pruned(at: now)
    }

    public var isPaused: Bool { !pauses.isEmpty }

    /// Adds a pause. Returns false when there is nothing to pause (see `Hold.pause`).
    @discardableResult
    public mutating func pause(_ length: PauseLength, properties: Set<SceneProperty>? = nil, now: Date,
                               timeZone: TimeZone, state: DesiredState) -> Bool {
        guard let hold = Hold.pause(length, properties: properties, now: now, timeZone: timeZone, state: state) else { return false }
        pauses.append(hold)
        return true
    }

    /// Ends every pause. Overrides and the guard are unaffected.
    public mutating func resume() { pauses = pauses.resumed() }

    /// Adds an override. A property overridden again takes the newer value and end time.
    public mutating func add(_ override: ManualOverride) {
        let taken = Set(override.until.keys)
        overrides = overrides.compactMap { old in
            var kept = old
            kept.scene = old.scene.removing(taken)
            for p in taken { kept.until[p] = nil }
            return kept.until.isEmpty ? nil : kept
        }
        overrides.append(override)
    }

    /// Records a change the user made outside Halflit as an override, if turned on and anything changed.
    public mutating func noticeManualChanges(lastApplied: Scene, observed: Scene, rules: [Rule], location: Coordinate?,
                                             timeZone: TimeZone, now: Date) {
        guard detectsManualChanges,
              let override = ManualOverride.detected(lastApplied: lastApplied, observed: observed, rules: rules,
                                                     location: location, timeZone: timeZone, now: now)
        else { return }
        add(override)
    }

    /// Drops pauses and override properties that have ended.
    public mutating func prune(at now: Date) {
        pauses = pauses.pruned(at: now)
        overrides = overrides.compactMap { old in
            var kept = old
            for (p, end) in old.until where now >= end {
                kept.until[p] = nil
                kept.scene = kept.scene.removing([p])
            }
            return kept.until.isEmpty ? nil : kept
        }
    }

    /// One engine tick.
    /// - Parameters:
    ///   - current: what the system shows now for the properties Halflit manages.
    ///   - signals: the guard signals that are on now.
    ///   - force: the user pressed "apply anyway".
    public mutating func step(rules: [Rule], location: Coordinate?, timeZone: TimeZone, now: Date,
                              current: Scene, signals: Set<GuardSignal>, force: Bool = false) -> EngineStep {
        prune(at: now)
        let holds = holds(at: now)
        let state = DesiredState.evaluate(rules: rules, location: location, timeZone: timeZone, now: now, holds: holds)
        let decision = guardPolicy.decide(pending: state.toApply.differences(from: current), signals: signals,
                                          now: now, force: force, state: &guardState)
        var wakes = holds.compactMap(\.until)
        if let next = state.next?.at { wakes.append(next) }
        if case .deferred(_, let retry, _) = decision { wakes.append(retry) }
        return EngineStep(state: state, decision: decision, wakeAt: wakes.filter { $0 > now }.min())
    }
}

public struct EngineStep: Hashable, Sendable {
    /// The desired state with pauses and overrides applied.
    public let state: DesiredState
    /// What to apply now, after the guard.
    public let decision: GuardDecision
    /// When to step again: the next switch, the end of a pause or override, or the next guard check.
    /// Nil when nothing is scheduled.
    public let wakeAt: Date?
}
