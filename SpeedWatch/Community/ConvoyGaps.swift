import CoreLocation
import Foundation

// How far ahead or behind each convoy friend is, and who dropped back or
// stopped. Worked out on this phone from the positions a convoy already
// shares. No speeds: none are read, computed or shown.

/// The path someone has driven during the convoy, with road distance along it.
struct ConvoyTrail {
    struct Point {
        var lat: Double
        var lng: Double
        var along: Double     // metres since the trail began
        var from: Date        // arrived here
        var until: Date       // last seen here
    }
    static let minStep = 12.0        // smaller moves are GPS noise
    static let maxJump = 1_000.0     // no signal for a while: start over
    static let maxPoints = 2_000
    static let tolerance = 50.0      // metres off the path that still count as on it

    private(set) var points: [Point] = []
    var along: Double { points.last?.along ?? 0 }

    mutating func add(lat: Double, lng: Double, at t: Date) {
        guard let last = points.last else {
            points = [Point(lat: lat, lng: lng, along: 0, from: t, until: t)]
            return
        }
        let d = Geo.metres(last.lat, last.lng, lat, lng)
        if d < Self.minStep {
            points[points.count - 1].until = max(last.until, t)
        } else if d > Self.maxJump {
            points = [Point(lat: lat, lng: lng, along: 0, from: t, until: t)]
        } else {
            points.append(Point(lat: lat, lng: lng, along: last.along + d, from: t, until: t))
            if points.count > Self.maxPoints { points.removeFirst(points.count - Self.maxPoints) }
        }
    }

    /// Where they were at `t`.
    func position(at t: Date) -> (lat: Double, lng: Double, along: Double)? {
        guard let last = points.last, let first = points.first else { return nil }
        if t >= last.from { return (last.lat, last.lng, last.along) }
        guard let i = points.lastIndex(where: { $0.from <= t }) else { return (first.lat, first.lng, first.along) }
        let a = points[i], b = points[i + 1]
        let span = b.from.timeIntervalSince(a.until)
        let f = span > 0 ? min(1, max(0, t.timeIntervalSince(a.until) / span)) : 1
        return (a.lat + (b.lat - a.lat) * f, a.lng + (b.lng - a.lng) * f, a.along + (b.along - a.along) * f)
    }

    /// Direction of the last stretch, degrees from north.
    var course: Double? {
        guard points.count >= 2 else { return nil }
        let a = points[points.count - 2], b = points[points.count - 1]
        return Geo.bearing(a.lat, a.lng, b.lat, b.lng)
    }

    /// Distance along the trail of the most recent pass by this spot, or nil if
    /// it isn't on the trail. With a heading, the other direction of the same
    /// road (out-and-backs, switchbacks) doesn't count.
    func match(lat: Double, lng: Double, heading: Double?) -> Double? {
        guard points.count >= 2 else { return nil }
        var best: (d: Double, along: Double)?
        for i in stride(from: points.count - 1, to: 0, by: -1) {
            let a = points[i - 1], b = points[i]
            var near = false
            if heading.map({ Geo.angle($0, Geo.bearing(a.lat, a.lng, b.lat, b.lng)) <= 100 }) ?? true {
                let k = cos(lat * .pi / 180) * Geo.perDegree
                let ax = (a.lng - lng) * k, ay = (a.lat - lat) * Geo.perDegree
                let dx = (b.lng - a.lng) * k, dy = (b.lat - a.lat) * Geo.perDegree
                let len2 = dx * dx + dy * dy
                let raw = len2 > 0 ? -(ax * dx + ay * dy) / len2 : 0
                let f = min(1, max(0, raw))
                let d = hypot(ax + dx * f, ay + dy * f)
                // Past either end of the trail isn't on it.
                let past = (i == points.count - 1 && raw > 1) || (i == 1 && raw < 0)
                if d <= (past ? 15 : Self.tolerance) {
                    near = true
                    if d < best?.d ?? .infinity { best = (d, a.along + (b.along - a.along) * f) }
                }
            }
            if best != nil && !near { break }
        }
        return best?.along
    }
}

/// Small flat-earth helpers (fine over a convoy's few miles).
private enum Geo {
    static let perDegree = 111_195.0

    static func metres(_ aLat: Double, _ aLng: Double, _ bLat: Double, _ bLng: Double) -> Double {
        hypot((bLng - aLng) * cos((aLat + bLat) / 2 * .pi / 180), bLat - aLat) * perDegree
    }
    static func bearing(_ aLat: Double, _ aLng: Double, _ bLat: Double, _ bLng: Double) -> Double {
        let r = atan2((bLng - aLng) * cos((aLat + bLat) / 2 * .pi / 180), bLat - aLat) * 180 / .pi
        return r < 0 ? r + 360 : r
    }
    static func angle(_ a: Double, _ b: Double) -> Double {
        let d = abs(a - b).truncatingRemainder(dividingBy: 360)
        return min(d, 360 - d)
    }
}

/// One friend's place in the convoy.
struct ConvoyGap: Identifiable, Equatable {
    enum Place: Equatable {
        case together
        case ahead(Double)     // metres along the road
        case behind(Double)
        case away(Double)      // on another road: straight-line metres
    }
    var id: UUID
    var name: String
    var place: Place
    var stopped = false
    /// Seconds since their phone last reported, once that's too long ago to trust the gap.
    var silent: Int?

    /// "0.4 mi behind"
    var placeText: String {
        switch place {
        case .together: "With you"
        case .ahead(let m): "\(RouteProgress.shortDistance(m)) ahead"
        case .behind(let m): "\(RouteProgress.shortDistance(m)) behind"
        case .away(let m): "\(RouteProgress.shortDistance(m)) away"
        }
    }
    var text: String {
        if let s = silent { return "No signal for \(s) sec" }
        return stopped ? "Stopped · \(placeText)" : placeText
    }
    /// List order: front of the convoy first, friends on other roads last.
    var order: Double {
        switch place {
        case .ahead(let m): -m
        case .together: 0
        case .behind(let m): m
        case .away(let m): 1_000_000 + m
        }
    }
    var metres: Double {
        switch place {
        case .together: 0
        case .ahead(let m), .behind(let m), .away(let m): m
        }
    }
}

/// Turns each round of positions into gaps and heads-ups. Pure logic, tested
/// in ConvoyGapsTests.
struct ConvoyMonitor {
    struct Report {
        var id: UUID
        var name: String
        var lat: Double
        var lng: Double
        var heading: Double?
        var at: Date
    }
    struct Me {
        var lat: Double
        var lng: Double
        var course: Double?
        var at: Date
    }
    enum Alert: Equatable {
        case droppedBack(name: String, metres: Double)
        case stopped(name: String, place: ConvoyGap.Place)
    }

    // Tunables (metres, seconds)
    static let togetherM = 60.0
    static let droppedM = 800.0          // half a mile
    static let droppedFor = 12.0         // for this long, so one bad fix doesn't count
    static let regroupedM = 400.0        // back within a quarter mile re-arms it
    static let droppedCooldown = 180.0
    static let stoppedFor = 60.0         // longer than most red lights
    static let stoppedRadius = 25.0
    static let stoppedApartM = 250.0     // stopping together isn't news
    static let nearM = 1_600.0           // no alerts about someone who hasn't joined up yet
    static let silentAfter = 30.0

    private struct Friend {
        var trail = ConvoyTrail()
        var stillLat: Double
        var stillLng: Double
        var stillSince: Date
        var joinedUp = false
        var wasClose = false
        var behindSince: Date?
        var droppedAt: Date?
        var stopAlertAt: (lat: Double, lng: Double)?
    }
    private var mine = ConvoyTrail()
    private var friends: [UUID: Friend] = [:]

    /// `me` is nil without a usable GPS fix; then there are no gaps to show.
    mutating func update(me: Me?, friends reports: [Report], now: Date) -> (gaps: [ConvoyGap], alerts: [Alert]) {
        if let me { mine.add(lat: me.lat, lng: me.lng, at: me.at) }
        var gaps: [ConvoyGap] = []
        var alerts: [Alert] = []
        for r in reports {
            var f = friends[r.id] ?? Friend(stillLat: r.lat, stillLng: r.lng, stillSince: r.at)
            f.trail.add(lat: r.lat, lng: r.lng, at: r.at)
            if Geo.metres(f.stillLat, f.stillLng, r.lat, r.lng) > Self.stoppedRadius {
                f.stillLat = r.lat; f.stillLng = r.lng; f.stillSince = r.at
            }
            if let s = f.stopAlertAt, Geo.metres(s.lat, s.lng, r.lat, r.lng) > 100 { f.stopAlertAt = nil }

            defer { friends[r.id] = f }
            guard let me else { f.behindSince = nil; continue }   // their path still counts
            let age = now.timeIntervalSince(r.at)
            var gap = ConvoyGap(id: r.id, name: r.name, place: place(of: r, trail: f.trail, me: me, now: now))
            gap.stopped = r.at.timeIntervalSince(f.stillSince) >= Self.stoppedFor
            if age > Self.silentAfter {
                gap.silent = Int(age)
                f.behindSince = nil
            } else {
                Self.check(gap, &f, r, now: now, into: &alerts)
            }
            gaps.append(gap)
        }
        return (gaps.sorted { ($0.order, $0.name) < ($1.order, $1.name) }, alerts)
    }

    private static func check(_ gap: ConvoyGap, _ f: inout Friend, _ r: Report, now: Date, into alerts: inout [Alert]) {
        if gap.metres < nearM { f.joinedUp = true }
        guard f.joinedUp else { return }

        if gap.stopped, f.stopAlertAt == nil, gap.metres > stoppedApartM {
            f.stopAlertAt = (r.lat, r.lng)
            f.wasClose = false          // "stopped" already says they're not following
            alerts.append(.stopped(name: gap.name, place: gap.place))
        }

        if case .behind(let m) = gap.place, m >= droppedM, f.wasClose {
            let since = f.behindSince ?? now
            f.behindSince = since
            if now.timeIntervalSince(since) >= droppedFor,
               f.droppedAt.map({ now.timeIntervalSince($0) >= droppedCooldown }) ?? true {
                f.droppedAt = now
                f.wasClose = false
                f.behindSince = nil
                alerts.append(.droppedBack(name: gap.name, metres: m))
            }
        } else {
            f.behindSince = nil
            if gap.metres < regroupedM { f.wasClose = true }
        }
    }

    private func place(of r: Report, trail: ConvoyTrail, me: Me, now: Date) -> ConvoyGap.Place {
        // Their position is a few seconds old, so compare it with where I was then.
        // A stopped phone reports rarely; don't go back more than 10 seconds.
        let then = min(now, max(r.at, now.addingTimeInterval(-10)))
        guard let was = mine.position(at: then) else { return .together }
        let course = me.course ?? mine.course

        // On the road I drove: behind me. On the road they drove: I'm behind them.
        let onMine = mine.match(lat: r.lat, lng: r.lng, heading: r.heading).map { $0 - was.along }
        let onTheirs = trail.match(lat: was.lat, lng: was.lng, heading: course).map { trail.along - $0 }
        let straight = Geo.metres(was.lat, was.lng, r.lat, r.lng)
        if straight < Self.togetherM { return .together }
        if let signed = [onMine, onTheirs].compactMap({ $0 }).min(by: { abs($0) < abs($1) }) {
            // The road can't be shorter than the straight line.
            let m = max(abs(signed), straight)
            return signed < 0 ? .behind(m) : .ahead(m)
        }
        // No shared road yet (just set off): use the direction we're both facing.
        if straight < Self.droppedM, let c = course, let h = r.heading ?? trail.course, Geo.angle(c, h) <= 45 {
            let off = Geo.angle(c, Geo.bearing(was.lat, was.lng, r.lat, r.lng))
            if off <= 60 { return .ahead(straight) }
            if off >= 120 { return .behind(straight) }
        }
        return .away(straight)
    }

    /// One sentence for everything that changed this round.
    static func spoken(_ alerts: [Alert]) -> String? {
        guard !alerts.isEmpty else { return nil }
        let dropped = alerts.compactMap { a -> (String, Double)? in
            if case .droppedBack(let n, let m) = a { return (n, m) } else { return nil }
        }
        var parts: [String] = []
        if dropped.count == 1 {
            parts.append("\(spokenName(dropped[0].0)) dropped back, about \(RouteProgress.spokenDistance(dropped[0].1)) behind you")
        } else if dropped.count > 1 {
            parts.append("\(dropped.map { spokenName($0.0) }.formatted(.list(type: .and))) dropped back")
        }
        for case .stopped(let n, let p) in alerts {
            let s = "\(spokenName(n)) stopped"
            switch p {
            case .together: parts.append(s)
            case .ahead(let m): parts.append("\(s), about \(RouteProgress.spokenDistance(m)) ahead")
            case .behind(let m): parts.append("\(s), about \(RouteProgress.spokenDistance(m)) behind you")
            case .away(let m): parts.append("\(s), about \(RouteProgress.spokenDistance(m)) away")
            }
        }
        return parts.joined(separator: ". ") + "."
    }

    /// Handles read badly aloud with their underscores.
    static func spokenName(_ handle: String) -> String {
        handle.replacingOccurrences(of: "_", with: " ").trimmingCharacters(in: .whitespaces)
    }

    /// A parked phone stops getting GPS updates (they come every 10 m), so the
    /// last spot is sent again every 20 s and friends keep seeing you. Not when
    /// the last fix was at road speed: then GPS is lost (a tunnel), and
    /// repeating it would look like you stopped.
    static func shouldSend(moved: Double?, sinceSent: TimeInterval, fixAge: TimeInterval, fixSpeed: Double) -> Bool {
        guard let moved else { return true }
        if moved > 5 { return true }
        return sinceSent > 20 && (fixAge < 10 || fixSpeed < 8)
    }
}
