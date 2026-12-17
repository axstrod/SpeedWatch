import Foundation

/// Pure turn-by-turn progress logic: no MapKit or CoreLocation, so it can be
/// unit-tested. Coordinates are [lat, lng]; distances are metres.
struct RouteProgress {
    struct Maneuver: Equatable {
        var along: Double          // metres from route start where the maneuver happens
        var instruction: String
    }

    struct Fix: Equatable {
        var lat: Double
        var lng: Double
    }

    enum Event: Equatable {
        case speak(String)
        case reroute
        case arrived
    }

    // Tunables
    static let offRouteM: Double = 50
    static let offRouteFixes = 3
    static let rerouteCooldown: TimeInterval = 15
    static let arriveM: Double = 30
    /// Announcement tiers: (distance before the maneuver, include distance in speech).
    static let tiers: [(m: Double, sayDistance: Bool)] = [(1610, true), (400, true), (60, false)]

    let points: [[Double]]
    let cumulative: [Double]
    let maneuvers: [Maneuver]
    var total: Double { cumulative.last ?? 0 }

    // State
    private(set) var along: Double = 0
    private(set) var offset: Double = 0
    private(set) var segment = 0
    private(set) var next = 0                     // index into maneuvers
    private var spoken: Set<String> = []
    private var offCount = 0
    private var lastReroute = Date.distantPast
    private(set) var arrived = false

    init(points: [[Double]], maneuvers: [Maneuver]) {
        self.points = points
        var c: [Double] = [0]
        for (a, b) in zip(points, points.dropFirst()) {
            c.append(c.last! + Self.metres(a, b))
        }
        cumulative = c
        self.maneuvers = maneuvers.sorted { $0.along < $1.along }
    }

    // MARK: Read-outs

    var remaining: Double { max(0, total - along) }
    var nextManeuver: Maneuver? { next < maneuvers.count ? maneuvers[next] : nil }
    var thenManeuver: Maneuver? { next + 1 < maneuvers.count ? maneuvers[next + 1] : nil }
    var distanceToNext: Double? { nextManeuver.map { max(0, $0.along - along) } }

    /// What to say when guidance starts. Marks the tiers it covers as spoken,
    /// so the first fix doesn't repeat it.
    mutating func openingAnnouncement() -> String? {
        guard let m = nextManeuver else { return nil }
        let d = max(0, m.along - along)
        var text: String?
        for (i, tier) in Self.tiers.enumerated() where d <= tier.m {
            spoken.insert("\(next)#\(i)")
            text = tier.sayDistance ? "In \(Self.spokenDistance(d)), \(Self.lowerFirst(m.instruction))" : m.instruction
        }
        return text ?? m.instruction
    }

    // MARK: Update

    mutating func update(_ fix: Fix, now: Date = .now) -> [Event] {
        guard !arrived, points.count >= 2 else { return [] }
        project(fix)
        var events: [Event] = []

        // Off route?
        if offset > Self.offRouteM {
            offCount += 1
            if offCount >= Self.offRouteFixes, now.timeIntervalSince(lastReroute) >= Self.rerouteCooldown {
                lastReroute = now
                offCount = 0
                return [.reroute]
            }
            return []
        }
        offCount = 0

        // Arrival
        // Near the end point only counts past halfway: loops and out-and-backs start there too.
        if let end = points.last, remaining <= Self.arriveM
            || (Self.metres([fix.lat, fix.lng], end) <= Self.arriveM && along > total * 0.5) {
            arrived = true
            return [.arrived]
        }

        // Advance past maneuvers we've driven through.
        while let m = nextManeuver, along > m.along + 15 { next += 1 }

        // Announce the next maneuver at each tier once.
        if let m = nextManeuver, let d = distanceToNext {
            let isLast = next == maneuvers.count - 1
            for (i, tier) in Self.tiers.enumerated().reversed() where d <= tier.m {
                let key = "\(next)#\(i)"
                guard !spoken.contains(key) else { continue }
                // Mark this and every wider (earlier) tier as spoken.
                for j in 0...i { spoken.insert("\(next)#\(j)") }
                // Skip a far tier if the previous maneuver was just behind us.
                let gap = m.along - (next > 0 ? maneuvers[next - 1].along : 0)
                if tier.sayDistance && gap < tier.m * 0.6 && i == 0 { break }
                let text = tier.sayDistance
                    ? "In \(Self.spokenDistance(d)), \(Self.lowerFirst(m.instruction))"
                    : m.instruction
                events.append(.speak(isLast && !tier.sayDistance ? m.instruction : text))
                break
            }
        }
        return events
    }

    /// Project the fix onto the route, preferring the stretch near the last
    /// known position so overlapping roads (out-and-back) don't jump.
    private mutating func project(_ fix: Fix) {
        func best(in range: Range<Int>) -> (seg: Int, off: Double, along: Double) {
            var r = (seg: segment, off: Double.infinity, along: along)
            for i in range {
                let (d, t) = Self.distanceToSegment(fix, points[i], points[i + 1])
                if d < r.off {
                    r = (i, d, cumulative[i] + t * (cumulative[i + 1] - cumulative[i]))
                }
            }
            return r
        }
        let segs = points.count - 1
        let lo = max(0, segment - 3), hi = min(segs, segment + 60)
        var r = best(in: lo..<hi)
        if r.off > Self.offRouteM { r = best(in: 0..<segs) }
        segment = r.seg
        offset = r.off
        along = r.along
    }

    /// Distance along the route of the point closest to `fix`, searching every segment.
    func alongRoute(of fix: Fix) -> Double {
        var best = (off: Double.infinity, along: 0.0)
        for i in 0..<max(0, points.count - 1) {
            let (d, t) = Self.distanceToSegment(fix, points[i], points[i + 1])
            if d < best.off { best = (d, cumulative[i] + t * (cumulative[i + 1] - cumulative[i])) }
        }
        return best.along
    }

    // MARK: Map drawing

    /// Index of the segment that contains `d` metres along the route.
    private func segmentIndex(atAlong d: Double) -> Int {
        guard points.count >= 2 else { return 0 }
        var lo = 0, hi = points.count - 2
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if cumulative[mid] <= d { lo = mid } else { hi = mid - 1 }
        }
        return lo
    }

    /// The point `d` metres along the route, as [lat, lng].
    func coordinate(atAlong d: Double) -> [Double] {
        guard let first = points.first else { return [0, 0] }
        guard points.count >= 2 else { return first }
        let d = max(0, min(total, d))
        let i = segmentIndex(atAlong: d)
        let len = cumulative[i + 1] - cumulative[i]
        let t = len > 0 ? (d - cumulative[i]) / len : 0
        let a = points[i], b = points[i + 1]
        return [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t]
    }

    /// Direction of travel at `d` metres along, in degrees clockwise from north.
    /// Looks a little ahead so the map turns smoothly instead of snapping at
    /// every bend in the line.
    func bearing(atAlong d: Double, lookahead: Double = 35) -> Double {
        var from = d, to = d + lookahead
        if to > total { to = total; from = max(0, total - lookahead) }
        return Self.bearing(coordinate(atAlong: from), coordinate(atAlong: to))
    }

    /// The route cut at `d` metres: the part already covered and the part ahead.
    /// Both include the cut point, so the two lines meet without a gap.
    func split(atAlong d: Double) -> (traveled: [[Double]], ahead: [[Double]]) {
        guard points.count >= 2 else { return ([], points) }
        let d = max(0, min(total, d))
        let i = segmentIndex(atAlong: d)
        let cut = coordinate(atAlong: d)
        return (Array(points[0...i]) + [cut], [cut] + Array(points[(i + 1)...]))
    }

    /// Compass bearing from a to b, degrees 0..<360.
    static func bearing(_ a: [Double], _ b: [Double]) -> Double {
        let rad = Double.pi / 180
        let x = (b[1] - a[1]) * cos((a[0] + b[0]) / 2 * rad)
        let y = b[0] - a[0]
        guard x != 0 || y != 0 else { return 0 }
        let deg = atan2(x, y) / rad
        return deg < 0 ? deg + 360 : deg
    }

    // MARK: Geometry

    static func metres(_ a: [Double], _ b: [Double]) -> Double {
        let rad = Double.pi / 180, R = 6_378_137.0
        let x = (b[1] - a[1]) * rad * R * cos((a[0] + b[0]) / 2 * rad)
        let y = (b[0] - a[0]) * rad * R
        return hypot(x, y)
    }

    /// Distance from the fix to segment a–b, and how far along it (0...1) the closest point is.
    static func distanceToSegment(_ p: Fix, _ a: [Double], _ b: [Double]) -> (Double, Double) {
        let rad = Double.pi / 180, R = 6_378_137.0, k = cos(p.lat * rad)
        let ax = (a[1] - p.lng) * rad * R * k, ay = (a[0] - p.lat) * rad * R
        let bx = (b[1] - p.lng) * rad * R * k, by = (b[0] - p.lat) * rad * R
        let dx = bx - ax, dy = by - ay
        let l2 = dx * dx + dy * dy
        let t = l2 == 0 ? 0 : max(0, min(1, (-ax * dx - ay * dy) / l2))
        return (hypot(ax + t * dx, ay + t * dy), t)
    }

    // MARK: Formatting (US units)

    static func spokenDistance(_ m: Double) -> String {
        let miles = m / 1609.344
        if miles >= 0.95 { return miles < 1.5 ? "1 mile" : "\(Int(miles.rounded())) miles" }
        if miles >= 0.2 {
            switch miles {
            case ..<0.35: return "a quarter mile"
            case ..<0.6: return "half a mile"
            default: return "three quarters of a mile"
            }
        }
        let feet = Int((m * 3.28084 / 100).rounded()) * 100
        return "\(max(100, feet)) feet"
    }

    static func shortDistance(_ m: Double) -> String {
        let miles = m / 1609.344
        if miles >= 10 { return "\(Int(miles.rounded())) mi" }
        if miles >= 0.1 { return String(format: "%.1f mi", miles) }
        let feet = Int((m * 3.28084 / 50).rounded()) * 50
        return "\(max(50, feet)) ft"
    }

    static func lowerFirst(_ s: String) -> String {
        guard let f = s.first else { return s }
        return f.lowercased() + s.dropFirst()
    }
}
