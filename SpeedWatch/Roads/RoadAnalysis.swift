import CoreLocation
import Foundation
import simd

/// A numbered corner with a pace-note grade: 1 = hairpin … 6 = flat-out kink.
struct Corner: Hashable, Identifiable {
    enum Direction: String, Hashable { case left, right }
    var index: Int            // 1-based, in travel direction
    var direction: Direction
    var grade: Int            // 1…6
    var minRadiusM: Double
    var startM: Double        // distance from road start
    var lengthM: Double
    var tightening: Bool
    var headingChangeDeg: Double
    var coordinate: CLLocationCoordinate2D
    var id: Int { index }

    /// "long left 4", "right 2 tightening"
    var callout: String {
        var parts: [String] = []
        if lengthM > 120 { parts.append("long") }
        parts.append(direction.rawValue)
        parts.append(grade == 1 ? "hairpin" : "\(grade)")
        if tightening { parts.append("tightening") }
        return parts.joined(separator: " ")
    }

    static func == (a: Corner, b: Corner) -> Bool { a.index == b.index && a.startM == b.startM }
    func hash(into h: inout Hasher) { h.combine(index); h.combine(startM) }

    /// Radius bands for grades (metres). Tunable.
    static func grade(forRadius r: Double) -> Int {
        switch r {
        case ..<15: 1
        case ..<30: 2
        case ..<50: 3
        case ..<80: 4
        case ..<130: 5
        default: 6
        }
    }
}

/// Finds corners in a polyline. Pure and deterministic, so it is unit-tested.
enum CornerFinder {
    /// Resampling step and curvature window (metres). Tunable.
    static let step = 10.0
    static let window = 2                 // points each side → 40 m chord
    static let cornerRadius = 200.0       // tighter than this counts as cornering
    static let minTurnDeg = 20.0          // ignore wiggles smaller than this

    /// Local flat projection (metres) around the first point.
    static func project(_ coords: [CLLocationCoordinate2D]) -> [SIMD2<Double>] {
        guard let o = coords.first else { return [] }
        let kx = 111_320.0 * cos(o.latitude * .pi / 180), ky = 110_540.0
        return coords.map { SIMD2(($0.longitude - o.longitude) * kx, ($0.latitude - o.latitude) * ky) }
    }

    /// Points every `step` metres along the line.
    /// Polyline length in metres.
    static func length(_ coords: [CLLocationCoordinate2D]) -> Double {
        let p = project(coords)
        var len = 0.0
        for i in 1..<max(1, p.count) { len += simd_length(p[i] - p[i - 1]) }
        return len
    }

    static func resample(_ pts: [SIMD2<Double>], step: Double) -> [SIMD2<Double>] {
        guard pts.count > 1 else { return pts }
        var out = [pts[0]]
        var carry = 0.0
        for i in 1..<pts.count {
            let a = pts[i - 1], b = pts[i]
            let seg = simd_length(b - a)
            guard seg > 0 else { continue }
            var d = step - carry
            while d <= seg {
                out.append(a + (b - a) * (d / seg))
                d += step
            }
            carry = seg - (d - step)
        }
        if let last = pts.last, simd_length(last - out.last!) > step * 0.3 { out.append(last) }
        return out
    }

    /// Signed curvature (1/m, + = left) at each resampled point.
    static func curvature(_ p: [SIMD2<Double>]) -> [Double] {
        let n = p.count, w = window
        guard n > 2 * w else { return Array(repeating: 0, count: n) }
        var k = Array(repeating: 0.0, count: n)
        for i in w..<(n - w) {
            let a = p[i - w], b = p[i], c = p[i + w]
            let ab = b - a, bc = c - b
            let cross = ab.x * bc.y - ab.y * bc.x
            let la = simd_length(ab), lb = simd_length(bc), lc = simd_length(c - a)
            guard la > 0, lb > 0, lc > 0 else { continue }
            k[i] = 2 * cross / (la * lb * lc)          // Menger curvature
        }
        return k
    }

    static func corners(in coords: [CLLocationCoordinate2D]) -> [Corner] {
        let p = resample(project(coords), step: step)
        guard p.count > 2 * window + 2 else { return [] }
        let k = curvature(p)
        let threshold = 1 / cornerRadius
        var result: [Corner] = []
        var i = 0
        while i < k.count {
            guard abs(k[i]) >= threshold else { i += 1; continue }
            let sign = k[i] > 0 ? 1.0 : -1.0
            var j = i
            while j + 1 < k.count, k[j + 1] * sign >= threshold { j += 1 }
            let run = Array(k[i...j]).map(abs)
            let turn = Self.turnDegrees(p, from: i, to: j)
            if turn >= minTurnDeg {
                let minR = 1 / (run.max() ?? threshold)
                let third = max(1, run.count / 3)
                let early = run.prefix(third).reduce(0, +) / Double(third)
                let late = run.suffix(third).reduce(0, +) / Double(third)
                let tighten = run.count >= 3 && late > early * 1.4
                let mid = (i + j) / 2
                let o = coords[0]
                let kx = 111_320.0 * cos(o.latitude * .pi / 180), ky = 110_540.0
                let c = CLLocationCoordinate2D(latitude: o.latitude + p[mid].y / ky,
                                               longitude: o.longitude + p[mid].x / kx)
                result.append(Corner(index: result.count + 1,
                                     direction: sign > 0 ? .left : .right,
                                     grade: Corner.grade(forRadius: minR),
                                     minRadiusM: minR,
                                     startM: Double(i) * step,
                                     lengthM: Double(j - i + 1) * step,
                                     tightening: tighten,
                                     headingChangeDeg: turn,
                                     coordinate: c))
            }
            i = j + 1
        }
        return result
    }

    /// Heading change between two resampled indices, degrees.
    static func turnDegrees(_ p: [SIMD2<Double>], from i: Int, to j: Int) -> Double {
        let a0 = max(0, i - 1), a1 = min(p.count - 1, i + 1)
        let b0 = max(0, j - 1), b1 = min(p.count - 1, j + 1)
        let h1 = atan2(p[a1].y - p[a0].y, p[a1].x - p[a0].x)
        let h2 = atan2(p[b1].y - p[b0].y, p[b1].x - p[b0].x)
        var d = (h2 - h1) * 180 / .pi
        while d > 180 { d -= 360 }
        while d < -180 { d += 360 }
        return abs(d)
    }
}

/// Numbers that describe a road's shape.
struct RoadMetrics: Hashable {
    var lengthM: Double
    var cornerCount: Int
    var cornersPerMile: Double
    var minRadiusM: Double?
    var medianRadiusM: Double?
    var tightShare: Double          // corners graded 1–2
    var elevationGainM: Double?
    var elevationLossM: Double?
    var maxElevationM: Double?

    init(coordinates: [CLLocationCoordinate2D], elevations: [Double], corners: [Corner]) {
        let p = CornerFinder.project(coordinates)
        var len = 0.0
        for i in 1..<max(1, p.count) { len += simd_length(p[i] - p[i - 1]) }
        lengthM = len
        cornerCount = corners.count
        let miles = len / 1609.344
        cornersPerMile = miles > 0 ? Double(corners.count) / miles : 0
        let radii = corners.map(\.minRadiusM).sorted()
        minRadiusM = radii.first
        medianRadiusM = radii.isEmpty ? nil : radii[radii.count / 2]
        tightShare = corners.isEmpty ? 0 : Double(corners.filter { $0.grade <= 2 }.count) / Double(corners.count)
        if elevations.count > 1 {
            var up = 0.0, down = 0.0
            for i in 1..<elevations.count {
                let d = elevations[i] - elevations[i - 1]
                if d > 0 { up += d } else { down -= d }
            }
            elevationGainM = up; elevationLossM = down; maxElevationM = elevations.max()
        }
    }
}

/// Douglas–Peucker simplification in metres, to keep stored geometry small.
enum LineSimplifier {
    static func simplify(_ coords: [CLLocationCoordinate2D], toleranceM: Double) -> [CLLocationCoordinate2D] {
        guard coords.count > 2 else { return coords }
        let p = CornerFinder.project(coords)
        var keep = Array(repeating: false, count: p.count)
        keep[0] = true; keep[p.count - 1] = true
        var stack = [(0, p.count - 1)]
        while let (a, b) = stack.popLast() {
            guard b > a + 1 else { continue }
            let ab = p[b] - p[a], len = simd_length(ab)
            var best = -1.0, idx = a
            for i in (a + 1)..<b {
                let ap = p[i] - p[a]
                let d = len > 0 ? abs(ab.x * ap.y - ab.y * ap.x) / len : simd_length(ap)
                if d > best { best = d; idx = i }
            }
            if best > toleranceM {
                keep[idx] = true
                stack.append((a, idx)); stack.append((idx, b))
            }
        }
        return zip(coords, keep).filter(\.1).map(\.0)
    }

    /// Evenly spaced samples (by distance), for elevation lookups.
    static func sample(_ coords: [CLLocationCoordinate2D], count: Int) -> [CLLocationCoordinate2D] {
        guard coords.count > 1, count > 1 else { return coords }
        let p = CornerFinder.project(coords)
        var cum = [0.0]
        for i in 1..<p.count { cum.append(cum[i - 1] + simd_length(p[i] - p[i - 1])) }
        let total = cum.last!
        var out: [CLLocationCoordinate2D] = []
        var j = 0
        for k in 0..<count {
            let target = total * Double(k) / Double(count - 1)
            while j < cum.count - 2 && cum[j + 1] < target { j += 1 }
            let span = cum[j + 1] - cum[j]
            let t = span > 0 ? (target - cum[j]) / span : 0
            let a = coords[j], b = coords[j + 1]
            out.append(.init(latitude: a.latitude + (b.latitude - a.latitude) * t,
                             longitude: a.longitude + (b.longitude - a.longitude) * t))
        }
        return out
    }
}
