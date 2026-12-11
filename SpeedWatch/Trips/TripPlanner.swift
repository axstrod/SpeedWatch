import CoreLocation
import MapKit
import Observation

/// Routes a trip leg by leg, suggests twisty detours and finds gas and food
/// along the way. One per open trip; the plan itself lives in TripStore.
@MainActor
@Observable
final class TripPlanner {
    struct Leg: Identifiable {
        var id: Int { index }
        var index: Int
        var route: MKRoute?
        var error: String?
        var line: [CLLocationCoordinate2D] = []
        var miles: Double { (route?.distance ?? 0) / TripMath.metresPerMile }
    }

    struct Place: Identifiable, Hashable {
        var id: String { "\(name)|\(lat)|\(lng)" }
        var name: String
        var lat: Double
        var lng: Double
        var kind: TripStop.Kind
        /// Leg it belongs in, and roughly where along it.
        var leg: Int
        var atMile: Double
        var coordinate: CLLocationCoordinate2D { .init(latitude: lat, longitude: lng) }
    }

    private(set) var legs: [Leg] = []
    private(set) var isRouting = false
    private(set) var detours: [TripMath.Detour] = []
    private(set) var places: [Place] = []
    private(set) var isSearchingPlaces = false
    private(set) var placesNote: String?
    /// Detour radius in miles.
    var detourRadiusMi: Double = 25 { didSet { refreshDetours() } }
    /// Resolved coordinate of "My location" at routing time.
    private(set) var here: CLLocationCoordinate2D?

    @ObservationIgnored private var plan: TripPlan?
    @ObservationIgnored private var routedKey = ""

    var totalMiles: Double { legs.reduce(0) { $0 + $1.miles } }
    var totalTime: TimeInterval { legs.reduce(0) { $0 + ($1.route?.expectedTravelTime ?? 0) } }

    var scenicMiles: Double {
        guard let plan else { return 0 }
        return legs.filter { l in plan.stops.indices.contains(l.index + 1) && plan.stops[l.index + 1].kind == .scenicEnd }
            .reduce(0) { $0 + $1.miles }
    }

    func coordinate(of s: TripStop) -> CLLocationCoordinate2D? {
        s.kind == .here ? here : s.coordinate
    }

    /// Routes every leg (car), only when the stops changed.
    func route(_ plan: TripPlan, force: Bool = false) async {
        self.plan = plan
        let key = plan.stops.map { "\($0.id)" }.joined(separator: ",")
        guard force || key != routedKey else { return }
        routedKey = key
        isRouting = true
        defer { isRouting = false }
        places = []
        placesNote = nil
        if plan.stops.contains(where: { $0.kind == .here }) {
            here = await OneShotLocation().fix()?.coordinate ?? AppModel.shared.trip.location.fix?.coordinate
        }
        var out: [Leg] = []
        for i in 0..<max(0, plan.stops.count - 1) {
            guard let a = coordinate(of: plan.stops[i]), let b = coordinate(of: plan.stops[i + 1]) else {
                out.append(Leg(index: i, route: nil, error: "Waiting for your location"))
                continue
            }
            let req = MKDirections.Request()
            req.source = MKMapItem(placemark: MKPlacemark(coordinate: a))
            req.destination = MKMapItem(placemark: MKPlacemark(coordinate: b))
            req.transportType = .automobile
            req.requestsAlternateRoutes = false
            var leg = Leg(index: i, route: nil, error: nil)
            for attempt in 0..<3 {
                do {
                    leg.route = try await MKDirections(request: req).calculate().routes.first
                    leg.line = leg.route.map { NavigationModel.coordinates($0.polyline) } ?? []
                    leg.error = leg.route == nil ? "No driving route" : nil
                    break
                } catch {
                    leg.error = "Couldn't route this leg"
                    // Apple throttles bursts of directions requests; back off and retry.
                    try? await Task.sleep(nanoseconds: UInt64(attempt + 1) * 1_500_000_000)
                }
            }
            out.append(leg)
            legs = out
        }
        legs = out
        refreshDetours()
        #if DEBUG
        print("SpeedWatch TRIP ROUTED legs=\(out.count) miles=\(String(format: "%.1f", totalMiles)) detours=\(detours.count) errors=\(out.filter { $0.error != nil }.count)")
        fflush(stdout)
        #endif
    }

    private func refreshDetours() {
        guard let plan else { return }
        let roads = ScenicCatalog.all + ScenicCatalog.localRoads()
        detours = Array(TripMath.detours(roads: roads, legs: legs.map(\.line), stops: plan.stops,
                                         radius: detourRadiusMi * TripMath.metresPerMile).prefix(12))
    }

    /// Gas about every `gasEveryMi` miles and food about every 2½ hours,
    /// each searched near the route at that point. Carries miles across legs.
    func findStops(gasEveryMi: Double) async {
        isSearchingPlaces = true
        defer { isSearchingPlaces = false }
        var found: [Place] = []
        var carriedGas = 0.0, carriedTime = 0.0
        let foodEvery = 2.5 * 3600.0
        for leg in legs {
            guard let route = leg.route else { continue }
            let line = leg.line
            for (c, along) in TripMath.gasPoints(line: line, everyMi: gasEveryMi, carriedMi: carriedGas) {
                found += await search(.gas, near: c, leg: leg.index, atMile: along / TripMath.metresPerMile, line: line)
            }
            // Food: map time to distance with the leg's average speed.
            let mps = route.distance / max(route.expectedTravelTime, 1)
            let firstFood = max(foodEvery * 0.25, foodEvery - carriedTime) * mps
            for (c, along) in TripMath.samples(line, every: foodEvery * mps, first: firstFood) {
                found += await search(.food, near: c, leg: leg.index, atMile: along / TripMath.metresPerMile, line: line)
            }
            carriedGas = (carriedGas + leg.miles).truncatingRemainder(dividingBy: gasEveryMi)
            carriedTime = (carriedTime + route.expectedTravelTime).truncatingRemainder(dividingBy: foodEvery)
        }
        var seen = Set<String>()
        places = found.filter { seen.insert($0.id).inserted }
        placesNote = places.isEmpty
            ? (totalMiles < gasEveryMi * 0.6 ? "Short trip: no gas or meal stop needed." : "Nothing found near the route. Try again with a connection.")
            : nil
        #if DEBUG
        print("SpeedWatch TRIP STOPS gas=\(places.filter { $0.kind == .gas }.count) food=\(places.filter { $0.kind == .food }.count)")
        fflush(stdout)
        #endif
    }

    private func search(_ kind: TripStop.Kind, near c: CLLocationCoordinate2D, leg: Int, atMile: Double,
                        line: [CLLocationCoordinate2D]) async -> [Place] {
        let req = MKLocalSearch.Request()
        req.naturalLanguageQuery = kind == .gas ? "gas station" : "restaurant"
        req.pointOfInterestFilter = MKPointOfInterestFilter(including: kind == .gas ? [.gasStation] : [.restaurant, .cafe, .bakery])
        req.resultTypes = .pointOfInterest
        req.region = MKCoordinateRegion(center: c, latitudinalMeters: 16_000, longitudinalMeters: 16_000)
        guard let items = try? await MKLocalSearch(request: req).start().mapItems else { return [] }
        // Closest to the route first, within 3 miles of it.
        let scored = items.compactMap { item -> (MKMapItem, Double)? in
            let p = item.placemark.coordinate
            let d = HazardStore.distance(from: p, to: line)
            return d <= 3 * TripMath.metresPerMile ? (item, d) : nil
        }.sorted { $0.1 < $1.1 }
        return scored.prefix(3).map { item, _ in
            let p = item.placemark.coordinate
            return Place(name: item.name ?? (kind == .gas ? "Gas" : "Food"), lat: p.latitude, lng: p.longitude,
                         kind: kind, leg: leg, atMile: atMile)
        }
    }

    /// Statewide destination search, ranked for California.
    static func searchPlaces(_ text: String) async -> [MKMapItem] {
        if let c = CoordinateParser.parse(text) {
            let item = MKMapItem(placemark: MKPlacemark(coordinate: c))
            item.name = "Pin \(CoordinateParser.format(c))"
            return [item]
        }
        let req = MKLocalSearch.Request()
        req.naturalLanguageQuery = text
        req.region = californiaRegion
        return (try? await MKLocalSearch(request: req).start().mapItems) ?? []
    }

    static let californiaRegion = MKCoordinateRegion(center: .init(latitude: 37.2, longitude: -119.5),
                                                     latitudinalMeters: 1_150_000, longitudinalMeters: 900_000)
}
