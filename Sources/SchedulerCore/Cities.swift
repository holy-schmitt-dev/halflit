import Foundation

/// A small bundled offline city list for the manual city picker and the time-zone default.
/// Coordinates are city centers rounded to two decimals. Within a time zone, the first listed
/// city is the time-zone default, so the largest city for each zone comes first.
public enum Cities {
    public static let all: [City] = rows.compactMap { row in
        Coordinate(latitude: row.2, longitude: row.3).map {
            City(name: row.0, countryCode: row.1, coordinate: $0, timeZoneID: row.4)
        }
    }

    /// The first city whose time zone matches, used as the rough "approximate" default.
    public static func defaultCity(forTimeZoneID id: String) -> City? {
        all.first { $0.timeZoneID == id }
    }

    /// Case- and accent-insensitive prefix search on the city name ("tromso" finds Tromsø).
    public static func search(_ query: String, limit: Int = 10) -> [City] {
        let needle = fold(query.trimmingCharacters(in: .whitespaces))
        guard !needle.isEmpty else { return [] }
        return Array(all.filter { fold($0.name).hasPrefix(needle) }.prefix(limit))
    }

    /// Letters like ø and æ have no accent to strip, so transliterate to ASCII first.
    private static func fold(_ s: String) -> String {
        let ascii = s.applyingTransform(StringTransform("Latin-ASCII"), reverse: false) ?? s
        return ascii.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    // name, ISO country code, latitude, longitude, IANA time zone
    private static let rows: [(String, String, Double, Double, String)] = [
        ("Tokyo", "JP", 35.69, 139.69, "Asia/Tokyo"),
        ("Delhi", "IN", 28.61, 77.21, "Asia/Kolkata"),
        ("Shanghai", "CN", 31.23, 121.47, "Asia/Shanghai"),
        ("São Paulo", "BR", -23.55, -46.63, "America/Sao_Paulo"),
        ("Mexico City", "MX", 19.43, -99.13, "America/Mexico_City"),
        ("Cairo", "EG", 30.04, 31.24, "Africa/Cairo"),
        ("Mumbai", "IN", 19.08, 72.88, "Asia/Kolkata"),
        ("Beijing", "CN", 39.90, 116.41, "Asia/Shanghai"),
        ("Dhaka", "BD", 23.81, 90.41, "Asia/Dhaka"),
        ("Osaka", "JP", 34.69, 135.50, "Asia/Tokyo"),
        ("New York", "US", 40.71, -74.01, "America/New_York"),
        ("Karachi", "PK", 24.86, 67.01, "Asia/Karachi"),
        ("Buenos Aires", "AR", -34.60, -58.38, "America/Argentina/Buenos_Aires"),
        ("Istanbul", "TR", 41.01, 28.98, "Europe/Istanbul"),
        ("Kolkata", "IN", 22.57, 88.36, "Asia/Kolkata"),
        ("Manila", "PH", 14.60, 120.98, "Asia/Manila"),
        ("Lagos", "NG", 6.52, 3.38, "Africa/Lagos"),
        ("Rio de Janeiro", "BR", -22.91, -43.17, "America/Sao_Paulo"),
        ("Moscow", "RU", 55.76, 37.62, "Europe/Moscow"),
        ("Los Angeles", "US", 34.05, -118.24, "America/Los_Angeles"),
        ("Paris", "FR", 48.86, 2.35, "Europe/Paris"),
        ("London", "GB", 51.51, -0.13, "Europe/London"),
        ("Jakarta", "ID", -6.21, 106.85, "Asia/Jakarta"),
        ("Lima", "PE", -12.05, -77.04, "America/Lima"),
        ("Bangkok", "TH", 13.76, 100.50, "Asia/Bangkok"),
        ("Seoul", "KR", 37.57, 126.98, "Asia/Seoul"),
        ("Bogotá", "CO", 4.71, -74.07, "America/Bogota"),
        ("Chicago", "US", 41.88, -87.63, "America/Chicago"),
        ("Tehran", "IR", 35.69, 51.39, "Asia/Tehran"),
        ("Ho Chi Minh City", "VN", 10.82, 106.63, "Asia/Ho_Chi_Minh"),
        ("Hong Kong", "HK", 22.32, 114.17, "Asia/Hong_Kong"),
        ("Singapore", "SG", 1.35, 103.82, "Asia/Singapore"),
        ("Riyadh", "SA", 24.71, 46.68, "Asia/Riyadh"),
        ("Johannesburg", "ZA", -26.20, 28.05, "Africa/Johannesburg"),
        ("Nairobi", "KE", -1.29, 36.82, "Africa/Nairobi"),
        ("Sydney", "AU", -33.87, 151.21, "Australia/Sydney"),
        ("Melbourne", "AU", -37.81, 144.96, "Australia/Melbourne"),
        ("Brisbane", "AU", -27.47, 153.03, "Australia/Brisbane"),
        ("Perth", "AU", -31.95, 115.86, "Australia/Perth"),
        ("Adelaide", "AU", -34.93, 138.60, "Australia/Adelaide"),
        ("Toronto", "CA", 43.65, -79.38, "America/Toronto"),
        ("Montreal", "CA", 45.50, -73.57, "America/Toronto"),
        ("Vancouver", "CA", 49.28, -123.12, "America/Vancouver"),
        ("Madrid", "ES", 40.42, -3.70, "Europe/Madrid"),
        ("Berlin", "DE", 52.52, 13.40, "Europe/Berlin"),
        ("Rome", "IT", 41.90, 12.50, "Europe/Rome"),
        ("Dubai", "AE", 25.20, 55.27, "Asia/Dubai"),
        ("Houston", "US", 29.76, -95.37, "America/Chicago"),
        ("Denver", "US", 39.74, -104.99, "America/Denver"),
        ("Phoenix", "US", 33.45, -112.07, "America/Phoenix"),
        ("Anchorage", "US", 61.22, -149.90, "America/Anchorage"),
        ("Honolulu", "US", 21.31, -157.86, "Pacific/Honolulu"),
        ("San Francisco", "US", 37.77, -122.42, "America/Los_Angeles"),
        ("Seattle", "US", 47.61, -122.33, "America/Los_Angeles"),
        ("Boston", "US", 42.36, -71.06, "America/New_York"),
        ("Atlanta", "US", 33.75, -84.39, "America/New_York"),
        ("Miami", "US", 25.76, -80.19, "America/New_York"),
        ("Auckland", "NZ", -36.85, 174.76, "Pacific/Auckland"),
        ("Reykjavik", "IS", 64.15, -21.94, "Atlantic/Reykjavik"),
        ("Oslo", "NO", 59.91, 10.75, "Europe/Oslo"),
        ("Tromsø", "NO", 69.65, 18.96, "Europe/Oslo"),
        ("Longyearbyen", "SJ", 78.22, 15.63, "Arctic/Longyearbyen"),
        ("Stockholm", "SE", 59.33, 18.07, "Europe/Stockholm"),
        ("Helsinki", "FI", 60.17, 24.94, "Europe/Helsinki"),
        ("Amsterdam", "NL", 52.37, 4.90, "Europe/Amsterdam"),
        ("Dublin", "IE", 53.35, -6.26, "Europe/Dublin"),
        ("Lisbon", "PT", 38.72, -9.14, "Europe/Lisbon"),
        ("Athens", "GR", 37.98, 23.73, "Europe/Athens"),
        ("Zurich", "CH", 47.38, 8.54, "Europe/Zurich"),
        ("Warsaw", "PL", 52.23, 21.01, "Europe/Warsaw"),
        ("Kathmandu", "NP", 27.72, 85.32, "Asia/Kathmandu"),
        ("Quito", "EC", -0.18, -78.47, "America/Guayaquil"),
        ("Santiago", "CL", -33.45, -70.67, "America/Santiago"),
        ("Cape Town", "ZA", -33.92, 18.42, "Africa/Johannesburg"),
        ("Taipei", "TW", 25.03, 121.57, "Asia/Taipei"),
        ("Kuala Lumpur", "MY", 3.14, 101.69, "Asia/Kuala_Lumpur"),
    ]
}
