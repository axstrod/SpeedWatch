import Foundation

/// Pure alert decision logic. No CoreLocation: inputs are plain values so the
/// rules can be unit-tested without a device.
struct AlertEngine {
    static let enterM: Double = 250
    static let exitM: Double = 400
    static let headingTolerance: Double = 45
    static let minGap: TimeInterval = 20
    static let mpsToMph = 2.23694

    /// One GPS sample. `course` is degrees true, negative when unknown/stationary.
    /// `speed` is metres per second, negative when unknown.
    struct Fix: Equatable {
        var lat: Double
        var lng: Double
        var course: Double
        var speed: Double
        var speedMph: Double { max(0, speed) * AlertEngine.mpsToMph }
    }

    enum Arm { case armed, fired }

    /// Held by the caller; reset on every trip start. Keyed per camera *zone*
    /// (one per direction), so a U-turn re-arms the opposite direction.
    struct State {
        var arm: [String: Arm] = [:]
        var lastFire = Date.distantPast
    }

    enum Event: Equatable {
        case approach(Camera, Zone)
        case overLimit(Camera, Zone, Double)

        var camera: Camera {
            switch self { case .approach(let c, _), .overLimit(let c, _, _): c }
        }
    }

    static func key(_ cam: Camera, _ index: Int) -> String { "\(cam.id)#\(index)" }

    // MARK: Geometry (local equirectangular metres around the fix)

    static func meters(lat: Double, lng: Double, to line: [[Double]]) -> Double {
        let r = 6_378_137.0, rad = Double.pi / 180, k = cos(lat * rad)
        func m(_ p: [Double]) -> (Double, Double) {
            ((p[1] - lng) * rad * r * k, (p[0] - lat) * rad * r)
        }
        let pts = line.filter { $0.count >= 2 }
        guard pts.count >= 2 else {
            guard let one = pts.first else { return .infinity }
            let (x, y) = m(one); return hypot(x, y)
        }
        var best = Double.infinity
        for (a, b) in zip(pts, pts.dropFirst()) {
            let (ax, ay) = m(a), (bx, by) = m(b)
            let dx = bx - ax, dy = by - ay
            let l2 = dx * dx + dy * dy
            let t = l2 == 0 ? 0 : max(0, min(1, (-ax * dx - ay * dy) / l2))
            best = min(best, hypot(ax + t * dx, ay + t * dy))
        }
        return best
    }

    static func headingMatches(_ course: Double, _ allowed: [Double]) -> Bool {
        guard course >= 0 else { return true }        // stationary/unknown: don't filter
        return allowed.contains { h in
            let d = abs(course - h).truncatingRemainder(dividingBy: 360)
            return min(d, 360 - d) <= headingTolerance
        }
    }

    // MARK: Decision

    /// The zone direction to match against: the road's measured bearing, which
    /// is more reliable than the city's EB/NB label on diagonal roads.
    static func direction(of zone: Zone) -> Double { zone.bearing }

    static func evaluate(fix: Fix, near cameras: [Camera],
                         state: inout State, now: Date = .now) -> Event? {
        var result: Event?
        for cam in cameras {
            for (i, zone) in cam.zones.enumerated() where zone.line.count >= 2 {
                let k = key(cam, i)
                let d = meters(lat: fix.lat, lng: fix.lng, to: zone.line)
                if d > exitM { state.arm[k] = .armed; continue }
                guard result == nil,
                      state.arm[k] != .fired, d <= enterM,
                      headingMatches(fix.course, [direction(of: zone)]) else { continue }
                guard now.timeIntervalSince(state.lastFire) >= minGap else { continue }
                state.arm[k] = .fired
                if fix.course < 0 {
                    // Direction unknown (stopped): one alert covers every direction
                    // of this camera, so a parked car isn't warned twice.
                    for j in cam.zones.indices { state.arm[key(cam, j)] = .fired }
                }
                state.lastFire = now
                if let limit = cam.limit(in: zone), fix.speedMph > Double(limit + 11) {
                    result = .overLimit(cam, zone, fix.speedMph)
                } else {
                    // A missing limit never suppresses the alert.
                    result = .approach(cam, zone)
                }
            }
        }
        return result
    }

    /// Nearest zone ahead (within the exit band, heading-matched) for the speed banner.
    static func nearestZone(fix: Fix, near cameras: [Camera]) -> (Camera, Zone, Double)? {
        var best: (Camera, Zone, Double)?
        for cam in cameras {
            for zone in cam.zones where zone.line.count >= 2 {
                guard headingMatches(fix.course, [direction(of: zone)]) else { continue }
                let d = meters(lat: fix.lat, lng: fix.lng, to: zone.line)
                if d <= exitM, d < (best?.2 ?? .infinity) { best = (cam, zone, d) }
            }
        }
        return best
    }
}
