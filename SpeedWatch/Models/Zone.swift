import CoreLocation
import MapKit

extension Camera {
    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: lat, longitude: lng)
    }

    /// The trimmed enforcement line as coordinates, skipping malformed points.
    var lineCoordinates: [CLLocationCoordinate2D] {
        line.compactMap { $0.count >= 2 ? CLLocationCoordinate2D(latitude: $0[0], longitude: $0[1]) : nil }
    }

    var polyline: MKPolyline {
        let coords = lineCoordinates
        return MKPolyline(coordinates: coords, count: coords.count)
    }

    var boundingRect: MKMapRect { polyline.boundingMapRect }

    /// San Jose tickets at 11 mph or more over the posted limit.
    var enforcedMph: Int? { speedLimitMph.map { $0 + 11 } }

    /// Fine in dollars for a measured speed, or nil when no ticket applies
    /// (or the limit is unknown and the speed is under 100 mph).
    /// Tiers: +11–15 → $50, +16–25 → $100, +26 or more → $200, 100+ mph → $500.
    func fine(for mph: Double) -> Int? {
        if mph >= 100 { return 500 }
        guard let limit = speedLimitMph else { return nil }
        let over = mph - Double(limit)
        if over >= 26 { return 200 }
        if over >= 16 { return 100 }
        if over >= 11 { return 50 }
        return nil
    }

    /// Reserved for future camera status data.
    var isActive: Bool { true }

    /// Shortest distance in metres from `point` to this camera's line,
    /// using a local equirectangular projection centred on `point`
    /// (accurate to well under a metre at zone scale).
    func distance(from point: CLLocationCoordinate2D) -> CLLocationDistance {
        let proj = LocalProjection(origin: point)
        let pts = lineCoordinates.map(proj.meters)
        guard pts.count >= 2 else { return proj.meters(coordinate).length }
        var best = Double.infinity
        for i in 0..<(pts.count - 1) {
            best = min(best, LocalProjection.distanceFromOrigin(toSegment: pts[i], pts[i + 1]))
        }
        return best
    }
}

/// Flat x/y metres around an origin coordinate.
struct LocalProjection {
    static let earthRadius = 6_378_137.0
    let origin: CLLocationCoordinate2D

    func meters(_ c: CLLocationCoordinate2D) -> SIMD2<Double> {
        let r = Self.earthRadius
        let x = (c.longitude - origin.longitude) * .pi / 180 * r * cos(origin.latitude * .pi / 180)
        let y = (c.latitude - origin.latitude) * .pi / 180 * r
        return SIMD2(x, y)
    }

    /// Distance from (0,0) to segment a–b.
    static func distanceFromOrigin(toSegment a: SIMD2<Double>, _ b: SIMD2<Double>) -> Double {
        let d = b - a
        let l2 = (d * d).sum()
        let t = l2 == 0 ? 0 : max(0, min(1, -(a * d).sum() / l2))
        return (a + t * d).length
    }
}

extension SIMD2 where Scalar == Double {
    var length: Double { (self * self).sum().squareRoot() }
}
