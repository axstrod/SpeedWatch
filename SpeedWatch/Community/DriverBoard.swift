import Foundation
import Observation

/// The free Leaderboard: smoothest drivers of the week and most miles, across
/// everyone who joined. Off until you join. The phone sends only weekly
/// totals (miles, driving time, number of drives, average smoothness), never
/// speeds, routes, places or times of day. There is no speed ranking.
@MainActor
@Observable
final class DriverBoard {
    static let shared = DriverBoard()

    enum Board: String { case smooth, miles }
    enum Period: String, CaseIterable, Identifiable {
        case thisWeek, lastWeek, allTime
        var id: Self { self }
        var title: String {
            switch self { case .thisWeek: "This week"; case .lastWeek: "Last week"; case .allTime: "All time" }
        }
        /// Smoothness starts over every week; miles also add up for good.
        static func choices(_ b: Board) -> [Period] { b == .smooth ? [.thisWeek, .lastWeek] : [.thisWeek, .allTime] }
    }

    struct Row: Codable, Hashable, Identifiable {
        var place: Int
        var people: Int
        var handle: String
        var car: String?
        var score: Double
        var miles: Double
        var drives: Int
        var isMe: Bool
        var id: String { handle }
        enum CodingKeys: String, CodingKey { case place, people, handle, car, score, miles, drives, isMe = "is_me" }
    }

    /// What the phone sends for one week.
    struct Week: Codable, Equatable {
        var miles = 0.0
        var seconds = 0
        var drives = 0
        var smooth: Double?
        var smoothDrives = 0
        var smoothMiles = 0.0

        /// The same bar the server sets before a week shows on the smoothness board.
        static let needDrives = 3, needMiles = 20.0
        var qualifies: Bool { smooth != nil && smoothDrives >= Self.needDrives && smoothMiles >= Self.needMiles }
    }

    /// Why a drive does or doesn't count toward weekly smoothness.
    enum Counts: Equatable {
        case yes, wrongVehicle, noScore, tooShort, tooSimple, speeding
        var reason: String {
            switch self {
            case .yes: "Counts toward your week."
            case .wrongVehicle: "Only cars and motorcycles count."
            case .noScore: "No smoothness score for this drive."
            case .tooShort: "Under 2 miles, so it doesn't count."
            case .tooSimple: "Too few turns to count."
            case .speeding: "Speeding on this drive, so it doesn't count."
            }
        }
    }

    private(set) var rows: [String: [Row]] = [:]
    private(set) var unavailable = false      // server not set up yet (migration 0019 not run)
    private(set) var failed = false
    /// Account that joined. Another account on this phone starts off the board.
    private(set) var joinedAs: String?
    @ObservationIgnored private var sent: [String: Week]
    private let api: Supabase
    private let defaults: UserDefaults
    private static let joinedKey = "driverBoardJoinedAs", sentKey = "driverBoardSent"

    init(api: Supabase = .shared, defaults: UserDefaults = .standard) {
        self.api = api
        self.defaults = defaults
        joinedAs = defaults.string(forKey: Self.joinedKey)
        sent = defaults.data(forKey: Self.sentKey).flatMap { try? JSONDecoder().decode([String: Week].self, from: $0) } ?? [:]
    }

    var joined: Bool { joinedAs != nil && joinedAs == api.session?.userID }

    // MARK: Totals (pure)

    nonisolated static let minDriveMiles = 2.0, minTurns = 4, maxMph = 90.0

    nonisolated static func counts(_ t: TripRecord) -> Counts {
        guard t.kind == .car || t.kind == .motorcycle else { return .wrongVehicle }
        guard t.smooth != nil else { return .noScore }
        guard t.overLimitAlerts == 0, t.maxSpeedMph <= maxMph else { return .speeding }
        guard t.miles >= minDriveMiles else { return .tooShort }
        guard (t.turns ?? 0) >= minTurns else { return .tooSimple }      // also keeps trains out
        return .yes
    }

    nonisolated static func week(_ trips: [TripRecord], _ week: String, calendar: Calendar = .current) -> Week {
        let mine = trips.filter { ($0.kind == .car || $0.kind == .motorcycle) && CrewDrives.weekStart($0.start, calendar: calendar) == week }
        let scored = mine.filter { counts($0) == .yes }
        let inputs = scored.reduce(0.0) { $0 + Double($1.smoothInputs ?? 0) }
        var w = Week()
        w.miles = tenth(mine.reduce(0) { $0 + $1.miles })
        w.seconds = Int(mine.reduce(0) { $0 + ($1.movingSeconds ?? $1.duration) })
        w.drives = mine.count
        w.smoothDrives = scored.count
        w.smoothMiles = min(w.miles, tenth(scored.reduce(0) { $0 + $1.miles }))
        if inputs > 0 { w.smooth = tenth(scored.reduce(0) { $0 + ($1.smooth ?? 0) * Double($1.smoothInputs ?? 0) } / inputs) }
        return w
    }

    nonisolated private static func tenth(_ x: Double) -> Double { (x * 10).rounded() / 10 }

    /// This week and last week, as the server's week keys.
    nonisolated static func recentWeeks(now: Date = .now, calendar: Calendar = .current) -> [String] {
        let last = calendar.date(byAdding: .day, value: -7, to: now) ?? now
        return [CrewDrives.weekStart(now, calendar: calendar), CrewDrives.weekStart(last, calendar: calendar)]
    }

    nonisolated static func key(_ b: Board, _ p: Period) -> String { "\(b.rawValue)|\(p.rawValue)" }

    // MARK: Joining

    /// Call once there's a handle. False when the server couldn't be reached.
    func join() async -> Bool {
        do {
            try await Community.shared.ensureSignedIn()
            guard Community.shared.profile != nil, let id = api.session?.userID else { return false }
            remember(joined: id)
            await upload()
            return true
        } catch { return false }
    }

    /// Deletes your totals from the server. You stay joined if that fails.
    func leave() async -> Bool {
        do {
            _ = try await api.rest("rpc/leave_driver_board", method: "POST", json: [String: Any]())
            remember(joined: nil)
            rows = [:]
            return true
        } catch { return false }
    }

    private func remember(joined id: String?) {
        joinedAs = id
        defaults.set(id, forKey: Self.joinedKey)
        sent = [:]
        defaults.removeObject(forKey: Self.sentKey)
    }

    // MARK: Server

    /// Sends the weeks that changed. Anything refused or offline goes next time.
    func upload(trips: [TripRecord]? = nil) async {
        guard joined else { return }
        let trips = trips ?? HistoryStore.shared.trips
        do {
            try await Community.shared.ensureSignedIn()
            guard Community.shared.profile != nil else { return }
            for key in Self.recentWeeks() {
                let w = Self.week(trips, key)
                guard w != sent[key], w.drives > 0 || sent[key] != nil else { continue }
                do {
                    _ = try await api.rest("rpc/submit_driver_week", method: "POST", json: Self.body(w, week: key))
                } catch SupabaseError.http(let code, let msg) where code == 400 {
                    print("SpeedWatch BOARD refused \(key): \(msg)"); fflush(stdout)
                    continue
                }
                guard joined else { return }          // left while this was on its way
                sent[key] = w
                if let d = try? JSONEncoder().encode(sent) { defaults.set(d, forKey: Self.sentKey) }
            }
            unavailable = false
        } catch SupabaseError.http(let code, _) where code == 404 {
            unavailable = true
        } catch {}
    }

    nonisolated static func body(_ w: Week, week: String) -> [String: Any] {
        ["p_week": week, "p_miles": w.miles, "p_seconds": w.seconds, "p_drives": w.drives,
         "p_smooth": w.smooth.map { $0 as Any } ?? NSNull(), "p_smooth_drives": w.smoothDrives, "p_smooth_miles": w.smoothMiles]
    }

    func load(_ b: Board, _ p: Period) async {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "SWBoardDemo") { rows[Self.key(b, p)] = Self.demoRows(b); return }
        #endif
        do {
            try await Community.shared.ensureSignedIn()
            var body: [String: Any] = ["p_board": b.rawValue]
            let weeks = Self.recentWeeks()
            switch p { case .thisWeek: body["p_week"] = weeks[0]; case .lastWeek: body["p_week"] = weeks[1]; case .allTime: break }
            let data = try await api.rest("rpc/driver_board", method: "POST", json: body)
            rows[Self.key(b, p)] = try Community.decoder.decode([Row].self, from: data)
            unavailable = false; failed = false
        } catch SupabaseError.http(let code, _) where code == 404 {
            unavailable = true
        } catch is CancellationError {
        } catch {
            failed = true
            print("SpeedWatch BOARD error \(error)"); fflush(stdout)
        }
    }

    #if DEBUG
    /// Made-up drivers for screenshots.
    nonisolated static func demoRows(_ b: Board) -> [Row] {
        let people: [(String, String?, Double, Double, Int)] = [
            ("canyon_carver", "2019 Miata", 93.4, 212.6, 11), ("slow_in", "GR86", 92.1, 148.0, 9),
            ("sidewinder", "2004 S2000", 91.2, 142.3, 8), ("eastbay_ed", nil, 90.6, 96.4, 6),
            ("two_wheels", "SV650", 89.8, 301.9, 14), ("golden_gti", "Mk7 GTI", 88.0, 77.5, 5),
        ]
        let sorted = people.sorted { b == .smooth ? $0.2 > $1.2 : $0.3 > $1.3 }
        return sorted.enumerated().map { i, p in
            Row(place: i + 1, people: 48, handle: p.0, car: p.1, score: b == .smooth ? p.2 : p.3,
                miles: p.3, drives: p.4, isMe: p.0 == "sidewinder")
        }
    }
    #endif
}

/// Your own best drives. Worked out on the phone and never sent.
enum TopDrives {
    enum Sort: String, CaseIterable, Identifiable {
        case smoothest, longest, topSpeed
        var id: Self { self }
        var title: String {
            switch self { case .smoothest: "Smoothest"; case .longest: "Longest"; case .topSpeed: "Top speed" }
        }
    }

    static func top(_ trips: [TripRecord], by sort: Sort, limit: Int = 10) -> [TripRecord] {
        let road = trips.filter { $0.kind == .car || $0.kind == .motorcycle }
        let sorted: [TripRecord]
        switch sort {
        case .smoothest:
            // Very short drives would crowd out real ones.
            sorted = road.filter { $0.smooth != nil && $0.miles >= DriverBoard.minDriveMiles }
                .sorted { ($0.smooth ?? 0, $0.miles) > ($1.smooth ?? 0, $1.miles) }
        case .longest: sorted = road.sorted { $0.miles > $1.miles }
        case .topSpeed: sorted = road.filter { $0.maxSpeedMph > 0 }.sorted { $0.maxSpeedMph > $1.maxSpeedMph }
        }
        return Array(sorted.prefix(limit))
    }

    static func value(_ t: TripRecord, _ sort: Sort) -> String {
        switch sort {
        case .smoothest: String(format: "%.0f", t.smooth ?? 0)
        case .longest: String(format: "%.1f mi", t.miles)
        case .topSpeed: String(format: "%.0f mph", t.maxSpeedMph)
        }
    }
}

#if DEBUG
extension HistoryStore {
    /// Made-up drives for the "My drives" screenshot. Kept in memory.
    static let boardDemo: HistoryStore = {
        let h = HistoryStore(url: nil)
        let drives: [(String, String, Double, Double, Double)] = [
            ("Los Gatos", "Santa Cruz", 24.6, 88, 58), ("Palo Alto", "Half Moon Bay", 21.3, 84, 55),
            ("Oakland", "Orinda", 12.8, 91, 47), ("Livermore", "Fremont", 31.2, 79, 63), ("Napa", "Calistoga", 27.0, 86, 54),
        ]
        let now = Date()
        h.setDemo(drives.enumerated().map { i, d in
            let start = now.addingTimeInterval(-7200 - Double(i) * 4 * 86_400)
            var x = DriveDetail(peakBrake: 0.42, peakLaunch: 0.27, peakCorner: 0.44, lostBrake: 420, lostLaunch: 120, lostCorner: 210, stopSigns: 9)
            // Made-up path through downtown San José.
            let path: [[Double]] = (0..<120).map { n in
                let k = Double(n)
                return [37.3300 + k * 0.00027, -121.8950 + 0.002 * sin(k / 9), k * 5 + 3 * sin(k / 5)]
            }
            x.events = [.init(kind: .brake, t: 95, lat: path[19][0], lng: path[19][1], value: 0.42),
                        .init(kind: .corner, t: 260, lat: path[52][0], lng: path[52][1], value: 0.44),
                        .init(kind: .stopSign, t: 430, lat: path[86][0], lng: path[86][1], value: 14, heading: 10)]
            x.lights = [10, 34, 60, 101].map { .init(t: path[$0][2], lat: path[$0][0], lng: path[$0][1], wait: $0 == 34 ? 41 : 0) }
            return TripRecord(start: start, end: start + d.2 * 100, miles: d.2, startLat: 0, startLng: 0, endLat: 0, endLng: 0,
                              startAddress: d.0, endAddress: d.1, maxSpeedMph: d.4, path: path,
                              movingSeconds: d.2 * 88, stoppedSeconds: d.2 * 12, smooth: d.3, smoothInputs: 60, turns: 20, detail: x,
                              weather: DriveWeather(samples: [.init(t: 0, tempF: 57, text: "Fog/Mist", windMph: 6, visibilityMiles: 2, humidity: 93, measured: start),
                                                              .init(t: 400, tempF: 66, text: "Partly Cloudy", windMph: 11, gustMph: 21, humidity: 58, measured: start)], final: true))
        })
        return h
    }()

    /// A made-up drive up a real road (Mount Hamilton Road), at 33 mph with one stop.
    static let replayDemo: TripRecord = {
        let road = RoadStore(cacheName: nil).roads.first { $0.id == "rd-130" }?.geometry?.points ?? []
        let line = FlyoverPath(points: road)
        var t = boardDemo.trips[0]
        t.path = stride(from: 0.0, to: min(line.total, 9000), by: 30).map { (m: Double) -> [Double] in
            let p = line.point(at: m), wait = m > 3000 ? 40.0 : 0
            return [p[0], p[1], m / 15 + wait]
        }
        t.startAddress = "Alum Rock"; t.endAddress = "Mount Hamilton Road"
        t.detail?.lights = []
        // Close together, so a picture is likely to catch one.
        let kinds: [DriveDetail.Kind] = [.brake, .corner, .launch]
        t.detail?.events = (0..<9).compactMap { (i: Int) -> DriveDetail.Event? in
            let s = 30 + Double(i) * 13
            guard let p = t.path.last(where: { $0[2] <= s }) else { return nil }
            return DriveDetail.Event(kind: kinds[i % 3], t: s, lat: p[0], lng: p[1], value: 0.42)
        }
        return t
    }()

    /// The same drive at another hour (Pacific time, in winter) and in other weather.
    static func replayDemo(hour: Double, sky: String) -> TripRecord {
        var t = replayDemo
        let length = t.end.timeIntervalSince(t.start)
        t.start = ISO8601DateFormatter().date(from: "2026-12-20T08:00:00Z")!.addingTimeInterval(hour * 3600)
        t.end = t.start.addingTimeInterval(length)
        t.weather = DriveWeather(samples: [.init(t: 0, tempF: 51, text: sky, night: hour > 18, measured: t.start)], final: true)
        return t
    }
}
#endif
