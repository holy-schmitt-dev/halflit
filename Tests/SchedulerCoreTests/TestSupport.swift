import Foundation
@testable import SchedulerCore

func tzNamed(_ id: String) -> TimeZone {
    guard let tz = TimeZone(identifier: id) else { fatalError("Unknown time zone \(id)") }
    return tz
}

func coord(_ lat: Double, _ lon: Double) -> Coordinate {
    guard let c = Coordinate(latitude: lat, longitude: lon) else { fatalError("Bad coordinate") }
    return c
}

func date(_ y: Int, _ m: Int, _ d: Int) -> LocalDate { LocalDate(year: y, month: m, day: d) }

func time(_ h: Int, _ m: Int) -> LocalTime { LocalTime(hour: h, minute: m) }

/// The instant of a local wall-clock time.
func local(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ mi: Int, _ tz: TimeZone) -> Date {
    ZoneMath.instant(date(y, m, d), time(h, mi), in: tz)
}

func utc(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ mi: Int) -> Date {
    Date(timeIntervalSince1970: Double(date(y, m, d).dayNumber * 86_400 + h * 3_600 + mi * 60))
}

/// Deterministic rule IDs so failures are readable.
func ruleID(_ n: Int) -> UUID {
    UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))!
}

let chicago = tzNamed("America/Chicago")
let chicagoCoord = coord(41.88, -87.63)
