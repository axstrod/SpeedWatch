import CoreLocation
import MapKit

extension Zone {
    /// The line as coordinates, skipping malformed points.
    var coordinates: [CLLocationCoordinate2D] {
        line.compactMap { $0.count >= 2 ? CLLocationCoordinate2D(latitude: $0[0], longitude: $0[1]) : nil }
    }

    var isValid: Bool { coordinates.count >= 2 }

    var polyline: MKPolyline {
        let coords = coordinates
        return MKPolyline(coordinates: coords, count: coords.count)
    }

    /// Shortest distance in metres from `point` to this zone's line,
    /// using a local equirectangular projection centred on `point`
    /// (accurate to well under a metre at zone scale).
    func distance(from point: CLLocationCoordinate2D) -> CLLocationDistance {
        let proj = LocalProjection(origin: point)
        let pts = coordinates.map(proj.meters)
        guard pts.count >= 2 else { return pts.first?.length ?? .infinity }
        var best = Double.infinity
        for i in 0..<(pts.count - 1) {
            best = min(best, LocalProjection.distanceFromOrigin(toSegment: pts[i], pts[i + 1]))
        }
        return best
    }
}

extension Camera {
    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: lat, longitude: lng)
    }

    var validZones: [Zone] { zones.filter(\.isValid) }

    /// All zone lines as one multi-polyline, for drawing and hit-testing.
    var polyline: MKMultiPolyline { MKMultiPolyline(validZones.map(\.polyline)) }

    var boundingRect: MKMapRect {
        validZones.isEmpty
            ? MKMapRect(origin: MKMapPoint(coordinate), size: MKMapSize(width: 0, height: 0))
            : polyline.boundingMapRect
    }

    /// San Jose tickets at 11 mph or more over the posted limit.
    var enforcedMph: Int? { speedLimitMph.map { $0 + 11 } }

    /// Fine in dollars at the camera-level limit. See `Camera.fine(for:limit:)`.
    func fine(for mph: Double) -> Int? { Self.fine(for: mph, limit: speedLimitMph) }

    /// The limit that applies to one direction: the zone's own limit,
    /// falling back to the camera's.
    func limit(in zone: Zone) -> Int? { zone.speedLimitMph ?? speedLimitMph }

    func enforcedMph(in zone: Zone) -> Int? { limit(in: zone).map { $0 + 11 } }

    func fine(for mph: Double, in zone: Zone) -> Int? { Self.fine(for: mph, limit: limit(in: zone)) }

    /// Fine in dollars for a measured speed, or nil when no ticket applies
    /// (or the limit is unknown and the speed is under 100 mph).
    /// Tiers: +11–15 → $50, +16–25 → $100, +26 or more → $200, 100+ mph → $500.
    static func fine(for mph: Double, limit: Int?) -> Int? {
        if mph >= 100 { return 500 }
        guard let limit else { return nil }
        let over = mph - Double(limit)
        if over >= 26 { return 200 }
        if over >= 16 { return 100 }
        if over >= 11 { return 50 }
        return nil
    }

    /// Reserved for future camera status data.
    var isActive: Bool { true }

    /// Shortest distance in metres from `point` to any of this camera's zones.
    func distance(from point: CLLocationCoordinate2D) -> CLLocationDistance {
        validZones.map { $0.distance(from: point) }.min() ?? .infinity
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
