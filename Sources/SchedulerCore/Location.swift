import Foundation

/// A latitude and longitude in degrees, always rounded to two decimals (about 1 km), which is all
/// sunrise and sunset need and all Halflit ever keeps.
public struct Coordinate: Codable, Hashable, Sendable {
    public let latitude: Double
    public let longitude: Double

    /// Returns nil for non-finite values, latitude outside -90...90 or longitude outside -180...180.
    public init?(latitude: Double, longitude: Double) {
        guard latitude.isFinite, longitude.isFinite,
              (-90...90).contains(latitude), (-180...180).contains(longitude) else { return nil }
        self.latitude = (latitude * 100).rounded() / 100
        self.longitude = (longitude * 100).rounded() / 100
    }

    private enum CodingKeys: String, CodingKey { case latitude, longitude }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let lat = try c.decode(Double.self, forKey: .latitude)
        let lon = try c.decode(Double.self, forKey: .longitude)
        guard let valid = Coordinate(latitude: lat, longitude: lon) else {
            throw DecodingError.dataCorruptedError(forKey: .latitude, in: c, debugDescription: "Coordinate out of range")
        }
        self = valid
    }
}

/// Where a location came from, in the order Halflit prefers them (docs/SPEC.md 5.4).
public enum LocationSource: String, Codable, CaseIterable, Sendable {
    /// A one-shot, reduced-accuracy fix from the system, obtained by the app target (not this module).
    case approximateFix
    /// A city the user picked from the bundled offline list.
    case city
    /// Latitude and longitude the user typed.
    case manual
    /// A rough guess from the time zone. Solar rules show an "approximate" notice when this is used.
    case timeZoneDefault
}

/// A place in the bundled offline city list.
public struct City: Codable, Hashable, Sendable, Identifiable {
    public let name: String
    public let countryCode: String
    public let coordinate: Coordinate
    public let timeZoneID: String

    public var id: String { "\(name), \(countryCode)" }
}

/// The user's location choices as stored in the config. Holds data only; this module never asks the system for a location.
public struct LocationSettings: Codable, Hashable, Sendable {
    /// Whether the user allowed the app to use a system location fix.
    public var useSystemLocation: Bool
    /// The last approximate fix the app obtained, already rounded.
    public var lastFix: Coordinate?
    public var city: City?
    public var manual: Coordinate?

    public init(useSystemLocation: Bool = false, lastFix: Coordinate? = nil, city: City? = nil, manual: Coordinate? = nil) {
        self.useSystemLocation = useSystemLocation
        self.lastFix = lastFix
        self.city = city
        self.manual = manual
    }

    /// Walks the ladder: system fix (if allowed), picked city, manual coordinates, then the time-zone default.
    /// Returns nil when nothing applies; fixed-time rules still work without a location.
    public func resolve(timeZoneID: String) -> ResolvedLocation? {
        if useSystemLocation, let lastFix { return ResolvedLocation(coordinate: lastFix, source: .approximateFix) }
        if let city { return ResolvedLocation(coordinate: city.coordinate, source: .city) }
        if let manual { return ResolvedLocation(coordinate: manual, source: .manual) }
        if let guess = Cities.defaultCity(forTimeZoneID: timeZoneID) {
            return ResolvedLocation(coordinate: guess.coordinate, source: .timeZoneDefault)
        }
        return nil
    }
}

public struct ResolvedLocation: Hashable, Sendable {
    public let coordinate: Coordinate
    public let source: LocationSource
    public var isApproximate: Bool { source == .timeZoneDefault }
}
