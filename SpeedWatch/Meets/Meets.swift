import CoreLocation
import Foundation
import Observation
import SwiftUI

/// A recurring meet spot (Supabase table `meets`).
struct Meet: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var place: String
    var schedule: String
    var note: String?
    var lat: Double
    var lng: Double
    var radius_m: Int
    var scenes: [String]

    var coordinate: CLLocationCoordinate2D { .init(latitude: lat, longitude: lng) }

    /// Shown when live status isn't reachable (offline, or the backend table
    /// isn't there yet), so the tab is never empty.
    static let bundled: [Meet] = [
        Meet(id: "santana-row", name: "Santana Row", place: "San José", schedule: "Sat mornings",
             note: "The big urban meet. Gets moved and shut down, so status matters most here.",
             lat: 37.3209, lng: -121.9478, radius_m: 500, scenes: ["exotics", "euro", "jdm"]),
        Meet(id: "eastridge", name: "Eastridge Lot", place: "San José", schedule: "Fri/Sat nights",
             note: "Backup when Santana is dead. Sideshow risk Saturday nights.",
             lat: 37.3268, lng: -121.8121, radius_m: 600, scenes: ["jdm", "muscle", "trucks"]),
        Meet(id: "alices", name: "Alice's Restaurant", place: "Skyline at 84", schedule: "Sun mornings",
             note: "Historic bike and car meet. Private lot, buy something.",
             lat: 37.3866, lng: -122.2637, radius_m: 300, scenes: ["bikes", "euro", "canyon"]),
    ]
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
            let m = try Community.decoder.decode([Meet].self, from: try await api.rest("meets?select=id,name,place,schedule,note,lat,lng,radius_m,scenes&order=name"))
            if !m.isEmpty { meets = m }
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
