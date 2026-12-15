import CoreLocation
import SchedulerCore

enum LocationPermission: Sendable {
    case notDetermined, allowed
    /// Denied, restricted, or Location Services is off.
    case denied
}

/// One-shot approximate location fixes. Tests use a fake.
@MainActor protocol LocationFixing: AnyObject {
    var permission: LocationPermission { get }
    /// Runs when the user answers the permission prompt or changes it in System Settings.
    var onPermissionChange: (() -> Void)? { get set }
    func requestPermission()
    /// Asks for one approximate fix. `completion` gets nil when none arrives.
    func requestFix(_ completion: @escaping @MainActor (Coordinate?) -> Void)
}

/// CoreLocation with reduced accuracy (kilometers), one fix per request, on this Mac only. No
/// geocoding or maps: those use the network (CLAUDE.md), so place names come from the bundled city list.
///
/// The bundled app needs NSLocationWhenInUseUsageDescription in its Info.plist (a later manual step).
// UNVERIFIED ON HARDWARE: the permission prompt from an accessory app (spike S5).
@MainActor final class CoreLocationFixer: NSObject, LocationFixing, @preconcurrency CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var waiting: [@MainActor (Coordinate?) -> Void] = []
    var onPermissionChange: (() -> Void)?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyReduced
    }

    var permission: LocationPermission {
        switch manager.authorizationStatus {
        case .notDetermined: .notDetermined
        case .authorizedAlways, .authorizedWhenInUse: .allowed
        default: .denied
        }
    }

    func requestPermission() { manager.requestWhenInUseAuthorization() }

    func requestFix(_ completion: @escaping @MainActor (Coordinate?) -> Void) {
        waiting.append(completion)
        if waiting.count == 1 { manager.requestLocation() }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let fix = locations.last.flatMap { Coordinate(latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude) }
        finish(fix)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: any Error) { finish(nil) }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) { onPermissionChange?() }

    private func finish(_ fix: Coordinate?) {
        let callbacks = waiting
        waiting = []
        for callback in callbacks { callback(fix) }
    }
}

/// Walks the location ladder (docs/SPEC.md 5.4): an approximate fix if the user allowed it, else the
/// picked city, else manual coordinates, else a rough default from the time zone, shown with a banner.
/// The ladder itself is `LocationSettings.resolve` in SchedulerCore; this class gets fixes and words the banner.
@MainActor final class LocationProvider {
    /// A fix is refreshed at most weekly, plus on time zone change and when the user asks.
    static let refreshInterval: TimeInterval = 7 * 86_400

    let fixer: any LocationFixing

    init(fixer: any LocationFixing) { self.fixer = fixer }

    var permission: LocationPermission { fixer.permission }

    /// Asks for a fix when the user allowed system location, permission is granted and the last fix
    /// is a week old (or `force`). `completion` runs only when a fix arrives.
    func refresh(settings: LocationSettings, lastFix: Date?, now: Date, force: Bool,
                 completion: @escaping @MainActor (Coordinate) -> Void) {
        guard settings.useSystemLocation, fixer.permission == .allowed else { return }
        if !force, settings.lastFix != nil, let lastFix, now.timeIntervalSince(lastFix) < Self.refreshInterval,
           now >= lastFix {
            return
        }
        fixer.requestFix { fix in
            if let fix { completion(fix) }
        }
    }

    /// Text for the in-app banner, or nil when solar times are as accurate as Halflit can make them.
    static func banner(for resolved: ResolvedLocation?, hasSolarRules: Bool) -> String? {
        guard hasSolarRules else { return nil }
        guard let resolved else {
            return "Solar rules need a location. Pick your city in the Schedule window."
        }
        if resolved.isApproximate {
            return "Location is approximate, from your time zone. Set your city for accurate sunrise and sunset."
        }
        return nil
    }

    /// Where the location comes from, for the Schedule window.
    static func describe(_ resolved: ResolvedLocation?, settings: LocationSettings) -> String {
        guard let resolved else { return "No location set" }
        switch resolved.source {
        case .approximateFix: return "Approximate location from this Mac"
        case .city: return settings.city.map { "\($0.name), \($0.countryCode)" } ?? "City"
        case .manual: return String(format: "%.2f, %.2f", resolved.coordinate.latitude, resolved.coordinate.longitude)
        case .timeZoneDefault: return "Approximate, from your time zone"
        }
    }
}
