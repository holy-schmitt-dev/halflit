import Foundation

/// The versioned, Codable schedule document: ordered rules (later rules win ties) and location choices.
/// Decoding rejects newer schema versions and invalid values instead of guessing.
public struct Schedule: Codable, Hashable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var rules: [Rule]
    public var location: LocationSettings

    public init(rules: [Rule] = [], location: LocationSettings = LocationSettings()) {
        self.schemaVersion = Schedule.currentSchemaVersion
        self.rules = rules
        self.location = location
    }

    private enum CodingKeys: String, CodingKey { case schemaVersion, rules, location }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decode(Int.self, forKey: .schemaVersion)
        guard (1...Schedule.currentSchemaVersion).contains(schemaVersion) else {
            throw ValidationError.unsupportedSchemaVersion(schemaVersion)
        }
        rules = try c.decode([Rule].self, forKey: .rules)
        location = try c.decodeIfPresent(LocationSettings.self, forKey: .location) ?? LocationSettings()
        try validate()
    }

    public func validate() throws(ValidationError) {
        var seen = Set<UUID>()
        for rule in rules {
            guard seen.insert(rule.id).inserted else { throw .duplicateRuleID(rule.id) }
            try rule.validate()
        }
    }

    /// The desired state now, resolving the location through the ladder for `timeZone`.
    public func desiredState(now: Date, timeZone: TimeZone, holds: [Hold] = []) -> DesiredState {
        DesiredState.evaluate(
            rules: rules,
            location: location.resolve(timeZoneID: timeZone.identifier)?.coordinate,
            timeZone: timeZone,
            now: now,
            holds: holds
        )
    }
}
