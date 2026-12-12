import CoreLocation
import Foundation
import Observation

// MARK: - Rides (recorded or imported, kept on the phone)

/// One ride. Points are [lat, lng, unix time, altitude m]; altitude/time may be NaN when unknown (some GPX files).
struct BikeRide: Codable, Identifiable, Hashable {
    var id = UUID()
    var startedAt: Date
    var points: [[Double]]
    var source: String              // "recorded" or "imported"
    var trailIDs: [String] = []
    var uploadedID: UUID?

    var distanceM: Double { BikeRideMath.distance(points) }
    var durationS: Double {
        guard let a = points.first, let b = points.last, a.count > 2, b.count > 2, a[2].isFinite, b[2].isFinite else { return 0 }
        return max(0, b[2] - a[2])
    }
    var gainFt: Int { Int((BikeRideMath.gainM(points) * 3.28084).rounded()) }
}

enum BikeRideMath {
    /// Metres between [lat, lng] points (flat projection; fine at trail scale).
    static func dist(_ a: [Double], _ b: [Double]) -> Double {
        let k = cos(a[0] * .pi / 180) * 111_320
        return hypot((b[1] - a[1]) * k, (b[0] - a[0]) * 111_320)
    }

    static func distance(_ pts: [[Double]]) -> Double {
        guard pts.count > 1 else { return 0 }
        var d = 0.0
        for i in 1..<pts.count { d += dist(pts[i - 1], pts[i]) }
        return d
    }

    /// Climb in metres, ignoring GPS altitude jitter under 3 m.
    static func gainM(_ pts: [[Double]]) -> Double {
        let alts = pts.compactMap { $0.count > 3 && $0[3].isFinite ? $0[3] : nil }
        guard var ref = alts.first else { return 0 }
        var gain = 0.0
        for a in alts.dropFirst() {
            if a - ref >= 3 { gain += a - ref; ref = a } else if ref - a >= 3 { ref = a }
        }
        return gain
    }

    /// The trail area the server accepts (UCSC, Pogonip, Henry Cowell, Wilder Ranch).
    static func inArea(_ p: [Double]) -> Bool { (36.94...37.08).contains(p[0]) && (-122.14 ... -121.99).contains(p[1]) }

    /// What leaves the phone: only points inside the trail area, minus the first and last `trim` metres,
    /// so a shared ride never shows where someone started from (home, car, work).
    static func shareable(_ pts: [[Double]], trim: Double = 300) -> [[Double]] {
        let area = pts.filter(inArea)
        guard area.count > 2 else { return [] }
        var startIdx = 0, acc = 0.0
        while startIdx < area.count - 1, acc < trim { acc += dist(area[startIdx], area[startIdx + 1]); startIdx += 1 }
        var endIdx = area.count - 1; acc = 0
        while endIdx > startIdx, acc < trim { acc += dist(area[endIdx - 1], area[endIdx]); endIdx -= 1 }
        guard endIdx - startIdx >= 1 else { return [] }
        var out = Array(area[startIdx...endIdx]).map { p in [round5(p[0]), round5(p[1])] + (p.count > 2 && p[2].isFinite ? [p[2].rounded()] : []) }
        if out.count > 3000 {   // server cap: keep every nth point
            let step = Int((Double(out.count) / 3000).rounded(.up))
            out = stride(from: 0, to: out.count, by: step).map { out[$0] }
        }
        return out
    }

    static func round5(_ x: Double) -> Double { (x * 100_000).rounded() / 100_000 }

    /// Trails the ride covered: at least 60% of the trail's line (sampled every 20 m) within 25 m of the ride.
    static func matchTrails(_ pts: [[Double]], trails: [BikeTrail], tolerance: Double = 25, cover: Double = 0.6) -> [String] {
        guard pts.count > 1 else { return [] }
        // grid of ride points, ~0.0003° cells (~30 m)
        let cell = 0.0003
        var grid: [Int64: [[Double]]] = [:]
        func key(_ la: Double, _ lo: Double) -> Int64 { Int64((la / cell).rounded(.down)) &* 1_000_003 &+ Int64((lo / cell).rounded(.down)) }
        for p in pts { grid[key(p[0], p[1]), default: []].append(p) }
        func near(_ q: [Double]) -> Bool {
            for dy in -1...1 { for dx in -1...1 {
                if let ps = grid[key(q[0] + Double(dy) * cell, q[1] + Double(dx) * cell)], ps.contains(where: { dist($0, q) <= tolerance }) { return true }
            } }
            return false
        }
        var out: [String] = []
        for t in trails {
            let samples = t.lines.flatMap { densify($0, every: 20) }
            guard !samples.isEmpty else { continue }
            let hit = samples.filter(near).count
            if Double(hit) / Double(samples.count) >= cover { out.append(t.id) }
        }
        return out
    }

    static func densify(_ line: [[Double]], every step: Double) -> [[Double]] {
        guard var prev = line.first else { return [] }
        var out = [prev]
        for p in line.dropFirst() {
            let d = dist(prev, p)
            if d > step {
                let n = Int(d / step)
                for k in 1...n { let f = Double(k) * step / d; out.append([prev[0] + (p[0] - prev[0]) * f, prev[1] + (p[1] - prev[1]) * f]) }
            }
            out.append(p); prev = p
        }
        return out
    }
}

/// Reads track points from a GPX file (Strava, Garmin, Trailforks and most apps export these).
final class GPXReader: NSObject, XMLParserDelegate {
    private var points: [[Double]] = []
    private var cur: [Double]?
    private var text = ""
    private static let iso: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f }()
    private static let isoPlain = ISO8601DateFormatter()

    static func read(_ data: Data) -> [[Double]] {
        let r = GPXReader()
        let p = XMLParser(data: data)
        p.delegate = r
        p.parse()
        return r.points
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String] = [:]) {
        text = ""
        if name == "trkpt" || name == "rtept", let la = a["lat"].flatMap(Double.init), let lo = a["lon"].flatMap(Double.init) {
            cur = [la, lo, .nan, .nan]
        }
    }
    func parser(_ parser: XMLParser, foundCharacters s: String) { text += s }
    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch name {
        case "ele": if cur != nil, let e = Double(t) { cur![3] = e }
        case "time": if cur != nil, let d = Self.iso.date(from: t) ?? Self.isoPlain.date(from: t) { cur![2] = d.timeIntervalSince1970 }
        case "trkpt", "rtept": if let c = cur { points.append(c) }; cur = nil
        default: break
        }
    }
}

/// Rides saved on the phone (Documents/bike_rides.json).
@MainActor
@Observable
final class BikeRideLog {
    static let shared = BikeRideLog()
    private(set) var rides: [BikeRide] = []
    private let url: URL

    init(url: URL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("bike_rides.json")) {
        self.url = url
        if let d = try? Data(contentsOf: url), let r = try? JSONDecoder().decode([BikeRide].self, from: d) { rides = r }
    }

    func save(_ ride: BikeRide) {
        rides.removeAll { $0.id == ride.id }
        rides.insert(ride, at: 0)
        if let d = try? JSONEncoder().encode(rides) { try? d.write(to: url, options: .atomic) }
    }

    func delete(_ ride: BikeRide) {
        rides.removeAll { $0.id == ride.id }
        if let d = try? JSONEncoder().encode(rides) { try? d.write(to: url, options: .atomic) }
    }
}

/// GPS ride recorder (keeps going with the screen off; blue pill shows while it runs).
@MainActor
@Observable
final class BikeRecorder: NSObject, CLLocationManagerDelegate {
    static let shared = BikeRecorder()
    private(set) var isRecording = false
    private(set) var points: [[Double]] = []
    private(set) var startedAt: Date?
    /// Set when a ride finishes: the app shows the review popup for it.
    var finished: BikeRide?
    @ObservationIgnored private let manager = CLLocationManager()

    override init() {
        super.init()
        manager.delegate = self
        manager.activityType = .fitness
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = 5
        manager.pausesLocationUpdatesAutomatically = false
        manager.showsBackgroundLocationIndicator = true
    }

    var distanceM: Double { BikeRideMath.distance(points) }

    func start() {
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
        points = []
        startedAt = Date()
        manager.allowsBackgroundLocationUpdates = true
        manager.startUpdatingLocation()
        isRecording = true
        BikeCoach.shared.rideStarted()
    }

    func stop() {
        manager.stopUpdatingLocation()
        manager.allowsBackgroundLocationUpdates = false
        isRecording = false
        BikeCoach.shared.rideEnded()
        guard let s = startedAt, points.count > 1 else { points = []; return }
        var ride = BikeRide(startedAt: s, points: points, source: "recorded")
        ride.trailIDs = BikeRideMath.matchTrails(points, trails: BikeStore.shared.network.trails)
        BikeRideLog.shared.save(ride)
        finished = ride
        points = []
    }

    /// Debug/demo: finish a ride from given points.
    func finishDemo(_ pts: [[Double]]) {
        var ride = BikeRide(startedAt: Date(), points: pts, source: "recorded")
        ride.trailIDs = BikeRideMath.matchTrails(pts, trails: BikeStore.shared.network.trails)
        finished = ride
    }

    func importGPX(_ data: Data) -> Bool {
        let pts = GPXReader.read(data)
        guard pts.count > 1 else { return false }
        let start = pts.first.flatMap { $0[2].isFinite ? Date(timeIntervalSince1970: $0[2]) : nil } ?? Date()
        var ride = BikeRide(startedAt: start, points: pts, source: "imported")
        ride.trailIDs = BikeRideMath.matchTrails(pts, trails: BikeStore.shared.network.trails)
        BikeRideLog.shared.save(ride)
        finished = ride
        return true
    }

    nonisolated func locationManager(_ m: CLLocationManager, didUpdateLocations locs: [CLLocation]) {
        let good = locs.filter { $0.horizontalAccuracy >= 0 && $0.horizontalAccuracy <= 30 }
            .map { [$0.coordinate.latitude, $0.coordinate.longitude, $0.timestamp.timeIntervalSince1970, $0.verticalAccuracy >= 0 ? $0.altitude : .nan] }
        guard !good.isEmpty, let last = locs.last(where: { $0.horizontalAccuracy >= 0 && $0.horizontalAccuracy <= 30 }) else { return }
        let lat = last.coordinate.latitude, lng = last.coordinate.longitude, speed = last.speed
        Task { @MainActor in
            guard self.isRecording else { return }
            self.points += good
            BikeCoach.shared.update(lat: lat, lng: lng, speed: speed, trails: BikeStore.shared.network.trails)
        }
    }
}

// MARK: - Community (reviews, trail updates, shared rides)

struct TrailPost: Codable, Identifiable, Hashable {
    var id: UUID
    var author: UUID
    var trailID: String
    var kind: String
    var rating: Int?
    var condition: String?
    var body: String?
    var rideID: UUID?
    var createdAt: Date
    var profiles: Post.Author?
    enum CodingKeys: String, CodingKey {
        case id, author, kind, rating, condition, body, profiles
        case trailID = "trail_id", rideID = "ride_id", createdAt = "created_at"
    }
}

struct TrailSummary: Codable, Hashable {
    var trailID: String
    var avgRating: Double?
    var reviews: Int
    var lastCondition: String?
    var conditionAt: Date?
    var updates7d: Int
    enum CodingKeys: String, CodingKey {
        case reviews
        case trailID = "trail_id", avgRating = "avg_rating", lastCondition = "last_condition", conditionAt = "condition_at", updates7d = "updates_7d"
    }
}

enum TrailCondition: String, CaseIterable, Identifiable {
    case dry, tacky, dusty, muddy, wet, downed_tree, overgrown, closed, other
    var id: String { rawValue }
    var title: String {
        switch self {
        case .dry: "Dry"
        case .tacky: "Tacky (hero dirt)"
        case .dusty: "Dusty / loose"
        case .muddy: "Muddy"
        case .wet: "Wet"
        case .downed_tree: "Downed tree"
        case .overgrown: "Overgrown"
        case .closed: "Closed / blocked"
        case .other: "Other"
        }
    }
    var icon: String {
        switch self {
        case .dry: "sun.max.fill"
        case .tacky: "hand.thumbsup.fill"
        case .dusty: "aqi.medium"
        case .muddy: "drop.triangle.fill"
        case .wet: "cloud.rain.fill"
        case .downed_tree: "tree.fill"
        case .overgrown: "leaf.fill"
        case .closed: "xmark.octagon.fill"
        case .other: "info.circle.fill"
        }
    }
}

@MainActor
@Observable
final class BikeCommunity {
    static let shared = BikeCommunity()
    let community: Community
    private(set) var summaries: [String: TrailSummary] = [:]

    init(community: Community = .shared) { self.community = community }
    var api: Supabase { community.api }

    static let postSelect = "id,author,trail_id,kind,rating,condition,body,ride_id,created_at,profiles(handle,car)"

    func refreshSummaries() async {
        guard (try? await community.ensureSignedIn()) != nil,
              let data = try? await api.rest("rpc/trail_summary", method: "POST", json: [String: Any]()),
              let rows = try? Community.decoder.decode([TrailSummary].self, from: data) else { return }
        summaries = Dictionary(rows.map { ($0.trailID, $0) }, uniquingKeysWith: { a, _ in a })
    }

    func posts(trail: String) async throws -> [TrailPost] {
        try await community.ensureSignedIn()
        let data = try await api.rest("trail_posts?select=\(Self.postSelect)&trail_id=eq.\(Community.enc(trail))&order=created_at.desc&limit=50")
        return try Community.decoder.decode([TrailPost].self, from: data)
    }

    /// Uploads the shareable part of a ride; returns its id.
    func upload(_ ride: BikeRide) async throws -> UUID {
        try await community.ensureSignedIn()
        let track = BikeRideMath.shareable(ride.points)
        guard track.count >= 2 else { throw SupabaseError.http(400, "This ride has nothing inside the trail area to share.") }
        let row: [String: Any] = [
            "trail_ids": ride.trailIDs, "distance_m": Int(BikeRideMath.distance(track)), "duration_s": Int(ride.durationS),
            "gain_ft": ride.gainFt, "track": track, "started_at": ISO8601DateFormatter().string(from: ride.startedAt),
        ]
        let data = try await api.rest("bike_rides?select=id", method: "POST", json: row, prefer: "return=representation")
        guard let id = ((try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]])?.first?["id"] as? String,
              let uuid = UUID(uuidString: id) else { throw SupabaseError.badResponse }
        var r = ride; r.uploadedID = uuid
        BikeRideLog.shared.save(r)
        return uuid
    }

    func post(trail: String, kind: String, rating: Int?, condition: TrailCondition?, body: String, ride: UUID?) async throws {
        try await community.ensureSignedIn()
        var row: [String: Any] = ["trail_id": trail, "kind": kind]
        if let rating { row["rating"] = rating }
        if let condition { row["condition"] = condition.rawValue }
        let b = body.trimmingCharacters(in: .whitespacesAndNewlines)
        if !b.isEmpty { row["body"] = String(b.prefix(1000)) }
        if let ride { row["ride_id"] = ride.uuidString }
        _ = try await api.rest("trail_posts", method: "POST", json: row)
    }

    func delete(_ p: TrailPost) async throws { _ = try await api.rest("trail_posts?id=eq.\(p.id)", method: "DELETE") }

    func isMine(_ p: TrailPost) -> Bool { p.author.uuidString.lowercased() == api.session?.userID.lowercased() }
}
