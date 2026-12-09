import CoreLocation
import Foundation

/// Reads coordinates typed into "Where to?": "37.1956, -121.876285",
/// "37.1956 -121.8763", "37.1956N 121.8763W", or degrees-minutes-seconds
/// like 37°11'44"N 121°52'34"W. Pure.
enum CoordinateParser {
    static func parse(_ raw: String) -> CLLocationCoordinate2D? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "″", with: "\"").replacingOccurrences(of: "′", with: "'")
            .replacingOccurrences(of: "’", with: "'").replacingOccurrences(of: "”", with: "\"")
        guard !s.isEmpty, s.rangeOfCharacter(from: .decimalDigits) != nil else { return nil }
        if let c = decimalPair(s) ?? dmsPair(s), CLLocationCoordinate2DIsValid(c),
           !(c.latitude == 0 && c.longitude == 0) {
            return c
        }
        return nil
    }

    /// "lat, lng" or "lat lng", optional N/S/E/W suffixes.
    private static func decimalPair(_ s: String) -> CLLocationCoordinate2D? {
        let pattern = #"^\s*([+-]?\d{1,2}(?:\.\d+)?)\s*°?\s*([NSns])?\s*[,;\s]\s*([+-]?\d{1,3}(?:\.\d+)?)\s*°?\s*([EWew])?\s*$"#
        guard let m = match(pattern, s), let lat = Double(m[1]), let lng = Double(m[3]) else { return nil }
        let la = m[2].uppercased() == "S" ? -abs(lat) : lat
        let lo = m[4].uppercased() == "W" ? -abs(lng) : lng
        guard abs(la) <= 90, abs(lo) <= 180 else { return nil }
        return .init(latitude: la, longitude: lo)
    }

    /// 37°11'44"N 121°52'34"W (seconds optional).
    private static func dmsPair(_ s: String) -> CLLocationCoordinate2D? {
        let part = #"(\d{1,3})\s*°\s*(\d{1,2}(?:\.\d+)?)\s*'?\s*(?:(\d{1,2}(?:\.\d+)?)\s*"?)?\s*([NSEWnsew])"#
        guard let m = match("^\\s*" + part + "[,;\\s]*" + part + "\\s*$", s) else { return nil }
        func value(_ d: String, _ mi: String, _ se: String, _ h: String) -> Double? {
            guard let dd = Double(d), let mm = Double(mi) else { return nil }
            let v = dd + mm / 60 + (Double(se) ?? 0) / 3600
            return "SWsw".contains(h) ? -v : v
        }
        guard let a = value(m[1], m[2], m[3], m[4]), let b = value(m[5], m[6], m[7], m[8]) else { return nil }
        let aIsLat = "NSns".contains(m[4])
        let lat = aIsLat ? a : b, lng = aIsLat ? b : a
        guard abs(lat) <= 90, abs(lng) <= 180 else { return nil }
        return .init(latitude: lat, longitude: lng)
    }

    private static func match(_ pattern: String, _ s: String) -> [String]? {
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        return (0..<m.numberOfRanges).map { i in
            Range(m.range(at: i), in: s).map { String(s[$0]) } ?? ""
        }
    }

    static func format(_ c: CLLocationCoordinate2D) -> String {
        String(format: "%.6f, %.6f", c.latitude, c.longitude)
    }
}
