import Foundation

/// One recorded drive. Stored on the phone only.
struct TripRecord: SyncedRecord {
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
    /// Simplified path, [[lat, lng, seconds since start]], about one point every
    /// 30 m. Trips recorded before the ghost feature have [lat, lng] only.
    var path: [[Double]] = []
    var vehicleID: UUID?
    /// Vehicle type at the time of the trip (nil: car).
    var kindRaw: VehicleKind?
    /// Time spent moving and stopped (nil for drives saved before these existed).
    var movingSeconds: Double?
    var stoppedSeconds: Double?
    /// How many GPS gaps were filled with the road route after the drive.
    var repairedGaps: Int?
    /// How gently it was driven, 0 to 100 (see DriveSmoothness), from how many
    /// brakes, launches and turns, and how many real turns. nil on older drives.
    var smooth: Double?
    var smoothInputs: Int?
    var turns: Int?
    /// Hard moments and possible missed stops. Private: never sent. nil on older drives.
    var detail: DriveDetail?
    /// Measured during the drive by the nearest weather station. nil until looked up.
    var weather: DriveWeather?
    // Sync seam (older files decode with defaults).
    @Defaulted<DefaultNow> var createdAt: Date = Date()
    @Defaulted<DefaultNow> var updatedAt: Date = Date()
    @Defaulted<DefaultLocalOnly> var syncState: SyncState = .localOnly
    var kind: VehicleKind { kindRaw ?? .car }
    var isDeductible: Bool { isBusiness && kind.standardMileageRate }

    var duration: TimeInterval { end.timeIntervalSince(start) }
    var startLabel: String { startAddress ?? String(format: "%.4f, %.4f", startLat, startLng) }
    var endLabel: String { endAddress ?? String(format: "%.4f, %.4f", endLat, endLng) }
}

/// What kind of vehicle a trip was in. Changes alerts, GPS filtering and tax handling.
enum VehicleKind: String, Codable, CaseIterable, Identifiable {
    case car, motorcycle, bicycle, aircraft
    var id: Self { self }
    var title: String {
        switch self { case .car: "Car"; case .motorcycle: "Motorcycle"; case .bicycle: "Bicycle"; case .aircraft: "Aircraft" }
    }
    var icon: String {
        switch self { case .car: "car.side.fill"; case .motorcycle: "motorcycle"; case .bicycle: "bicycle"; case .aircraft: "airplane" }
    }
    /// "drive", "ride" or "flight".
    var tripNoun: String {
        switch self { case .car: "drive"; case .motorcycle, .bicycle: "ride"; case .aircraft: "flight" }
    }
    /// Road speed-camera, red-light and school-zone alerts apply.
    var roadAlerts: Bool { self == .car || self == .motorcycle }
    /// Faster than this between fixes is treated as a GPS jump.
    var maxPlausibleMps: Double {
        switch self { case .car, .motorcycle: 85; case .bicycle: 30; case .aircraft: 340 }
    }
    /// The IRS standard mileage rate covers four-wheeled vehicles only (Rev. Proc. 2019-46).
    var standardMileageRate: Bool { self == .car }
}

/// A vehicle in the garage.
struct Vehicle: SyncedRecord, Hashable {
    var id = UUID()
    var name: String
    /// nil in data saved before vehicle types existed: a car.
    var kindRaw: VehicleKind?
    var kind: VehicleKind {
        get { kindRaw ?? .car }
        set { kindRaw = newValue }
    }
    var make = ""
    var model = ""
    var year: Int?
    var colorName = "blue"
    /// Tires, wheels, suspension and power, for "best roads for this car". nil until filled in.
    var specs: CarSpecs?
    // Sync seam (older files decode with defaults).
    @Defaulted<DefaultNow> var createdAt: Date = Date()
    @Defaulted<DefaultNow> var updatedAt: Date = Date()
    @Defaulted<DefaultLocalOnly> var syncState: SyncState = .localOnly
    var title: String { name.isEmpty ? [year.map(String.init), make, model].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ") : name }
    var subtitle: String { [year.map(String.init), make, model].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ") }
}

/// Odometer reading, for the start/end-of-year figures a mileage log needs.
struct OdometerReading: SyncedRecord {
    var id = UUID()
    var date: Date
    var miles: Double
    var note = ""
    // Sync seam (older files decode with defaults).
    @Defaulted<DefaultNow> var createdAt: Date = Date()
    @Defaulted<DefaultNow> var updatedAt: Date = Date()
    @Defaulted<DefaultLocalOnly> var syncState: SyncState = .localOnly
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
    struct Fix {
        var lat, lng: Double
        var speed: Double
        var time: Date
        /// GPS speed accuracy in m/s (negative: unknown).
        var speedAccuracy: Double = -1
        /// Metres above sea level (nil: unknown).
        var altitude: Double? = nil
        /// Degrees clockwise from north (negative: unknown).
        var course: Double = -1
        /// Position accuracy in metres (negative: unknown).
        var accuracy: Double = -1
    }

    static let minMiles = 0.1          // shorter "trips" are discarded
    /// Faster than this between fixes is a GPS jump (85 m/s ≈ 190 mph for road vehicles, so the
    /// speed scale reaches Y-rated 186 mph; spikes below that are caught by the speed checks).
    var maxPlausibleMps = 85.0
    static let pathSpacingM = 30.0
    /// GPS speeds less certain than this (m/s, about 7 mph) never count toward top speed.
    static let maxSpeedAccuracy = 3.0
    /// Under this (about 3 mph) the vehicle counts as stopped.
    static let movingMps = 1.3

    private(set) var startTime: Date?
    private(set) var first: Fix?
    private(set) var last: Fix?
    private(set) var metres = 0.0
    private(set) var maxMps = 0.0
    private(set) var movingSeconds = 0.0
    private(set) var stoppedSeconds = 0.0
    private(set) var altitude: Double?
    private(set) var path: [[Double]] = []
    /// Previous trusted speed: top speed needs two readings in a row, so a
    /// single GPS spike (the "140 mph on a side street" bug) never counts.
    private var lastTrustedSpeed: Double?
    private var smoothness = DriveSmoothness()
    private var stops: StopWatcher?
    private var lightWatcher: LightWatcher?
    private var lights: [DriveDetail.Light] = []
    private var stopSigns = 0
    private var missedStops: [DriveDetail.Event] = []
    var cameraPasses = 0
    var overLimitAlerts = 0
    var kind: VehicleKind = .car
    var vehicleID: UUID?

    init(kind: VehicleKind = .car, vehicleID: UUID? = nil, stopMap: StopSignMap? = nil, signals: SignalMap? = nil) {
        self.kind = kind
        self.vehicleID = vehicleID
        self.maxPlausibleMps = kind.maxPlausibleMps
        if kind.roadAlerts, let stopMap { stops = StopWatcher(map: stopMap, lights: signals) }
        if kind.roadAlerts, let signals { lightWatcher = LightWatcher(map: signals) }
    }

    var miles: Double { metres / 1609.344 }

    mutating func add(_ f: Fix) {
        if first == nil { first = f; startTime = f.time; path = [[f.lat, f.lng, 0]] }
        var derived: Double?
        var dt = 0.0
        if let p = last {
            let d = Self.metres(p.lat, p.lng, f.lat, f.lng)
            dt = f.time.timeIntervalSince(p.time)
            if dt > 0, d / dt > maxPlausibleMps { return }   // drop the jump, keep the last good fix
            metres += d
            if dt > 0 { derived = d / dt }
        }
        smoothness.add(mps: f.speed, course: f.course, at: f.time, speedAccuracy: f.speedAccuracy, lat: f.lat, lng: f.lng)
        let passed = stops?.add(lat: f.lat, lng: f.lng, mps: f.speed, course: f.course, at: f.time,
                                accuracy: f.accuracy, speedAccuracy: f.speedAccuracy) ?? []
        if let l = lightWatcher?.add(lat: f.lat, lng: f.lng, mps: f.speed, at: f.time, accuracy: f.accuracy) {
            lights.append(.init(t: l.time.timeIntervalSince(startTime ?? f.time), lat: l.lat, lng: l.lng, wait: l.wait))
        }
        for p in passed {
            stopSigns += 1
            if p.missed {
                missedStops.append(.init(kind: .stopSign, t: p.time.timeIntervalSince(startTime ?? f.time),
                                         lat: p.sign.lat, lng: p.sign.lng, value: p.slowestMph, heading: p.sign.heading))
            }
        }
        let checked = dt > 10 ? nil : derived     // too far apart to cross-check a speed reading
        let speedOK = trusted(f, derived: checked)
        if dt > 0 {
            // A GPS speed only counts as moving when it's believable; otherwise go by distance covered.
            let movingNow = (speedOK && f.speed >= Self.movingMps) || (derived ?? 0) >= Self.movingMps
            if movingNow { movingSeconds += dt } else { stoppedSeconds += dt }
        }
        if speedOK {
            if let prev = lastTrustedSpeed { maxMps = max(maxMps, min(prev, f.speed)) }
            lastTrustedSpeed = f.speed
        } else {
            lastTrustedSpeed = nil
        }
        if let a = f.altitude { altitude = a }
        if let tail = path.last, Self.metres(tail[0], tail[1], f.lat, f.lng) >= Self.pathSpacingM {
            path.append([f.lat, f.lng, f.time.timeIntervalSince(startTime ?? f.time)])
        }
        last = f
    }

    /// A speed reading counts toward top speed only when the GPS says it's
    /// accurate and the distance actually covered roughly agrees with it.
    private func trusted(_ f: Fix, derived: Double?) -> Bool {
        guard f.speed >= 0, f.speed <= maxPlausibleMps else { return false }
        if f.speedAccuracy >= 0, f.speedAccuracy > Self.maxSpeedAccuracy { return false }
        if let derived, f.speed > derived * 1.6 + 4 { return false }
        return true
    }

    /// The finished trip, or nil if it was too short to count.
    func finish(at end: Date = .now) -> TripRecord? {
        guard let a = first, let b = last, let start = startTime, miles >= Self.minMiles else { return nil }
        var pts = path
        if let tail = pts.last, Array(tail.prefix(2)) != [b.lat, b.lng] {
            pts.append([b.lat, b.lng, b.time.timeIntervalSince(start)])
        }
        let s = smoothness.result()
        var detail = smoothness.finishedDetail()
        for i in detail.events.indices { detail.events[i].t -= start.timeIntervalSince1970 }
        detail.events = (detail.events + missedStops).sorted { $0.t < $1.t }
        detail.stopSigns = stopSigns
        detail.lights = lights
        return TripRecord(start: start, end: max(b.time, start), miles: miles,
                          startLat: a.lat, startLng: a.lng, endLat: b.lat, endLng: b.lng,
                          cameraPasses: cameraPasses, overLimitAlerts: overLimitAlerts,
                          maxSpeedMph: maxMps * 2.236936, path: pts,
                          vehicleID: vehicleID, kindRaw: kind,
                          movingSeconds: movingSeconds, stoppedSeconds: stoppedSeconds,
                          smooth: s?.score, smoothInputs: s?.inputs, turns: s?.turns,
                          detail: kind.roadAlerts ? detail : nil)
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
        var out = ["Date,Start time,End time,From,To,Vehicle,Miles,Business,Purpose,Deduction (USD)"]
        var businessMiles = 0.0
        for t in rows {
            if t.isDeductible { businessMiles += t.miles }
            out.append([
                df.string(from: t.start), tf.string(from: t.start), tf.string(from: t.end),
                field(t.startLabel), field(t.endLabel), t.kind.title, String(format: "%.1f", t.miles),
                t.isBusiness ? "Yes" : "No", field(t.purpose),
                t.isDeductible ? String(format: "%.2f", t.miles * rate) : "",
            ].joined(separator: ","))
        }
        out.append("")
        out.append("Total business miles (car),\(String(format: "%.1f", businessMiles))")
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
