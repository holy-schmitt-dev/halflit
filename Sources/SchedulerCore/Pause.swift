import Foundation

/// How long the user pauses the schedule (docs/SPEC.md 6.6). While paused the schedule keeps
/// running; only applying is held. When a pause ends the engine applies the desired state at that
/// moment, so only the latest switch lands.
public enum PauseLength: Codable, Hashable, Sendable {
    /// A fixed length of elapsed time, for example one hour. Elapsed, not wall-clock, so an hour is
    /// always 3,600 seconds even when the clocks change during it.
    case duration(TimeInterval)
    /// Until the next local midnight in the given time zone.
    case untilTomorrow
    /// Until the user resumes.
    case indefinitely
    /// "Hold": keep the current scene until the next time a held property's desired value changes.
    case untilNextSwitch

    public static let oneHour = PauseLength.duration(3_600)
}

extension Hold {
    /// A pause hold for `properties` (nil for all), or nil when there is nothing to pause: a duration
    /// that is not a positive finite number, or a hold with no switch coming within the schedule window.
    public static func pause(_ length: PauseLength, properties: Set<SceneProperty>? = nil, now: Date,
                             timeZone: TimeZone, state: DesiredState) -> Hold? {
        switch length {
        case .duration(let seconds):
            guard seconds.isFinite, seconds > 0 else { return nil }
            return Hold(reason: .paused, properties: properties, until: now.addingTimeInterval(seconds))
        case .untilTomorrow:
            let tomorrow = LocalDate(now, in: timeZone).adding(days: 1)
            return Hold(reason: .paused, properties: properties, until: ZoneMath.instant(tomorrow, LocalTime(hour: 0, minute: 0), in: timeZone))
        case .indefinitely:
            return Hold(reason: .paused, properties: properties, until: nil)
        case .untilNextSwitch:
            return state.pauseUntilNextSwitch(properties)
        }
    }

    public var isPause: Bool { reason == .paused }
}

extension Array where Element == Hold {
    /// These holds without the ones that ended at or before `now`.
    public func pruned(at now: Date) -> [Hold] { filter { $0.isActive(at: now) } }

    /// These holds without any pause: what "Resume" does. Guard holds and manual overrides stay.
    public func resumed() -> [Hold] { filter { !$0.isPause } }
}
