import CoreLocation
import Foundation
import Observation
import SwiftUI

/// What kind of legal gathering a spot is. A venue can be several (Sonoma
/// Raceway runs track days, drift and drags).
enum MeetKind: String, CaseIterable, Identifiable, Codable {
    case meet, coffee, drift, track, autocross, drags, show
    var id: Self { self }

    var title: String {
        switch self {
        case .meet: "Meet"
        case .coffee: "Cars & Coffee"
        case .drift: "Drift day"
        case .track: "Track day"
        case .autocross: "Autocross"
        case .drags: "Drag strip"
        case .show: "Car show"
        }
    }

    /// Tag on a venue: one short word.
    var short: String {
        switch self {
        case .meet: "Meet"
        case .coffee: "Coffee"
        case .drift: "Drift"
        case .track: "Track"
        case .autocross: "Autocross"
        case .drags: "Drags"
        case .show: "Show"
        }
    }

    var plural: String {
        switch self {
        case .meet: "Meets"
        case .coffee: "Cars & Coffee"
        case .drift: "Drifting"
        case .track: "Track days"
        case .autocross: "Autocross"
        case .drags: "Drag strip"
        case .show: "Shows"
        }
    }

    var icon: String {
        switch self {
        case .meet: "person.3.fill"
        case .coffee: "cup.and.saucer.fill"
        case .drift: "tirepressure"
        case .track: "flag.checkered"
        case .autocross: "point.topleft.down.to.point.bottomright.curvepath.fill"
        case .drags: "road.lanes"
        case .show: "trophy.fill"
        }
    }

    var color: Color {
        switch self {
        case .meet: Color(red: 0.62, green: 0.45, blue: 0.95)
        case .coffee: Color(red: 0.80, green: 0.56, blue: 0.33)
        case .drift: Color(red: 0.93, green: 0.30, blue: 0.36)
        case .track: Color(red: 0.25, green: 0.70, blue: 0.95)
        case .autocross: Color(red: 0.98, green: 0.78, blue: 0.20)
        case .drags: Color(red: 0.36, green: 0.80, blue: 0.45)
        case .show: Color(red: 0.95, green: 0.55, blue: 0.80)
        }
    }

    /// One line on what it is and how to take part legally.
    var blurb: String {
        switch self {
        case .meet: "Parking-lot meets. Roll in quiet, leave quiet."
        case .coffee: "Morning meets with coffee. Free, all cars welcome."
        case .drift: "Skidpad and track drifting with a helmet, tech check and run groups."
        case .track: "Open lapping days (HPDE) with instructors and run groups by experience."
        case .autocross: "Timed cone courses on airfields. Any safe street car, one at a time."
        case .drags: "Run your car down a real quarter mile with timing slips. Street cars welcome."
        case .show: "Car shows, concours and museums."
        }
    }

    /// Calendar entries mapped onto meet kinds.
    init(_ k: ShowKind) {
        switch k {
        case .show: self = .show
        case .coffee: self = .coffee
        case .track: self = .track
        case .cruise: self = .meet
        case .drift: self = .drift
        case .autocross: self = .autocross
        case .drags: self = .drags
        }
    }
}

/// A weekly or monthly time a spot is usually on. Weekdays: 1 Sunday ... 7 Saturday.
struct MeetTime: Codable, Hashable {
    var weekday: Int
    /// Nth weekday of the month (1-5), or nil for every week.
    var nth: Int?
    var start: String
    var end: String
    var months: [Int]?

    func matches(day: Date, calendar: Calendar = .current) -> Bool {
        let c = calendar.dateComponents([.weekday, .month, .day], from: day)
        guard c.weekday == weekday else { return false }
        if let months, let m = c.month, !months.contains(m) { return false }
        if let nth, let d = c.day, (d - 1) / 7 + 1 != nth { return false }
        return true
    }

    /// True while it's on (start to end, local time).
    func isOn(at date: Date, calendar: Calendar = .current) -> Bool {
        guard matches(day: date, calendar: calendar),
              let a = CarShow.minutes(start), let b = CarShow.minutes(end) else { return false }
        let c = calendar.dateComponents([.hour, .minute], from: date)
        let m = (c.hour ?? 0) * 60 + (c.minute ?? 0)
        return m >= a && m <= b
    }
}

/// A recurring meet spot or venue (Supabase table `meets`).
struct Meet: Decodable, Identifiable, Hashable {
    var id: String
    var name: String
    var place: String
    var schedule: String
    var note: String?
    var lat: Double
    var lng: Double
    var radius_m: Int
    var scenes: [String]
    var kinds: [String] = ["meet"]
    var address: String?
    var url: String?
    var when: [MeetTime] = []

    init(id: String, name: String, place: String, schedule: String, note: String?, lat: Double, lng: Double,
         radius_m: Int, scenes: [String], kinds: [String] = ["meet"], address: String? = nil, url: String? = nil,
         when: [MeetTime] = []) {
        self.id = id; self.name = name; self.place = place; self.schedule = schedule; self.note = note
        self.lat = lat; self.lng = lng; self.radius_m = radius_m; self.scenes = scenes
        self.kinds = kinds; self.address = address; self.url = url; self.when = when
    }

    /// `when` in the bundled file; `times` on the server (`when` is an SQL keyword).
    enum CodingKeys: String, CodingKey { case id, name, place, schedule, note, lat, lng, radius_m, scenes, kinds, address, url, when, times }

    /// Lenient: rows from before migration 0013 have no kinds, url or times.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        place = try c.decode(String.self, forKey: .place)
        schedule = try c.decode(String.self, forKey: .schedule)
        note = try c.decodeIfPresent(String.self, forKey: .note)
        lat = try c.decode(Double.self, forKey: .lat)
        lng = try c.decode(Double.self, forKey: .lng)
        radius_m = try c.decodeIfPresent(Int.self, forKey: .radius_m) ?? 500
        scenes = try c.decodeIfPresent([String].self, forKey: .scenes) ?? []
        kinds = (try? c.decodeIfPresent([String].self, forKey: .kinds)) ?? ["meet"]
        if kinds.isEmpty { kinds = ["meet"] }
        address = try? c.decodeIfPresent(String.self, forKey: .address)
        url = try? c.decodeIfPresent(String.self, forKey: .url)
        when = (try? c.decodeIfPresent([MeetTime].self, forKey: .when)) ?? (try? c.decodeIfPresent([MeetTime].self, forKey: .times)) ?? []
    }

    var coordinate: CLLocationCoordinate2D { .init(latitude: lat, longitude: lng) }
    var types: [MeetKind] {
        let t = kinds.compactMap(MeetKind.init(rawValue:))
        return t.isEmpty ? [.meet] : t
    }
    var primary: MeetKind { types[0] }
    func hosts(_ k: MeetKind?) -> Bool {
        guard let k else { return true }
        return types.contains(k)
    }

    /// Usually on right now, going by its regular schedule.
    func scheduledNow(_ now: Date = Date(), calendar: Calendar = .current) -> Bool {
        when.contains { $0.isOn(at: now, calendar: calendar) }
    }

    /// Bundled venue list, so the tab is never empty (offline, or before
    /// the backend has the rows). Santana Row stays first.
    static let bundled: [Meet] = {
        struct F: Decodable { var meets: [Meet] }
        if let url = Bundle.main.url(forResource: "meets.bayarea", withExtension: "json"),
           let d = try? Data(contentsOf: url), let f = try? JSONDecoder().decode(F.self, from: d), !f.meets.isEmpty {
            return f.meets
        }
        return [
            Meet(id: "santana-row", name: "Santana Row", place: "San José", schedule: "Sat mornings",
                 note: "The big urban meet. Gets moved and shut down, so status matters most here.",
                 lat: 37.3209, lng: -121.9478, radius_m: 500, scenes: ["exotics", "euro", "jdm"]),
            Meet(id: "alices", name: "Alice's Restaurant", place: "Skyline at 84", schedule: "Sun mornings",
                 note: "Historic bike and car meet. Private lot, buy something.",
                 lat: 37.3866, lng: -122.2637, radius_m: 300, scenes: ["bikes", "euro", "canyon"], kinds: ["coffee"]),
        ]
    }()

    /// Server rows win; bundled venues the server doesn't have yet are kept.
    static func merged(server: [Meet], bundled: [Meet] = Meet.bundled) -> [Meet] {
        guard !server.isEmpty else { return bundled }
        let ids = Set(server.map(\.id))
        let byID = Dictionary(bundled.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        // Fill in times/kinds for old server rows from the bundled copy.
        let filled = server.map { s -> Meet in
            guard let b = byID[s.id] else { return s }
            var m = s
            if m.when.isEmpty { m.when = b.when }
            if m.kinds == ["meet"] && b.kinds != ["meet"] { m.kinds = b.kinds }
            if m.url == nil { m.url = b.url }
            if m.address == nil { m.address = b.address }
            return m
        }
        return filled + bundled.filter { !ids.contains($0.id) }
    }
}

/// What's going on at a spot right now, strongest signal first.
enum MeetLive: Equatable {
    /// People there said it's on (count of reports in 2 h).
    case reportedOn(Int)
    /// Latest report says dead, moved, cancelled or police.
    case reported(MeetReport)
    /// A calendar event at this venue today ("Speed SF HPDE").
    case event(String)
    /// Its regular weekly or monthly time is now.
    case usual

    var label: String {
        switch self {
        case .reportedOn(let n): "ON · \(n) here"
        case .reported(let r): r.title.uppercased()
        case .event: "TODAY"
        case .usual: "USUALLY ON NOW"
        }
    }

    var isHappening: Bool {
        switch self {
        case .reportedOn, .event, .usual: true
        case .reported: false
        }
    }
}

/// What someone at the meet can report.
enum MeetReport: String, CaseIterable, Identifiable, Codable {
    case on, dead, moved, cancelled, cops
    var id: Self { self }

    var title: String {
        switch self {
        case .on: "On"
        case .dead: "Dead"
        case .moved: "Moved"
        case .cancelled: "Cancelled"
        case .cops: "Police"
        }
    }

    var button: String {
        switch self {
        case .on: "It's on"
        case .dead: "Dead"
        case .moved: "Moved"
        case .cancelled: "Cancelled"
        case .cops: "Police here"
        }
    }

    var icon: String {
        switch self {
        case .on: "checkmark.circle.fill"
        case .dead: "moon.zzz.fill"
        case .moved: "arrow.triangle.turn.up.right.circle.fill"
        case .cancelled: "xmark.circle.fill"
        case .cops: "light.beacon.max.fill"
        }
    }

    var color: Color {
        switch self {
        case .on: .green
        case .dead: .gray
        case .moved: .orange
        case .cancelled: .red
        case .cops: .blue
        }
    }
}

/// Live status for one meet (RPC `meet_status`): the newest report and how
/// many of each kind came in over the last 2 hours.
struct MeetStatus: Codable, Hashable {
    var meet_id: String
    var latest_status: String?
    var latest_at: Date?
    var on_count: Int
    var dead_count: Int
    var moved_count: Int
    var cancelled_count: Int
    var cops_count: Int

    var latest: MeetReport? { latest_status.flatMap(MeetReport.init(rawValue:)) }

    func count(_ r: MeetReport) -> Int {
        switch r {
        case .on: on_count
        case .dead: dead_count
        case .moved: moved_count
        case .cancelled: cancelled_count
        case .cops: cops_count
        }
    }

    var total: Int { MeetReport.allCases.reduce(0) { $0 + count($1) } }

    /// "On · 4 min ago · 3 reports". Nil when nobody reported in 2 hours.
    func summary(now: Date = Date()) -> String? {
        guard let latest, let at = latest_at else { return nil }
        let n = total
        return "\(latest.title) · \(MeetStatus.ago(at, now: now)) · \(n) report\(n == 1 ? "" : "s")"
    }

    static func ago(_ d: Date, now: Date = Date()) -> String {
        let m = max(0, Int(now.timeIntervalSince(d) / 60))
        if m < 1 { return "just now" }
        if m < 60 { return "\(m) min ago" }
        let h = m / 60
        return "\(h) hr ago"
    }
}

/// Meets list plus live status, with geofenced check-ins.
@MainActor
@Observable
final class MeetsModel {
    static let shared = MeetsModel()
    private(set) var meets: [Meet] = Meet.bundled
    private(set) var status: [String: MeetStatus] = [:]
    private(set) var loading = false
    /// Why live status isn't showing (offline, not set up yet), or nil.
    private(set) var liveProblem: String?
    private(set) var lastLoaded: Date?
    var events: [MeetEvent] = []
    var eventsProblem: String?

    let community: Community
    init(community: Community = .shared) { self.community = community }

    func load() async {
        loading = true
        defer { loading = false }
        do {
            try await community.ensureSignedIn()
            let api = community.api
            let m = try Community.decoder.decode([Meet].self, from: try await api.rest("meets?select=*&order=name"))
            meets = Meet.merged(server: m)
            let s = try Community.decoder.decode([MeetStatus].self, from: try await api.rest("rpc/meet_status", method: "POST", json: [String: Any]()))
            status = Dictionary(s.map { ($0.meet_id, $0) }, uniquingKeysWith: { a, _ in a })
            liveProblem = nil
            lastLoaded = Date()
        } catch {
            liveProblem = Self.friendly(error)
        }
    }

    /// Sends a report. The server checks you're inside the meet's radius and
    /// keeps only "someone said On at 9:41", never your position.
    func checkIn(_ meet: Meet, _ report: MeetReport, at loc: CLLocation) async throws {
        try await community.ensureSignedIn()
        _ = try await community.api.rest("rpc/check_in", method: "POST", json: [
            "p_meet": meet.id, "p_status": report.rawValue,
            "p_lat": loc.coordinate.latitude, "p_lng": loc.coordinate.longitude,
        ])
        await load()
    }

    /// Live state for a spot: reports first, then today's calendar, then its usual time.
    func live(_ meet: Meet, now: Date = Date(), events: [ShowOccurrence]? = nil) -> MeetLive? {
        Self.live(meet, status: status[meet.id], events: events ?? todaysEvents(now: now), now: now)
    }

    /// Calendar events (shows, track, drift, autocross days) on today or still running.
    func todaysEvents(now: Date = Date()) -> [ShowOccurrence] {
        ShowSchedule.occurrences(ShowStore.shared.all, from: now, days: 1)
    }

    nonisolated static func live(_ meet: Meet, status: MeetStatus?, events: [ShowOccurrence], now: Date = Date()) -> MeetLive? {
        if let s = status, let latest = s.latest {
            if latest == .on { return .reportedOn(max(1, s.on_count)) }
            return .reported(latest)
        }
        let here = CLLocation(latitude: meet.lat, longitude: meet.lng)
        if let e = events.first(where: { o in
            here.distance(from: CLLocation(latitude: o.show.lat, longitude: o.show.lng)) <= Double(meet.radius_m) + 500
        }) { return .event(e.show.name) }
        if meet.scheduledNow(now) { return .usual }
        return nil
    }

    /// Meets ordered for these scenes: most shared scenes first, then by name.
    nonisolated static func ordered(_ meets: [Meet], for mine: [CarScene]) -> [Meet] {
        meets.enumerated().sorted { a, b in
            let oa = MyScenes.overlap(a.element.scenes, mine), ob = MyScenes.overlap(b.element.scenes, mine)
            return oa != ob ? oa > ob : a.offset < b.offset
        }.map(\.element)
    }

    /// Check-in gate. Returns nil when you're close enough, else what to say.
    nonisolated static func gate(_ meet: Meet, from loc: CLLocation?) -> String? {
        guard let loc else { return "Turn on location to check in." }
        let d = loc.distance(from: CLLocation(latitude: meet.lat, longitude: meet.lng))
        if d <= Double(meet.radius_m) { return nil }
        return "You're \(Units.distance(d)) away. Check-in opens when you're at the meet."
    }

    nonisolated static func friendly(_ error: Error) -> String {
        if let e = error as? SupabaseError, case .http(let code, let msg) = e {
            if code == 404 || msg.contains("meet_status") || msg.contains("schema cache") {
                return "Live status isn't switched on yet."
            }
            if msg.contains("too far") { return "The server says you're too far from the meet." }
            if msg.contains("already checked in") { return "You already reported here in the last 10 minutes." }
            return msg
        }
        if (error as NSError).domain == NSURLErrorDomain { return "You're offline. Showing the usual meets." }
        return error.localizedDescription
    }
}

/// Feet under a tenth of a mile, otherwise miles (US units).
enum Units {
    static func distance(_ metres: Double) -> String {
        let mi = metres / 1609.344
        if mi < 0.1 { return "\(Int((metres * 3.28084 / 10).rounded()) * 10) ft" }
        return mi < 10 ? String(format: "%.1f mi", mi) : "\(Int(mi.rounded())) mi"
    }
}

/// One location fix on demand, for check-ins.
@MainActor
final class OneShotLocation: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var cont: CheckedContinuation<CLLocation?, Never>?

    func fix() async -> CLLocation? {
        if let l = manager.location, -l.timestamp.timeIntervalSinceNow < 60 { return l }
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        return await withCheckedContinuation { c in
            cont = c
            manager.requestLocation()
            Task { try? await Task.sleep(for: .seconds(15)); self.finish(nil) }
        }
    }

    private func finish(_ l: CLLocation?) {
        cont?.resume(returning: l); cont = nil
    }

    nonisolated func locationManager(_ m: CLLocationManager, didUpdateLocations locs: [CLLocation]) {
        let l = locs.last
        Task { @MainActor in self.finish(l) }
    }

    nonisolated func locationManager(_ m: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in self.finish(nil) }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        if m.authorizationStatus == .authorizedWhenInUse || m.authorizationStatus == .authorizedAlways { m.requestLocation() }
    }
}
