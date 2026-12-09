import Foundation

/// One recorded drive. Stored on the phone only.
struct TripRecord: Codable, Identifiable, Equatable {
    var id = UUID()
    var start: Date
    var end: Date
    var miles: Double
    var startLat: Double, startLng: Double
    var endLat: Double, endLng: Double
    var startAddress: String?
    var endAddress: String?
    var isBusiness = false
    var purpose = ""
    var cameraPasses = 0
    var overLimitAlerts = 0
    var maxSpeedMph = 0.0
    /// Simplified path, [[lat, lng]], about one point every 30 m.
    var path: [[Double]] = []
    var vehicleID: UUID?

    var duration: TimeInterval { end.timeIntervalSince(start) }
    var startLabel: String { startAddress ?? String(format: "%.4f, %.4f", startLat, startLng) }
    var endLabel: String { endAddress ?? String(format: "%.4f, %.4f", endLat, endLng) }
}

/// A car in the garage.
struct Vehicle: Codable, Identifiable, Equatable, Hashable {
    var id = UUID()
    var name: String
    var make = ""
    var model = ""
    var year: Int?
    var colorName = "blue"
    var title: String { name.isEmpty ? [year.map(String.init), make, model].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ") : name }
    var subtitle: String { [year.map(String.init), make, model].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ") }
}

/// Odometer reading, for the start/end-of-year figures a mileage log needs.
struct OdometerReading: Codable, Identifiable, Equatable {
    var id = UUID()
    var date: Date
    var miles: Double
    var note = ""
}

/// IRS business standard mileage rate in dollars per mile, by tax year.
enum MileageRate {
    static let byYear: [Int: Double] = [2024: 0.67, 2025: 0.70, 2026: 0.725]
    static func rate(for year: Int) -> Double {
        if let r = byYear[year] { return r }
        let known = byYear.keys.sorted()
        return byYear[year < known.first! ? known.first! : known.last!]!
    }
}

/// Builds a TripRecord from a stream of fixes. Pure: no CoreLocation.
struct TripRecorder {
    struct Fix { var lat, lng: Double; var speed: Double; var time: Date }

    static let minMiles = 0.1          // shorter "trips" are discarded
    static let maxPlausibleMps = 70.0  // ~157 mph: anything faster is a GPS jump
    static let pathSpacingM = 30.0

    private(set) var startTime: Date?
    private(set) var first: Fix?
    private(set) var last: Fix?
    private(set) var metres = 0.0
    private(set) var maxMps = 0.0
    private(set) var path: [[Double]] = []
    var cameraPasses = 0
    var overLimitAlerts = 0

    var miles: Double { metres / 1609.344 }

    mutating func add(_ f: Fix) {
        if first == nil { first = f; startTime = f.time; path = [[f.lat, f.lng]] }
        if let p = last {
            let d = Self.metres(p.lat, p.lng, f.lat, f.lng)
            let dt = f.time.timeIntervalSince(p.time)
            if dt > 0, d / dt > Self.maxPlausibleMps { return }   // drop the jump, keep the last good fix
            metres += d
        }
        if f.speed >= 0, f.speed <= Self.maxPlausibleMps { maxMps = max(maxMps, f.speed) }
        if let tail = path.last, Self.metres(tail[0], tail[1], f.lat, f.lng) >= Self.pathSpacingM {
            path.append([f.lat, f.lng])
        }
        last = f
    }

    /// The finished trip, or nil if it was too short to count.
    func finish(at end: Date = .now) -> TripRecord? {
        guard let a = first, let b = last, let start = startTime, miles >= Self.minMiles else { return nil }
        var pts = path
        if let tail = pts.last, tail != [b.lat, b.lng] { pts.append([b.lat, b.lng]) }
        return TripRecord(start: start, end: max(b.time, start), miles: miles,
                          startLat: a.lat, startLng: a.lng, endLat: b.lat, endLng: b.lng,
                          cameraPasses: cameraPasses, overLimitAlerts: overLimitAlerts,
                          maxSpeedMph: maxMps * 2.236936, path: pts)
    }

    static func metres(_ lat1: Double, _ lng1: Double, _ lat2: Double, _ lng2: Double) -> Double {
        let r = 6_371_000.0, rad = Double.pi / 180
        let dLat = (lat2 - lat1) * rad, dLng = (lng2 - lng1) * rad
        let h = sin(dLat / 2) * sin(dLat / 2) + cos(lat1 * rad) * cos(lat2 * rad) * sin(dLng / 2) * sin(dLng / 2)
        return 2 * r * asin(min(1, sqrt(h)))
    }
}

/// Mileage-log export (CSV that opens in Excel, Numbers or Google Sheets).
enum MileageLog {
    static func csv(trips: [TripRecord], odometer: [OdometerReading], year: Int,
                    businessOnly: Bool, calendar: Calendar = .current) -> String {
        let df = DateFormatter()
        df.calendar = calendar; df.timeZone = calendar.timeZone
        df.locale = Locale(identifier: "en_US_POSIX"); df.dateFormat = "yyyy-MM-dd"
        let tf = DateFormatter()
        tf.calendar = calendar; tf.timeZone = calendar.timeZone
        tf.locale = Locale(identifier: "en_US_POSIX"); tf.dateFormat = "HH:mm"
        let rate = MileageRate.rate(for: year)
        let rows = trips
            .filter { calendar.component(.year, from: $0.start) == year && (!businessOnly || $0.isBusiness) }
            .sorted { $0.start < $1.start }
        var out = ["Date,Start time,End time,From,To,Miles,Business,Purpose,Deduction (USD)"]
        var businessMiles = 0.0
        for t in rows {
            if t.isBusiness { businessMiles += t.miles }
            out.append([
                df.string(from: t.start), tf.string(from: t.start), tf.string(from: t.end),
                field(t.startLabel), field(t.endLabel), String(format: "%.1f", t.miles),
                t.isBusiness ? "Yes" : "No", field(t.purpose),
                t.isBusiness ? String(format: "%.2f", t.miles * rate) : "",
            ].joined(separator: ","))
        }
        out.append("")
        out.append("Total business miles,\(String(format: "%.1f", businessMiles))")
        out.append("IRS rate \(year) (USD per mile),\(String(format: "%.3f", rate))")
        out.append("Estimated deduction (USD),\(String(format: "%.2f", businessMiles * rate))")
        let readings = odometer.filter { calendar.component(.year, from: $0.date) == year }
            .sorted { $0.date < $1.date }
        if !readings.isEmpty {
            out.append("")
            out.append("Odometer date,Odometer miles,Note")
            for r in readings {
                out.append("\(df.string(from: r.date)),\(String(format: "%.0f", r.miles)),\(field(r.note))")
            }
        }
        return out.joined(separator: "\n") + "\n"
    }

    /// Quote a CSV field when needed; neutralise spreadsheet formulas.
    static func field(_ s: String) -> String {
        var v = s
        if let f = v.first, "=+-@".contains(f) { v = "'" + v }
        if v.contains(where: { ",\"\n\r".contains($0) }) {
            return "\"" + v.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return v
    }
}
