import CoreLocation
import Foundation
import Observation

/// A road someone drove and posted (migration 0025). Speed is there only when
/// the poster chose to show it.
struct SharedDrive: Codable, Identifiable, Hashable {
    var id: UUID
    var localID: UUID?
    var author: UUID
    var handle: String
    var avatar: String?
    var title: String
    var roadID: String?
    var kind: String
    var car: String?
    var miles: Double
    var drivenOn: String        // yyyy-MM-dd
    var line: [[Double]]
    var speeds: [Double]?       // mph, one per point of the line
    var topMph: Int?
    var seconds: Int?
    var smooth: Double?
    var audience: String
    var status: String
    var createdAt: Date
    var likes: Int
    var liked: Bool
    var comments: Int
    enum CodingKeys: String, CodingKey {
        case id, author, handle, avatar, title, kind, car, miles, line, speeds, seconds, smooth, audience, status, likes, liked, comments
        case localID = "local_id", roadID = "road_id", drivenOn = "driven_on", topMph = "top_mph", createdAt = "created_at"
    }

    var ref: String { "drive:\(id.uuidString.lowercased())" }

    static let day: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        return f
    }()
    var when: String { Self.day.date(from: drivenOn)?.formatted(.dateTime.month(.abbreviated).day().year()) ?? drivenOn }

    /// Speed against distance, for the chart.
    var profile: [(mile: Double, mph: Double)] {
        guard let speeds, speeds.count == line.count else { return [] }
        var m = 0.0
        return line.indices.map { i in
            if i > 0 { m += TripRecorder.metres(line[i - 1][0], line[i - 1][1], line[i][0], line[i][1]) / 1609.344 }
            return (m, speeds[i])
        }
    }
}

/// What leaves the phone when a drive is posted: never where it started or
/// ended, and never the area around a place you park often.
enum DriveCut {
    /// Hidden around each private place, in metres. The circle is centred on a
    /// fixed grid square, not on the place, so the gaps of many posts can't be
    /// used to find it. At least half a mile is always hidden.
    static let zoneM = 1600.0
    static let grid = 0.01
    static let minMiles = 1.0
    static let maxPoints = 600

    struct Result: Equatable {
        var line: [[Double]]
        var speeds: [Double]?
        var miles: Double
        var seconds: Int?
    }

    static func centre(_ lat: Double, _ lng: Double) -> [Double] {
        [((lat / grid).rounded(.down) + 0.5) * grid, ((lng / grid).rounded(.down) + 0.5) * grid]
    }

    /// Where drives started or ended three times or more.
    static func oftenParked(_ trips: [TripRecord]) -> [[Double]] {
        struct Cell: Hashable { var a, b: Int }
        func cell(_ p: [Double]) -> Cell { Cell(a: Int((p[0] / grid).rounded(.down)), b: Int((p[1] / grid).rounded(.down))) }
        let places = trips.flatMap { [[$0.startLat, $0.startLng], [$0.endLat, $0.endLng]] }
        let byCell = Dictionary(grouping: places, by: cell)
        return byCell.compactMap { c, mine in
            let near = (-1...1).flatMap { da in (-1...1).flatMap { db in byCell[Cell(a: c.a + da, b: c.b + db)] ?? [] } }
            let often = mine.contains { p in
                var n = 0
                return near.contains { q in
                    if TripRecorder.metres(p[0], p[1], q[0], q[1]) <= CourseMath.homeRadiusM { n += 1 }
                    return n >= CourseMath.homeVisits
                }
            }
            return often ? centre(mine[0][0], mine[0][1]) : nil
        }
    }

    /// The longest stretch outside every private circle, or nil when that's too short to post.
    static func cut(_ t: TripRecord, trips: [TripRecord]) -> Result? {
        guard t.kind != .aircraft else { return nil }
        let path = t.path.filter { $0.count >= 2 }
        guard let first = path.first, let last = path.last else { return nil }
        let zones = [centre(t.startLat, t.startLng), centre(t.endLat, t.endLng), centre(first[0], first[1]), centre(last[0], last[1])] + oftenParked(trips)
        func hidden(_ lat: Double, _ lng: Double) -> Bool { zones.contains { TripRecorder.metres($0[0], $0[1], lat, lng) < zoneM } }

        var best: ArraySlice<[Double]> = [], bestM = 0.0
        var from = 0, metres = 0.0
        func close(_ end: Int) {
            if metres > bestM { bestM = metres; best = path[from..<end] }
        }
        for i in path.indices {
            if hidden(path[i][0], path[i][1]) { close(i); from = i + 1; metres = 0; continue }
            guard i > from else { continue }
            let a = path[i - 1], b = path[i]
            let step = TripRecorder.metres(a[0], a[1], b[0], b[1])
            // A long gap can jump over a private place: look along it.
            let n = Int(step / 200)
            if n > 0, (1...n).contains(where: { k in
                let f = Double(k) / Double(n + 1)
                return hidden(a[0] + (b[0] - a[0]) * f, a[1] + (b[1] - a[1]) * f)
            }) { close(i); from = i; metres = 0; continue }
            metres += step
        }
        close(path.count)
        guard bestM / 1609.344 >= minMiles else { return nil }

        let piece = Array(best)
        let timed = piece.allSatisfy { $0.count > 2 } && piece.last![2] > piece.first![2]
        let speeds = timed ? Self.speeds(piece, cap: t.maxSpeedMph) : nil
        let keep = thin(piece)
        func round5(_ v: Double) -> Double { (v * 1e5).rounded() / 1e5 }
        let line: [[Double]] = keep.map { (i: Int) -> [Double] in [round5(piece[i][0]), round5(piece[i][1])] }
        let shown: [Double]? = speeds.map { s in keep.map { (i: Int) -> Double in s[i].rounded() } }
        return Result(line: line, speeds: shown,
                      miles: bestM / 1609.344,
                      seconds: timed ? Int(piece.last![2] - piece.first![2]) : nil)
    }

    /// Speed at each point from the distance and time to its neighbours.
    static func speeds(_ p: [[Double]], cap: Double) -> [Double] {
        p.indices.map { i in
            let a = max(0, i - 1), b = min(p.count - 1, i + 1)
            var m = 0.0
            for k in a..<b { m += TripRecorder.metres(p[k][0], p[k][1], p[k + 1][0], p[k + 1][1]) }
            let dt = p[b][2] - p[a][2]
            guard dt > 0 else { return 0 }
            return min(m / dt * 2.236936, cap, 200)
        }
    }

    /// At most 600 points: some evenly spaced (for speed), the rest where the road bends.
    static func thin(_ p: [[Double]], to limit: Int = maxPoints) -> [Int] {
        guard p.count > limit else { return Array(p.indices) }
        let last = p.count - 1, step = Double(last) / Double(limit / 2 - 1)
        var even = [last]
        for x in stride(from: 0.0, to: Double(last), by: step) { even.append(Int(x)) }
        var reach = 4.0
        while true {
            let all = Set(even).union(bends(p, reach: reach))
            if all.count <= limit { return all.sorted() }
            reach *= 1.6
        }
    }

    /// Douglas-Peucker without recursion: points more than `reach` metres off the straight line.
    private static func bends(_ p: [[Double]], reach: Double) -> [Int] {
        var keep = [0, p.count - 1], stack = [(0, p.count - 1)]
        while let (a, b) = stack.popLast() {
            guard b - a > 1 else { continue }
            var worst = 0.0, at = a
            for i in (a + 1)..<b {
                let d = RouteProgress.distanceToSegment(.init(lat: p[i][0], lng: p[i][1]), p[a], p[b]).0
                if d > worst { worst = d; at = i }
            }
            if worst > reach { keep.append(at); stack.append((a, at)); stack.append((at, b)) }
        }
        return keep
    }

    /// The best-known road this drive covered, for its name and link.
    @MainActor
    static func road(_ line: [[Double]], store: BayAreaRoads = .shared) -> AreaRoad? {
        guard let s = line.map({ $0[0] }).min(), let n = line.map({ $0[0] }).max(),
              let w = line.map({ $0[1] }).min(), let e = line.map({ $0[1] }).max() else { return nil }
        let lats = (s - 0.002)...(n + 0.002), lngs = (w - 0.002)...(e + 0.002)
        var best: AreaRoad?
        for r in store.roads {
            let c = store.line(r)
            guard c.count > 1 else { continue }
            let step = max(1, c.count / 24)
            let some: [[Double]] = stride(from: 0, to: c.count, by: step).map { (i: Int) -> [Double] in [c[i].latitude, c[i].longitude] }
            var inside = 0      // quick check before the slow one
            for q in some where lats.contains(q[0]) && lngs.contains(q[1]) { inside += 1 }
            let longest: Double = best?.lengthMi ?? 0
            guard inside * 10 >= some.count * 6, r.lengthMi > longest,
                  CourseMath.share(of: some, near: line, reach: 90) >= 0.6 else { continue }
            best = r
        }
        return best
    }
}

/// Posted roads: everyone's, or one person's.
@MainActor
@Observable
final class DriveStore {
    static let shared = DriveStore()
    private(set) var drives: [SharedDrive] = []
    private(set) var loading = false
    private(set) var ended = false
    private(set) var loaded = false
    private(set) var problem: String?
    let author: UUID?
    private let people: PeopleStore

    init(author: UUID? = nil, people: PeopleStore = .shared) {
        self.author = author
        self.people = people
        #if DEBUG
        if PeopleStore.isDemo { drives = Self.demo.filter { author == nil || $0.author == author }; ended = true; loaded = true }
        #endif
    }

    func reload() async { await load(before: nil) }

    func loadMore(after d: SharedDrive) async {
        guard !ended, d.id == drives.last?.id else { return }
        await load(before: d.createdAt)
    }

    private func load(before: Date?) async {
        guard !PeopleStore.isDemo, !loading else { return }
        loading = true; defer { loading = false }
        var b: [String: Any] = [:]
        if let author { b["p_user"] = author.uuidString }
        if let t = FeedStore.query(before: before, scene: nil, author: nil)["p_before"] { b["p_before"] = t }
        do {
            let page: [SharedDrive] = try await people.get("drives", b)
            let have = Set(drives.map(\.id))
            drives = before == nil ? page : drives + page.filter { !have.contains($0.id) }
            ended = page.count < 10
            problem = nil
        } catch is CancellationError { return
        } catch let e as URLError where e.code == .cancelled { return
        } catch { problem = feedProblem(error) }
        loaded = true
    }

    func like(_ d: SharedDrive) async throws {
        guard let i = drives.firstIndex(where: { $0.id == d.id }) else { return }
        flip(i)
        guard !PeopleStore.isDemo else { return }
        do { _ = try await people.call("like_ref", ["p_ref": d.ref, "p_on": drives[i].liked]) }
        catch { if let i = drives.firstIndex(where: { $0.id == d.id }) { flip(i) }; throw error }
    }
    private func flip(_ i: Int) {
        drives[i].liked.toggle()
        drives[i].likes = max(0, drives[i].likes + (drives[i].liked ? 1 : -1))
    }

    func commented(_ d: SharedDrive, count: Int) {
        if let i = drives.firstIndex(where: { $0.id == d.id }) { drives[i].comments = count }
    }

    func delete(_ d: SharedDrive) async throws {
        _ = try await people.call("delete_drive", ["p_id": d.id.uuidString])
        drives.removeAll { $0.id == d.id }
    }

    func report(_ d: SharedDrive, _ reason: String) async throws {
        try await people.community.report(type: "drive", id: d.id, reason: reason)
        drives.removeAll { $0.id == d.id }
    }

    func block(_ d: SharedDrive) async throws {
        try await people.block(d.author)
        drives.removeAll { $0.author == d.author }
    }

    struct Draft {
        var trip: TripRecord
        var cut: DriveCut.Result
        var title: String
        var road: AreaRoad?
        var car: String?
        var audience: String
    }

    /// The exact body that goes up. Without speed, nothing that gives speed away goes either.
    nonisolated static func body(_ d: Draft, speed: Bool) -> [String: Any] {
        var b: [String: Any] = ["p_local_id": d.trip.id.uuidString, "p_title": String(d.title.prefix(80)), "p_line": d.cut.line,
                                "p_miles": (d.cut.miles * 10).rounded() / 10, "p_driven_on": SharedDrive.day.string(from: d.trip.start),
                                "p_kind": d.trip.kind.rawValue, "p_audience": d.audience]
        if let c = d.car, !c.isEmpty { b["p_car"] = String(c.prefix(60)) }
        if let r = d.road { b["p_road_id"] = r.id }
        if speed, let s = d.cut.speeds, let t = d.cut.seconds {
            b["p_speeds"] = s; b["p_seconds"] = t
            b["p_top"] = Int(min(200, max(d.trip.maxSpeedMph, s.max() ?? 0)).rounded())
        }
        if let s = d.trip.smooth { b["p_smooth"] = (s * 10).rounded() / 10 }
        return b
    }

    func share(_ d: Draft, speed: Bool) async throws {
        _ = try await people.call("share_drive", Self.body(d, speed: speed))
        await reload()
    }
}
