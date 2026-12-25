import Foundation

/// Finds the mountain and backroad parts of any recorded drive, from GPS alone,
/// so the cornering coach works on every road: no route, no road list and no
/// signal needed. Pure, so it is unit-tested.
///
/// Corners come from how fast the car's heading changes per metre driven.
/// Town driving is left out: turns at intersections are dropped, and what's
/// left only counts where corners come close together for half a mile or more.
enum BackroadFinder {
    struct Fix: Equatable {
        var lat, lng: Double
        var speed: Double            // m/s
        var course: Double           // degrees clockwise from north, negative: unknown
        var time: Double             // seconds
    }

    /// One winding part of a drive, ready for `CornerCoach.analyze`.
    struct Stretch {
        var cues: [RunCue]
        /// [[metres, m/s, seconds]], the shape CornerCoach reads.
        var trace: [[Double]]
        var startTime: Double
        var lengthM: Double
    }

    // Tunables (metres, degrees, m/s)
    static let step = 10.0
    static let halfWindow = 2                 // samples each side: a 40 m window
    static let cornerRadius = 200.0
    static let minTurnDeg = 20.0
    static let maxCornerGap = 1000.0          // a longer gap ends the winding part
    static let minCorners = 5
    static let minStretchM = 800.0
    static let minAverageMps = 6.7            // 15 mph: leaves out car parks
    static let maxFixGap = 200.0              // GPS dropped out: start a new piece
    static let minFixSpacing = 4.0            // jitter while stopped
    static let maxPlausibleMps = 85.0

    static func stretches(in fixes: [Fix]) -> [Stretch] {
        pieces(fixes).flatMap(stretches(inPiece:))
    }

    // MARK: Pieces

    struct Sample { var fix: Fix; var along: Double }

    /// Drops jitter and jumps, and splits where the GPS dropped out.
    static func pieces(_ fixes: [Fix]) -> [[Sample]] {
        var out: [[Sample]] = []
        var cur: [Sample] = []
        for f in fixes where f.speed >= 0 {
            guard let last = cur.last else { cur = [Sample(fix: f, along: 0)]; continue }
            let d = TripRecorder.metres(last.fix.lat, last.fix.lng, f.lat, f.lng)
            let dt = f.time - last.fix.time
            guard dt > 0, d >= minFixSpacing else { continue }
            if d > maxFixGap {
                out.append(cur)
                cur = [Sample(fix: f, along: 0)]
            } else if d / dt <= maxPlausibleMps {
                cur.append(Sample(fix: f, along: last.along + d))
            }
        }
        out.append(cur)
        return out.filter { ($0.last?.along ?? 0) >= minStretchM }
    }

    // MARK: Corners

    struct Bend {
        var along: Double
        var startM: Double
        var endM: Double
        var right: Bool
        var radiusM: Double
        var turnDeg: Double
        var tightening: Bool
        var point: [Double]
        /// A right-angle turn on a small radius, like a street corner.
        var isSquare: Bool { (70...110).contains(turnDeg) && radiusM < 40 }
    }

    /// Unwrapped heading (degrees) at each fix.
    private static func headings(_ s: [Sample]) -> [Double] {
        var out: [Double] = []
        for i in s.indices {
            let raw: Double
            if s[i].fix.course >= 0, s[i].fix.speed > 3 {
                raw = s[i].fix.course
            } else {
                let a = s[max(0, i - 1)].fix, b = s[min(s.count - 1, i + 1)].fix
                let kx = cos(a.lat * .pi / 180)
                raw = atan2((b.lng - a.lng) * kx, b.lat - a.lat) * 180 / .pi
            }
            guard let prev = out.last else { out.append(raw); continue }
            var d = (raw - prev).truncatingRemainder(dividingBy: 360)
            if d > 180 { d -= 360 }
            if d < -180 { d += 360 }
            out.append(prev + d)
        }
        return out
    }

    static func bends(_ s: [Sample]) -> [Bend] {
        guard s.count > 4, let total = s.last?.along else { return [] }
        let head = headings(s)
        // Heading and position every 10 m along the drive.
        var h: [Double] = [], pts: [[Double]] = []
        var j = 0
        for i in 0...Int(total / step) {
            let a = Double(i) * step
            while j < s.count - 2, s[j + 1].along < a { j += 1 }
            let span = s[j + 1].along - s[j].along
            let t = span > 0 ? min(1, max(0, (a - s[j].along) / span)) : 0
            h.append(head[j] + (head[j + 1] - head[j]) * t)
            pts.append([s[j].fix.lat + (s[j + 1].fix.lat - s[j].fix.lat) * t,
                        s[j].fix.lng + (s[j + 1].fix.lng - s[j].fix.lng) * t])
        }
        let w = halfWindow
        guard h.count > 2 * w + 2 else { return [] }
        var k = Array(repeating: 0.0, count: h.count)       // 1/m, positive = right
        for i in w..<(h.count - w) {
            k[i] = (h[i + w] - h[i - w]) * .pi / 180 / (Double(2 * w) * step)
        }
        let threshold = 1 / cornerRadius
        var out: [Bend] = []
        var i = 0
        while i < k.count {
            guard abs(k[i]) >= threshold else { i += 1; continue }
            let sign = k[i] > 0 ? 1.0 : -1.0
            var e = i
            while e + 1 < k.count, k[e + 1] * sign >= threshold { e += 1 }
            let run = k[i...e].map(abs)
            let turn = run.reduce(0, +) * step * 180 / .pi
            if turn >= minTurnDeg {
                let third = max(1, run.count / 3)
                let early = run.prefix(third).reduce(0, +), late = run.suffix(third).reduce(0, +)
                let mid = (i + e) / 2
                out.append(Bend(along: Double(mid) * step, startM: Double(i) * step, endM: Double(e) * step,
                                right: sign > 0, radiusM: 1 / (run.max() ?? threshold), turnDeg: turn,
                                tightening: run.count >= 3 && late > early * 1.4, point: pts[mid]))
            }
            i = e + 1
        }
        return out
    }

    /// Turned at a stop sign or a light: slow, tight and near a right angle, or
    /// the car stopped there.
    private static func isIntersection(_ b: Bend, _ s: [Sample]) -> Bool {
        var slowest = Double.infinity
        for i in s.indices.dropFirst() where s[i].along >= b.startM - 40 && s[i].along <= b.endM + 10 {
            let dt = s[i].fix.time - s[i - 1].fix.time
            slowest = min(slowest, s[i].fix.speed, (s[i].along - s[i - 1].along) / dt)
        }
        if slowest < 2 { return true }
        return b.isSquare && b.radiusM < 20 && slowest < 6
    }

    // MARK: Stretches

    private static func stretches(inPiece s: [Sample]) -> [Stretch] {
        let kept = Self.bends(s).filter { !isIntersection($0, s) }
        var groups: [[Bend]] = []
        for b in kept {
            if let last = groups.last?.last, b.along - last.along <= maxCornerGap {
                groups[groups.count - 1].append(b)
            } else {
                groups.append([b])
            }
        }
        return groups.compactMap { stretch($0, s) }
    }

    private static func stretch(_ g: [Bend], _ s: [Sample]) -> Stretch? {
        guard g.count >= minCorners, let a = g.first, let b = g.last else { return nil }
        let from = max(0, a.startM - 150), to = min(s.last?.along ?? 0, b.endM + 150)
        let part = s.filter { $0.along >= from && $0.along <= to }
        guard to - from >= minStretchM, let first = part.first, let last = part.last else { return nil }
        // A city grid can have turns close together too, but they're right angles.
        guard g.filter(\.isSquare).count * 2 <= g.count else { return nil }
        let seconds = last.fix.time - first.fix.time
        guard seconds > 0, (last.along - first.along) / seconds >= minAverageMps else { return nil }
        let cues = g.map { b in
            RunCue(along: b.along,
                   kind: .corner(direction: b.right ? .right : .left, grade: Corner.grade(forRadius: b.radiusM),
                                 tightening: b.tightening, long: b.endM - b.startM > 120),
                   point: b.point)
        }
        return Stretch(cues: cues, trace: part.map { [$0.along, $0.fix.speed, $0.fix.time] },
                       startTime: first.fix.time, lengthM: to - from)
    }
}
