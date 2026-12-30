import Foundation

/// One week of driving, Monday to Sunday: smoothness against earlier weeks,
/// the best drive and one thing to work on. Worked out on the phone, never sent.
struct WeeklyRecap: Equatable {
    /// How the best drive was picked.
    enum BestReason: Equatable { case smoothest, longest }

    /// The one thing to work on. `drive` is where it showed up most.
    struct Tip: Equatable {
        enum Kind: Equatable { case overLimit, stopSigns, braking, launching, cornering, nothing, notEnough }
        var kind: Kind
        var title: String
        var why: String
        var how: String
        var drive: UUID?
    }

    var week: DateInterval
    var summary: DrivingSummary
    var before: DrivingSummary
    var trend: [DrivingSummary.Week]
    var trendText: String?
    var best: TripRecord?
    var bestReason = BestReason.smoothest
    var tip: Tip

    // MARK: Weeks

    /// Weeks start on Monday, like the Leaderboard, so a Sunday recap covers a whole week.
    static func monday(_ calendar: Calendar) -> Calendar {
        var c = calendar
        c.firstWeekday = 2
        return c
    }

    static func week(containing d: Date, calendar: Calendar = .current) -> DateInterval {
        monday(calendar).dateInterval(of: .weekOfYear, for: d) ?? DateInterval(start: d, duration: 7 * 86_400)
    }

    /// "2026-12-28": names the week in its notification.
    static func key(_ week: DateInterval, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: week.start)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    static func week(key: String, calendar: Calendar = .current) -> DateInterval? {
        let p = key.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3, let noon = calendar.date(from: DateComponents(year: p[0], month: p[1], day: p[2], hour: 12)) else { return nil }
        return week(containing: noon, calendar: calendar)
    }

    /// The week the recap opens on: this one on a Sunday, otherwise the last finished one.
    static func latest(now: Date, calendar: Calendar = .current) -> DateInterval {
        let this = week(containing: now, calendar: calendar)
        return calendar.component(.weekday, from: now) == 1 ? this : earlier(this, calendar: calendar)
    }

    static func earlier(_ w: DateInterval, calendar: Calendar = .current) -> DateInterval {
        week(containing: w.start.addingTimeInterval(-3600), calendar: calendar)
    }

    static func later(_ w: DateInterval, calendar: Calendar = .current) -> DateInterval {
        week(containing: w.end.addingTimeInterval(3600), calendar: calendar)
    }

    // MARK: Building

    static func road(_ t: TripRecord) -> Bool { t.kind == .car || t.kind == .motorcycle }

    static func trips(_ trips: [TripRecord], in w: DateInterval) -> [TripRecord] {
        trips.filter { road($0) && $0.start >= w.start && $0.start < w.end }
    }

    init(_ all: [TripRecord], week w: DateInterval, calendar: Calendar = .current) {
        week = w
        let mine = Self.trips(all, in: w)
        summary = DrivingSummary(mine)
        before = DrivingSummary(Self.trips(all, in: Self.earlier(w, calendar: calendar)))
        let points = DrivingSummary.trend(all, now: w.start.addingTimeInterval(3600), calendar: Self.monday(calendar))
        trend = points
        // Only when this week itself has a score; otherwise it would describe an old week.
        trendText = points.last?.start == w.start ? DrivingSummary.trendText(points) : nil
        (best, bestReason) = Self.best(mine)
        tip = Self.tip(mine, summary: summary, before: before)
    }

    /// The smoothest drive that would count on the Leaderboard (2 miles, a few turns, no
    /// speeding). Without one, the longest drive without speeding.
    static func best(_ trips: [TripRecord]) -> (TripRecord?, BestReason) {
        let counting = trips.filter { DriverBoard.counts($0) == .yes }
        if let b = counting.max(by: { ($0.smooth ?? 0, $0.miles) < ($1.smooth ?? 0, $1.miles) }) { return (b, .smoothest) }
        let calm = trips.filter { $0.overLimitAlerts == 0 && $0.maxSpeedMph <= DriverBoard.maxMph && $0.miles >= DriverBoard.minDriveMiles }
        return (calm.max { $0.miles < $1.miles }, .longest)
    }

    // MARK: One thing to work on

    /// Judgment, not tuned on real drives yet.
    static let minTipMiles = 10.0, manyWarnings = 2, manyStops = 2, stopShare = 0.3
    static let calmScore = 90.0

    static func tip(_ trips: [TripRecord], summary s: DrivingSummary, before: DrivingSummary) -> Tip {
        func most(_ n: (TripRecord) -> Int) -> UUID? {
            trips.max { n($0) < n($1) }.flatMap { n($0) > 0 ? $0.id : nil }
        }
        // Safety first, whatever cost the most smoothness.
        if s.overLimit >= manyWarnings {
            return Tip(kind: .overLimit, title: "Slow down near cameras",
                       why: "You got \(s.overLimit) over-limit warnings this week.",
                       how: "Check your speed when the limit drops, not when the warning sounds.",
                       drive: most(\.overLimitAlerts))
        }
        guard s.detailed > 0, s.detailedMiles >= minTipMiles else {
            return Tip(kind: .notEnough, title: "Not enough driving to say",
                       why: "This needs at least \(Int(minTipMiles)) recorded miles in the week.",
                       how: "Record a few more drives and it shows up here.", drive: nil)
        }
        let missed = s.detail.count(.stopSign)
        if missed >= manyStops, Double(missed) >= stopShare * Double(s.detail.stopSigns) {
            return Tip(kind: .stopSigns, title: "Come to a full stop",
                       why: "GPS didn't see you slow under 10 mph at \(missed) of \(s.detail.stopSigns) known stop signs. The map and GPS can be wrong, so check them on the drive.",
                       how: "Stop at the line, count one second, then go.",
                       drive: most { $0.detail?.count(.stopSign) ?? 0 })
        }
        let hard = DriveDetail.Kind.allCases.filter { $0 != .stopSign }.reduce(0) { $0 + s.detail.count($1) }
        guard let w = s.detail.worst, hard > 0 || (s.smooth ?? 100) < calmScore else {
            return Tip(kind: .nothing, title: "Nothing stands out", why: "No hard braking, launches or corners this week.",
                       how: "Keep driving like this.", drive: nil)
        }
        let n = s.detail.count(w.kind)
        let drive = most { $0.detail?.count(w.kind) ?? 0 }
        let share = Int((w.share * 100).rounded())
        func why(_ one: String, _ many: String, _ habit: String) -> String {
            let first = n == 0 ? "No \(many) this week, but \(habit) still cost the most smoothness (\(share)%)."
                : "\(n) \(n == 1 ? one : many) this week. \(habit.prefix(1).uppercased() + habit.dropFirst()) cost the most smoothness (\(share)%)."
            return [first, change(w.kind, s, before)].compactMap { $0 }.joined(separator: " ")
        }
        switch w.kind {
        case .launch:
            return Tip(kind: .launching, title: "Ease into the gas", why: why("hard launch", "hard launches", "speeding up"),
                       how: "Roll on the gas over two or three seconds when you pull away.", drive: drive)
        case .corner:
            return Tip(kind: .cornering, title: "Slow down before the turn", why: why("hard corner", "hard corners", "cornering"),
                       how: "Finish braking while you're still straight, then hold a steady speed through the turn.", drive: drive)
        default:
            return Tip(kind: .braking, title: "Brake earlier and softer", why: why("hard brake", "hard brakes", "braking"),
                       how: "Look further ahead and lift off the gas sooner, so the brakes only finish the job.", drive: drive)
        }
    }

    /// Per 100 miles, so a long week and a short one compare fairly. nil without enough miles in both.
    private static func change(_ k: DriveDetail.Kind, _ s: DrivingSummary, _ b: DrivingSummary) -> String? {
        guard s.detailedMiles >= 20, b.detailedMiles >= 20 else { return nil }
        let now = Int((Double(s.detail.count(k)) / s.detailedMiles * 100).rounded())
        let was = Int((Double(b.detail.count(k)) / b.detailedMiles * 100).rounded())
        guard now != was else { return now == 0 ? nil : "Same rate as last week." }
        return "That's \(now) per 100 miles, \(now < was ? "down" : "up") from \(was) last week."
    }

    // MARK: Notification text

    /// Only counts and the score: this can show on a locked screen, so no places and no speeds.
    var notification: (title: String, body: String) {
        var parts = ["\(summary.drives) drive\(summary.drives == 1 ? "" : "s"), \(Self.miles(summary.miles))."]
        if let s = summary.smooth { parts.append(String(format: "Smoothness %.0f.", s)) }
        if let t = trendText { parts.append(t) }
        parts.append("Tap for your recap.")
        return ("Your week of driving", parts.joined(separator: " "))
    }

    static func miles(_ m: Double) -> String { String(format: m < 10 ? "%.1f miles" : "%.0f miles", m) }
}

/// Stretches of road driven for the first time, against every earlier drive on this phone.
struct NewRoads: Equatable {
    /// One drive's new miles.
    struct Drive: Equatable, Identifiable { var id: UUID; var miles: Double }
    struct Named: Equatable, Hashable, Identifiable { var name: String; var miles: Double; var id: String { name } }
    /// A road the app knows by name.
    struct Line { var name: String; var points: [[Double]] }

    var miles = 0.0
    /// False in the first week, when everything would be new.
    var hasHistory = false
    var drives: [Drive] = []
    var named: [Named] = []
    /// The new stretches, [[lat, lng]], for the map.
    var stretches: [[[Double]]] = []

    static let stepM = 25.0, nearM = 40.0
    /// Shorter new bits are GPS wander, parking lots and lane changes.
    static let minRunM = 150.0
    /// Named roads: this much of the road driven this week, and at most this much of that part driven before.
    static let drivenShare = 0.6, knownShare = 0.25

    static func find(week: [TripRecord], earlier: [TripRecord], roads: [Line] = []) -> NewRoads {
        let week = week.filter(WeeklyRecap.road).sorted { $0.start < $1.start }
        let earlier = earlier.filter(WeeklyRecap.road)
        var out = NewRoads()
        out.hasHistory = earlier.contains { $0.path.count > 1 }

        let tracks = week.map { t in samples(t) }
        // Only history close to this week's roads is kept, so years of drives stay small in memory.
        var near = Set<Int64>()
        for p in tracks.joined().joined() { TrackGrid.around(p) { near.insert($0) } }
        var known = TrackGrid(), thisWeek = TrackGrid()
        for t in earlier { for strip in samples(t) { for p in strip where near.contains(TrackGrid.key(p)) { known.insert(p) } } }
        let before = known

        let minRun = Int(minRunM / stepM)
        for (t, strips) in zip(week, tracks) {
            var steps = 0
            for strip in strips {
                var run: [SIMD2<Double>] = []
                func close() {
                    if run.count > minRun {
                        steps += run.count - 1
                        out.stretches.append(thin(run))
                    }
                    run = []
                }
                for (i, p) in strip.enumerated() {
                    if known.has(p, within: nearM) { close() } else { run.append(p) }
                    // The drive's own trail counts as known a little later, so the way back isn't new again.
                    if i >= minRun { known.insert(strip[i - minRun]) }
                    thisWeek.insert(p)
                }
                close()
                for p in strip.suffix(minRun) { known.insert(p) }
            }
            if steps > 0 { out.drives.append(.init(id: t.id, miles: Double(steps) * stepM / 1609.344)) }
        }
        out.miles = out.drives.reduce(0) { $0 + $1.miles }
        out.drives.sort { $0.miles > $1.miles }
        if out.hasHistory { out.named = named(roads, thisWeek: thisWeek, before: before) }
        return out
    }

    private static func named(_ roads: [Line], thisWeek: TrackGrid, before: TrackGrid) -> [Named] {
        var best: [String: Double] = [:]
        for r in roads where r.points.count > 1 {
            let all = walk(r.points.compactMap { $0.count > 1 ? SIMD2($0[0], $0[1]) : nil }, step: 50, maxGap: .infinity).flatMap { $0 }
            let driven = all.filter { thisWeek.has($0, within: nearM) }
            guard !driven.isEmpty, Double(driven.count) >= drivenShare * Double(all.count) else { continue }
            guard Double(driven.filter { before.has($0, within: nearM) }.count) <= knownShare * Double(driven.count) else { continue }
            best[r.name] = max(best[r.name] ?? 0, Double(all.count - 1) * 50 / 1609.344)
        }
        return best.map { Named(name: $0.key, miles: $0.value) }.sorted { ($0.miles, $1.name) > ($1.miles, $0.name) }
    }

    /// The drive's path as points 25 m apart, split where GPS was lost.
    private static func samples(_ t: TripRecord) -> [[SIMD2<Double>]] {
        let p = t.path.compactMap { $0.count > 1 ? SIMD2($0[0], $0[1]) : nil }
        // Repaired gaps follow the road, where a straight can be longer than the gap limit.
        return walk(p, step: stepM, maxGap: (t.repairedGaps ?? 0) > 0 ? 2000 : 400)
    }

    private static func walk(_ line: [SIMD2<Double>], step: Double, maxGap: Double) -> [[SIMD2<Double>]] {
        guard var a = line.first else { return [] }
        var strips: [[SIMD2<Double>]] = [], cur = [a]
        var left = step          // distance to the next sample
        for b in line.dropFirst() {
            let d = TrackGrid.metres(a, b)
            if d > maxGap {
                strips.append(cur); cur = [b]; left = step
            } else if d > 0 {
                var at = left
                while at <= d { cur.append(a + (b - a) * (at / d)); at += step }
                left = at - d
            }
            a = b
        }
        strips.append(cur)
        return strips
    }

    /// Every other point is plenty for drawing.
    private static func thin(_ run: [SIMD2<Double>]) -> [[Double]] {
        run.enumerated().filter { $0.offset % 2 == 0 || $0.offset == run.count - 1 }.map { [$0.element.x, $0.element.y] }
    }
}

/// Track points in ~110 m cells. Points on top of each other are kept once, so a daily commute stays small.
struct TrackGrid {
    private var cells: [Int64: [SIMD2<Double>]] = [:]

    static func key(_ p: SIMD2<Double>) -> Int64 { RoadCoverage.PointGrid.key(p.x, p.y) }

    static func around(_ p: SIMD2<Double>, _ body: (Int64) -> Void) {
        let c = RoadCoverage.PointGrid.cell
        for dy in -1...1 { for dx in -1...1 { body(key(p + SIMD2(Double(dy) * c, Double(dx) * c))) } }
    }

    static func metres(_ a: SIMD2<Double>, _ b: SIMD2<Double>) -> Double {
        let kx = 111_320 * cos(a.x * .pi / 180)
        return hypot((b.y - a.y) * kx, (b.x - a.x) * 110_540)
    }

    mutating func insert(_ p: SIMD2<Double>) {
        let k = Self.key(p)
        if cells[k]?.contains(where: { Self.metres(p, $0) < 10 }) ?? false { return }
        cells[k, default: []].append(p)
    }

    func has(_ p: SIMD2<Double>, within m: Double) -> Bool {
        var hit = false
        Self.around(p) { k in
            if !hit, cells[k]?.contains(where: { Self.metres(p, $0) <= m }) ?? false { hit = true }
        }
        return hit
    }
}
