import Foundation

/// The user chose values by hand: picked a scene in Halflit, or changed a setting outside Halflit
/// (docs/SPEC.md 5.2). Each chosen property stays as the user left it until the next time a rule that
/// sets that property fires, then the schedule takes over again.
///
/// The end is the next rule firing, not the next change of the desired value: when the user turns dark
/// mode off and the only rule sets dark every evening, the desired value never changes, but the
/// evening firing still ends the override.
public struct ManualOverride: Codable, Hashable, Sendable {
    /// The values the user chose. Only the set properties are overridden.
    public var scene: Scene
    /// When each overridden property returns to the schedule.
    public var until: [SceneProperty: Date]

    public init(scene: Scene, until: [SceneProperty: Date]) {
        self.scene = scene
        self.until = until
    }

    /// One hold per overridden property, to pass to `DesiredState.evaluate`.
    public var holds: [Hold] {
        until.keys.sorted().map { Hold(reason: .manualOverride, properties: [$0], until: until[$0]) }
    }

    public func isActive(at now: Date) -> Bool { until.values.contains { now < $0 } }

    /// The user picked `scene`. Nil when no rule sets any of its properties within the schedule window,
    /// because then the schedule never touches them and there is nothing to hold.
    public static func picked(_ scene: Scene, rules: [Rule], location: Coordinate?, timeZone: TimeZone, now: Date) -> ManualOverride? {
        let firings = nextFirings(of: scene.setProperties, rules: rules, location: location, timeZone: timeZone, after: now)
        guard !firings.isEmpty else { return nil }
        var chosen = Scene()
        for p in firings.keys { chosen.copy(p, from: scene) }
        return ManualOverride(scene: chosen, until: firings)
    }

    /// Compares what Halflit last applied with what the system shows now. A property Halflit set that
    /// now reads differently was changed by hand and becomes an override. Nil when nothing changed.
    public static func detected(lastApplied: Scene, observed: Scene, rules: [Rule], location: Coordinate?,
                                timeZone: TimeZone, now: Date) -> ManualOverride? {
        var changed = Scene()
        for p in lastApplied.setProperties where observed.isSet(p) && observed.only(p) != lastApplied.only(p) {
            changed.copy(p, from: observed)
        }
        guard !changed.isEmpty else { return nil }
        return picked(changed, rules: rules, location: location, timeZone: timeZone, now: now)
    }

    /// The first instant after `now` at which an enabled rule setting each property fires, within the
    /// schedule window. Properties no rule sets are left out.
    public static func nextFirings(of properties: Set<SceneProperty>, rules: [Rule], location: Coordinate?,
                                   timeZone: TimeZone, after now: Date) -> [SceneProperty: Date] {
        let (occurrences, _) = DesiredState.occurrences(rules: rules, location: location, timeZone: timeZone, around: now)
        var result: [SceneProperty: Date] = [:]
        for o in occurrences where o.at > now {
            for p in rules[o.ruleIndex].scene.setProperties.intersection(properties) where result[p] == nil {
                result[p] = o.at
            }
        }
        return result
    }
}
