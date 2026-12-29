import CoreLocation
import Foundation
import Observation

/// A published drive as the list shows it (server function `course_feed`).
struct PublishedCourse: Codable, Hashable, Identifiable {
    var id: UUID
    /// Only on your own: which saved drive it came from.
    var localID: UUID?
    var author: UUID
    var handle: String
    var name: String
    var blurb: String?
    var miles: Double
    var corners: Int
    var startLat: Double
    var startLng: Double
    var away: Double
    var status: String
    var drivers: Int
    var record: Double?
    var recordHandle: String?
    var myBest: Double?

    enum CodingKeys: String, CodingKey {
        case id, author, handle, name, blurb, miles, corners, away, status, drivers, record
        case localID = "local_id", startLat = "start_lat", startLng = "start_lng"
        case recordHandle = "record_handle", myBest = "my_best"
    }
}

/// One line of a drive's leaderboard (server function `course_board`).
struct CourseBoardRow: Codable, Hashable, Identifiable {
    var place: Int
    var people: Int
    var userID: UUID
    var handle: String
    var car: String?
    var best: Double
    var bestOn: String
    var isMe: Bool
    var id: UUID { userID }
    enum CodingKeys: String, CodingKey { case place, people, userID = "user_id", handle, car, best, bestOn = "best_on", isMe = "is_me" }
}

/// Published drives and their course records. The phone sends a run's
/// smoothness score and when it finished (so it can't count twice), never
/// speeds, how long it took, or where you were outside the drive.
@MainActor
@Observable
final class CourseBoards {
    static let shared = CourseBoards()

    /// What the server says after a run.
    struct Standing: Codable, Equatable {
        var place: Int?
        var people: Int?
        var best: Double?
        var record: Bool
        var oldRecord: Double?
        enum CodingKeys: String, CodingKey { case place, people, best, record, oldRecord = "old_record" }
    }

    private(set) var feed: [PublishedCourse] = []
    private(set) var loaded = false
    private(set) var problem: String?
    private(set) var boards: [UUID: [CourseBoardRow]] = [:]
    private(set) var runs: [CourseRun]
    private(set) var standings: [UUID: Standing] = [:]      // by run
    private var routes: [UUID: Course] = [:]
    @ObservationIgnored private var sending = false
    @ObservationIgnored private let file: LocalRecordFile<CourseRun>
    @ObservationIgnored private let api: Supabase

    init(api: Supabase = .shared, filename: String? = "course-runs.json") {
        self.api = api
        file = LocalRecordFile(filename: filename)
        runs = file.load()
    }

    private func call(_ name: String, _ args: [String: Any] = [:]) async throws -> Data {
        try await Community.shared.ensureSignedIn()
        return try await api.rest("rpc/\(name)", method: "POST", json: args)
    }

    // MARK: Browse

    func load(near c: CLLocationCoordinate2D) async {
        #if DEBUG
        if UserDefaults.standard.string(forKey: "SWCourses") != nil { feed = Self.demoFeed; loaded = true; return }
        #endif
        do {
            feed = try Community.decoder.decode([PublishedCourse].self, from:
                try await call("course_feed", ["p_lat": c.latitude, "p_lng": c.longitude]))
            CourseStore.shared.match(published: feed)
            loaded = true; problem = nil
        } catch SupabaseError.http(let code, _) where code == 404 {
            problem = "Published drives aren't open yet. The drives you save work now."
        } catch is CancellationError {
        } catch {
            problem = "Couldn't load published drives. Pull down to try again."
            print("SpeedWatch COURSES error \(error)"); fflush(stdout)
        }
    }

    /// The road of a published drive, ready to drive.
    func course(for p: PublishedCourse) async -> Course? {
        if let id = p.localID, let mine = CourseStore.shared.course(id) { return mine }
        if let c = routes[p.id] { return c }
        #if DEBUG
        if UserDefaults.standard.string(forKey: "SWCourses") != nil { return Self.demoCourse }
        #endif
        struct Route: Decodable { var line: [[Double]]; var pins: [[Double]]; var expected_seconds: Double }
        guard let data = try? await call("course_route", ["p_id": p.id.uuidString]),
              let r = try? JSONDecoder().decode([Route].self, from: data).first, r.line.count > 1, r.pins.count > 1,
              (r.line + r.pins).allSatisfy({ $0.count == 2 }) else { return nil }
        let pins = r.pins.enumerated().map { i, q in
            CoursePin(name: CourseMath.pinTitle(i, of: r.pins.count), lat: q[0], lng: q[1])
        }
        let c = Course(id: p.id, name: p.name, pins: pins, line: r.line, miles: p.miles, corners: p.corners,
                       expectedSeconds: r.expected_seconds, serverID: p.id)
        routes[p.id] = c
        return c
    }

    func loadBoard(_ id: UUID) async {
        #if DEBUG
        if UserDefaults.standard.string(forKey: "SWCourses") != nil { boards[id] = Self.demoRows; return }
        #endif
        guard let data = try? await call("course_board", ["p_id": id.uuidString]),
              let rows = try? JSONDecoder().decode([CourseBoardRow].self, from: data) else { return }
        boards[id] = rows
    }

    // MARK: Publish

    enum Quota: Equatable { case unlimited, left(Int) }

    /// How many free published drives are left. nil when the server can't be asked.
    func quota() async -> Quota? {
        if Premium.isActive { return .unlimited }
        guard let d = try? await call("free_course_publishes_left"),
              let n = try? JSONSerialization.jsonObject(with: d, options: .fragmentsAllowed) else { return nil }
        return (n as? Int).map(Quota.left) ?? .unlimited
    }

    /// Sends the road and pins without the pins' names.
    func publish(_ c: Course, blurb: String) async throws {
        try await Community.shared.ensureSignedIn()
        // The server checks Premium itself, so make sure it has seen the purchase.
        await PremiumStore.shared.sync()
        let args: [String: Any] = [
            "p_local_id": c.id.uuidString, "p_name": c.name, "p_blurb": String(blurb.prefix(280)),
            "p_line": c.line, "p_pins": c.pins.map { [$0.lat, $0.lng] },
            "p_miles": (c.miles * 10).rounded() / 10, "p_corners": c.corners,
            "p_expected_seconds": Int(c.expectedSeconds.rounded()),
        ]
        let id = try JSONDecoder().decode(UUID.self, from: try await call("publish_course", args))
        CourseStore.shared.setServerID(id, for: c.id)
        print("SpeedWatch COURSES published \(id)"); fflush(stdout)
    }

    func unpublish(_ id: UUID) async throws {
        _ = try await call("unpublish_course", ["p_id": id.uuidString])
        feed.removeAll { $0.id == id }
        boards[id] = nil; routes[id] = nil
        for c in CourseStore.shared.records where c.serverID == id { CourseStore.shared.setServerID(nil, for: c.id) }
    }

    func removeMyScore(_ id: UUID) async throws {
        // Runs still waiting to be sent would put it straight back.
        for i in runs.indices where runs[i].serverID == id { runs[i].syncState = .localOnly; runs[i].serverID = nil }
        file.save(runs)
        _ = try await call("remove_course_effort", ["p_id": id.uuidString])
        if let i = feed.firstIndex(where: { $0.id == id }) { feed[i].myBest = nil }
        await loadBoard(id)
    }

    // MARK: Runs

    func runs(for c: Course) -> [CourseRun] {
        runs.filter { $0.courseID == c.id || (c.serverID != nil && $0.serverID == c.serverID) }
            .sorted { $0.finishedAt > $1.finishedAt }
    }

    func save(_ run: CourseRun) {
        runs.append(run)
        file.save(runs)
    }

    /// Sends finished runs that are waiting. Offline ones go next time; ones
    /// the server refuses are kept on the phone only.
    func send() async {
        guard !sending else { return }
        sending = true
        defer { sending = false }
        while let run = runs.first(where: { $0.syncState == .pendingUpload }) {
            guard let id = run.serverID, let s = run.smooth else { mark(run.id, .localOnly); continue }
            do {
                try await Community.shared.ensureSignedIn()
                guard Community.shared.profile != nil else { return }
                let data = try await call("submit_course_effort", [
                    "p_id": id.uuidString, "p_smooth": (s * 10).rounded() / 10, "p_inputs": run.inputs,
                    "p_finished": ISO8601DateFormatter().string(from: run.finishedAt),
                ])
                standings[run.id] = try? JSONDecoder().decode(Standing.self, from: data)
                mark(run.id, .synced)
            } catch SupabaseError.http(let code, let msg) where code == 400 {
                print("SpeedWatch COURSES refused: \(msg)"); fflush(stdout)
                mark(run.id, .localOnly)
            } catch { return }
        }
    }

    private func mark(_ id: UUID, _ s: SyncState) {
        guard let i = runs.firstIndex(where: { $0.id == id }) else { return }
        runs[i].syncState = s
        file.save(runs)
    }

    // MARK: Screenshots

    #if DEBUG
    /// Hicks Road from the bundled road list, for CI pictures.
    static var demoCourse: Course {
        let line = (RoadStore.shared.road(id: "rd-hicks")?.geometry?.coordinates ?? []).map { [$0.latitude, $0.longitude] }
        let ends = [line.first, line[safe: line.count / 2], line.last].compactMap { $0 }
        return Course(id: UUID(uuidString: "00000000-0000-0000-0000-00000000C0DE")!, name: "Reservoir Run",
                      pins: ends.enumerated().map { CoursePin(name: CourseMath.pinTitle($0.offset, of: ends.count), lat: $0.element[0], lng: $0.element[1]) },
                      line: line, miles: CourseMath.length(line) / CourseMath.metresPerMile,
                      corners: CornerFinder.corners(in: line.map { .init(latitude: $0[0], longitude: $0[1]) }).count,
                      expectedSeconds: 900, serverID: demoFeed[0].id)
    }
    static let demoFeed: [PublishedCourse] = {
        func one(_ n: Int, _ who: String, _ name: String, _ mi: Double, _ turns: Int, _ away: Double, _ drivers: Int, _ rec: Double?, _ by: String?, _ me: Double?) -> PublishedCourse {
            PublishedCourse(id: UUID(uuidString: "00000000-0000-0000-0000-00000000000\(n)")!, localID: nil, author: UUID(), handle: who,
                            name: name, blurb: n == 1 ? "Past the reservoir and over the top. Best on a clear morning." : nil,
                            miles: mi, corners: turns, startLat: 37.2, startLng: -121.9, away: away, status: "visible", drivers: drivers,
                            record: rec, recordHandle: by, myBest: me)
        }
        return [one(1, "canyon_carver", "Reservoir Run", 6.4, 38, 8.2, 23, 88.6, "slow_in", 84.1),
                one(2, "eastbay_ed", "Sunset over the bay", 14.2, 71, 19.4, 9, 86.3, "eastbay_ed", nil),
                one(3, "two_wheels", "Redwoods loop", 27.8, 160, 31.0, 0, nil, nil, nil)]
    }()
    static let demoRows: [CourseBoardRow] = [("slow_in", "GR86", 88.6), ("canyon_carver", "2019 Miata", 87.9), ("two_wheels", "SV650", 85.0),
                                             ("sidewinder", "2004 S2000", 84.1), ("golden_gti", "Mk7 GTI", 81.7)].enumerated().map { i, r in
        CourseBoardRow(place: i + 1, people: 23, userID: UUID(), handle: r.0, car: r.1, best: r.2, bestOn: "2026-12-2\(i)", isMe: r.0 == "sidewinder")
    }
    #endif
}

private extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
