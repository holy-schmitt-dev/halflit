import Foundation

/// Something that stops properties from being applied: a pause, a don't-interrupt guard signal,
/// or a manual change the user made by hand. The schedule keeps running; only applying is held.
public struct Hold: Codable, Hashable, Sendable {
    public enum Reason: Codable, Hashable, Sendable {
        case paused
        /// A guard signal such as "video call", named for display.
        case guardSignal(String)
        case manualOverride
    }

    public var reason: Reason
    /// Held properties; nil holds all of them.
    public var properties: Set<SceneProperty>?
    /// The hold ends at this instant; nil lasts until the caller removes it (guard signals).
    public var until: Date?

    public init(reason: Reason, properties: Set<SceneProperty>? = nil, until: Date? = nil) {
        self.reason = reason
        self.properties = properties
        self.until = until
    }

    public func isActive(at now: Date) -> Bool { until.map { now < $0 } ?? true }
}

/// One firing of a rule.
public struct Occurrence: Hashable, Sendable {
    public let ruleID: UUID
    /// Position in the rule list; later rules win when two fire at the same instant.
    public let ruleIndex: Int
    public let anchor: LocalDate
    public let at: Date
    public let usedFallback: Bool
}

/// The next instant the desired scene changes.
public struct Transition: Hashable, Sendable {
    public let at: Date
    /// The full desired scene from that instant on.
    public let scene: Scene
    /// Properties whose value differs from the current desired scene.
    public let changedProperties: Set<SceneProperty>
    /// Rules firing at that instant, in list order.
    public let ruleIDs: [UUID]
}

public enum RuleNotice: Hashable, Sendable {
    /// A solar rule was skipped because no location is set.
    case needsLocation(UUID)
    /// A solar rule was skipped on at least one nearby day because the sun event does not happen and it has no fallback.
    case noSolarEvent(UUID)
}

/// The state Halflit wants at one instant. Computed, never remembered: a pure function of the rules,
/// location, time zone, the injected `now` and the active holds.
public struct DesiredState: Hashable, Sendable {
    /// What the schedule wants now, before holds.
    public let scene: Scene
    /// The rule that set each property's current value.
    public let sources: [SceneProperty: UUID]
    /// The most recent rule firing at or before now.
    public let latest: Occurrence?
    /// Properties not to apply right now because of an active hold.
    public let held: Set<SceneProperty>
    /// `scene` without the held properties: what an engine should apply now.
    public let toApply: Scene
    /// The next instant the desired scene changes, within `windowDays`.
    public let next: Transition?
    /// The next instant each property's desired value changes, within `windowDays`.
    public let nextChange: [SceneProperty: Date]
    public let notices: Set<RuleNotice>

    /// Days searched before and after today. A week plus one day, so a rule limited to one weekday
    /// is still found as the most recent setter of its properties.
    public static let windowDays = 8

    public static func evaluate(rules: [Rule], location: Coordinate?, timeZone: TimeZone, now: Date, holds: [Hold] = []) -> DesiredState {
        let (occurrences, notices) = Self.occurrences(rules: rules, location: location, timeZone: timeZone, around: now)

        var scene = Scene()
        var sources: [SceneProperty: UUID] = [:]
        var latest: Occurrence?
        var index = 0
        while index < occurrences.count, occurrences[index].at <= now {
            let o = occurrences[index]
            let fired = rules[o.ruleIndex].scene
            scene = scene.merging(fired)
            for p in fired.setProperties { sources[p] = o.ruleID }
            latest = o
            index += 1
        }

        var running = scene
        var next: Transition?
        var nextChange: [SceneProperty: Date] = [:]
        while index < occurrences.count {
            let at = occurrences[index].at
            var ids: [UUID] = []
            while index < occurrences.count, occurrences[index].at == at {
                running = running.merging(rules[occurrences[index].ruleIndex].scene)
                ids.append(occurrences[index].ruleID)
                index += 1
            }
            let changed = Set(SceneProperty.allCases.filter { running.only($0) != scene.only($0) })
            for p in changed where nextChange[p] == nil { nextChange[p] = at }
            if next == nil, !changed.isEmpty {
                next = Transition(at: at, scene: running, changedProperties: changed, ruleIDs: ids)
            }
        }

        var held = Set<SceneProperty>()
        for hold in holds where hold.isActive(at: now) {
            held.formUnion(hold.properties ?? Set(SceneProperty.allCases))
        }

        return DesiredState(
            scene: scene, sources: sources, latest: latest, held: held,
            toApply: scene.removing(held), next: next, nextChange: nextChange, notices: notices
        )
    }

    /// A "pause until next switch" hold: holds the given properties (nil for all) until the next time
    /// any of them changes. Nil when none of them changes within the window.
    public func pauseUntilNextSwitch(_ properties: Set<SceneProperty>? = nil) -> Hold? {
        let targets = properties ?? Set(SceneProperty.allCases)
        guard let until = targets.compactMap({ nextChange[$0] }).min() else { return nil }
        return Hold(reason: .paused, properties: properties, until: until)
    }

    /// Every firing of the enabled rules for anchor days within `windowDays` of the local date of `now`,
    /// sorted by time, then list order.
    public static func occurrences(rules: [Rule], location: Coordinate?, timeZone: TimeZone, around now: Date) -> ([Occurrence], Set<RuleNotice>) {
        let today = LocalDate(now, in: timeZone)
        var result: [Occurrence] = []
        var notices = Set<RuleNotice>()
        for (index, rule) in rules.enumerated() where rule.isEnabled && !rule.scene.isEmpty {
            for offset in -windowDays...windowDays {
                let anchor = today.adding(days: offset)
                switch rule.firing(on: anchor, location: location, timeZone: timeZone) {
                case .at(let at, let usedFallback):
                    result.append(Occurrence(ruleID: rule.id, ruleIndex: index, anchor: anchor, at: at, usedFallback: usedFallback))
                case .notToday:
                    break
                case .needsLocation:
                    notices.insert(.needsLocation(rule.id))
                case .noSolarEvent:
                    notices.insert(.noSolarEvent(rule.id))
                }
            }
        }
        result.sort { ($0.at, $0.ruleIndex) < ($1.at, $1.ruleIndex) }
        return (result, notices)
    }
}
