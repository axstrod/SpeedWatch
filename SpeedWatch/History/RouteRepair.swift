import CoreLocation
import MapKit

/// After a drive is saved, any stretch where GPS dropped out (a straight line
/// across the map) is replaced with the road route between the two ends.
enum RouteRepair {
    /// Two saved points further apart than this means GPS was lost in between
    /// (points are normally about 30 m apart).
    static let gapMetres = 400.0
    static let maxGaps = 6

    /// Indexes i where path[i] → path[i+1] is a gap.
    static func gaps(in path: [[Double]]) -> [Int] {
        guard path.count >= 2 else { return [] }
        return (0..<(path.count - 1)).filter {
            TripRecorder.metres(path[$0][0], path[$0][1], path[$0 + 1][0], path[$0 + 1][1]) > gapMetres
        }
    }

    /// Splices `fill` (road coordinates from a to b) into the path after index i,
    /// with times spread evenly between the two ends.
    static func splice(_ path: [[Double]], after i: Int, fill: [CLLocationCoordinate2D]) -> [[Double]] {
        guard path.indices.contains(i + 1), fill.count > 2 else { return path }
        let t0 = path[i].count > 2 ? path[i][2] : nil
        let t1 = path[i + 1].count > 2 ? path[i + 1][2] : nil
        let inner = fill.dropFirst().dropLast()
        let n = Double(inner.count + 1)
        let mid: [[Double]] = inner.enumerated().map { k, c in
            if let t0, let t1 { return [c.latitude, c.longitude, t0 + (t1 - t0) * Double(k + 1) / n] }
            return [c.latitude, c.longitude]
        }
        return Array(path[...i]) + mid + Array(path[(i + 1)...])
    }

    static func lineLength(_ c: [CLLocationCoordinate2D]) -> Double {
        zip(c, c.dropFirst()).reduce(0) { $0 + TripRecorder.metres($1.0.latitude, $1.0.longitude, $1.1.latitude, $1.1.longitude) }
    }

    /// Repairs a trip's gaps using Apple's driving directions. Returns nil when nothing changed.
    static func repaired(_ t: TripRecord) async -> TripRecord? {
        guard t.kind == .car || t.kind == .motorcycle, t.repairedGaps == nil else { return nil }
        var path = t.path
        var fixed = 0
        var extraMetres = 0.0
        // Work from the end so earlier indexes stay valid.
        for i in gaps(in: path).suffix(maxGaps).reversed() {
            let a = CLLocationCoordinate2D(latitude: path[i][0], longitude: path[i][1])
            let b = CLLocationCoordinate2D(latitude: path[i + 1][0], longitude: path[i + 1][1])
            let req = MKDirections.Request()
            req.source = MKMapItem(placemark: MKPlacemark(coordinate: a))
            req.destination = MKMapItem(placemark: MKPlacemark(coordinate: b))
            req.transportType = .automobile
            guard let route = try? await MKDirections(request: req).calculate().routes.first else { continue }
            let poly = route.polyline
            var coords = [CLLocationCoordinate2D](repeating: .init(), count: poly.pointCount)
            poly.getCoordinates(&coords, range: NSRange(location: 0, length: poly.pointCount))
            let straight = TripRecorder.metres(a.latitude, a.longitude, b.latitude, b.longitude)
            // A road route far longer than the gap means the guess is wrong (e.g. a ferry); skip it.
            guard route.distance < straight * 3 else { continue }
            path = splice(path, after: i, fill: coords)
            extraMetres += max(0, route.distance - straight)
            fixed += 1
        }
        var out = t
        out.repairedGaps = fixed
        guard fixed > 0 else { return out }
        out.path = path
        out.miles += extraMetres / 1609.344
        return out
    }
}
