import CoreLocation
import MapKit
import Observation
import os

/// Destination search, route planning and turn-by-turn guidance on Apple Maps.
@MainActor
@Observable
final class NavigationModel: NSObject, MKLocalSearchCompleterDelegate {
    enum Phase: Equatable { case idle, searching, preview, navigating, arrived }

    private(set) var phase: Phase = .idle
    var query = "" { didSet { completer.queryFragment = query } }
    private(set) var suggestions: [MKLocalSearchCompletion] = []
    private(set) var destination: MKMapItem?
    private(set) var routes: [MKRoute] = []
    var selectedRoute = 0
    private(set) var isRouting = false
    private(set) var errorText: String?
    private(set) var progress: RouteProgress?
    private(set) var startedAt: Date?
    /// Car, bike, walk or transit. Changing it re-plans the current destination.
    var mode: TravelMode = TravelMode(rawValue: UserDefaults.standard.string(forKey: TravelMode.defaultsKey) ?? "") ?? .car {
        didSet {
            guard mode != oldValue else { return }
            UserDefaults.standard.set(mode.rawValue, forKey: TravelMode.defaultsKey)
            if phase == .preview, let d = destination { Task { await plan(to: d) } }
        }
    }
    /// Transit: Apple's trip time (no step-by-step route is available to apps).
    private(set) var transitETA: MKDirections.ETAResponse?

    var route: MKRoute? { routes.indices.contains(selectedRoute) ? routes[selectedRoute] : nil }

    @ObservationIgnored private let completer = MKLocalSearchCompleter()
    @ObservationIgnored private let trip: TripSession
    @ObservationIgnored private let log = Logger(subsystem: "SpeedWatch", category: "Nav")
    @ObservationIgnored private var rerouting = false
    @ObservationIgnored private var startedTrip = false

    init(trip: TripSession) {
        self.trip = trip
        super.init()
        completer.delegate = self
        completer.resultTypes = [.address, .pointOfInterest]
        completer.region = MKCoordinateRegion(center: .init(latitude: 37.3382, longitude: -121.8863),
                                              latitudinalMeters: 60_000, longitudinalMeters: 60_000)
        trip.onFix = { [weak self] l in
            MainActor.assumeIsolated { self?.handle(l) }
        }
    }

    // MARK: Search

    func beginSearch() {
        query = ""
        suggestions = []
        errorText = nil
        phase = .searching
        if let c = trip.location.fix?.coordinate {
            completer.region = MKCoordinateRegion(center: c, latitudinalMeters: 50_000, longitudinalMeters: 50_000)
        }
    }

    func cancel() {
        GhostSession.shared.stop()
        if startedTrip { trip.stop(); startedTrip = false }
        transitETA = nil
        phase = .idle
        destination = nil
        routes = []
        progress = nil
        query = ""
        suggestions = []
        errorText = nil
    }

    nonisolated func completerDidUpdateResults(_ c: MKLocalSearchCompleter) {
        let results = c.results
        Task { @MainActor in self.suggestions = Array(results.prefix(8)) }
    }

    nonisolated func completer(_ c: MKLocalSearchCompleter, didFailWithError error: Error) {
        Task { @MainActor in self.suggestions = [] }
    }

    func choose(_ completion: MKLocalSearchCompletion) async {
        await resolve(MKLocalSearch.Request(completion: completion))
    }

    /// Search the typed text directly (Return key).
    func submit() async {
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        if let c = CoordinateParser.parse(query) { await plan(to: c, name: "Pin \(CoordinateParser.format(c))"); return }
        let r = MKLocalSearch.Request()
        r.naturalLanguageQuery = query
        r.region = completer.region
        await resolve(r)
    }

    private func resolve(_ request: MKLocalSearch.Request) async {
        errorText = nil
        do {
            let response = try await MKLocalSearch(request: request).start()
            guard let item = response.mapItems.first else { errorText = "No results"; return }
            await plan(to: item)
        } catch {
            errorText = "Couldn't find that place. Check your connection and try again."
        }
    }

    // MARK: Routes

    /// Routes to a typed coordinate or a pin dropped on the map.
    func plan(to c: CLLocationCoordinate2D, name: String) async {
        let item = MKMapItem(placemark: MKPlacemark(coordinate: c))
        item.name = name
        await plan(to: item)
    }

    /// Directions with one retry: on a weak signal the first request often times out
    /// while the second one goes through.
    private static func directions(_ req: MKDirections.Request) async throws -> MKDirections.Response {
        do {
            return try await MKDirections(request: req).calculate()
        } catch {
            let ns = error as NSError
            let transient = ns.domain == NSURLErrorDomain
                || (ns.domain == MKErrorDomain && ns.code == Int(MKError.serverFailure.rawValue))
            guard transient else { throw error }
            print("SpeedWatch NAV RETRY after \(ns.domain) \(ns.code)"); fflush(stdout)
            try? await Task.sleep(for: .seconds(2))
            return try await MKDirections(request: req).calculate()
        }
    }

    func plan(to item: MKMapItem) async {
        destination = item
        isRouting = true
        defer { isRouting = false }
        let req = MKDirections.Request()
        req.source = trip.location.fix.map { MKMapItem(placemark: MKPlacemark(coordinate: $0.coordinate)) }
            ?? .forCurrentLocation()
        req.destination = item
        req.transportType = mode.transportType
        req.requestsAlternateRoutes = mode != .transit
        transitETA = nil
        errorText = nil
        if mode == .transit {
            routes = []
            do {
                transitETA = try await MKDirections(request: req).calculateETA()
            } catch {
                print("SpeedWatch NAV TRANSIT ETA ERROR \(error)"); fflush(stdout)
            }
            phase = .preview    // the card offers Apple Maps either way
            return
        }
        do {
            let response = try await Self.directions(req)
            routes = response.routes
            selectedRoute = 0
            if mode == .car || mode == .bike {
                GhostSession.shared.prepare(from: trip.location.fix?.coordinate, to: item.placemark.coordinate)
            }
            phase = routes.isEmpty && mode == .car ? .searching : .preview
            if routes.isEmpty { errorText = mode.noRoute }
        } catch {
            print("SpeedWatch NAV ERROR \(error)"); fflush(stdout)
            routes = []
            // Keep the card up for bike/walk so the mode can be switched back.
            errorText = mode == .car ? "Couldn't get directions. Check your connection and location, then try again." : mode.noRoute
            phase = mode == .car ? .searching : .preview
        }
    }

    // MARK: Guidance

    func start() {
        guard let route else { return }
        progress = Self.progress(for: route)
        startedAt = Date()
        phase = .navigating
        DriveLiveActivity.shared.title = destination?.name.map { "To \($0)" } ?? "Navigating"
        DriveLiveActivity.shared.next = progress?.nextManeuver?.instruction
        if !trip.isActive {                    // camera alerts run alongside guidance
            trip.travelMode = mode
            trip.start()
            startedTrip = trip.isActive
        }
        if let text = progress?.openingAnnouncement() { say(text) }
        GhostSession.shared.start(overLimitCount: trip.overLimitCount)
        #if DEBUG
        printRoute(route)
        #endif
    }

    func end() { cancel() }

    /// Hands the destination to Apple Maps in the current mode (transit steps live there).
    func openInAppleMaps() {
        guard let d = destination else { return }
        d.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: mode.appleMapsMode])
    }

    private func handle(_ l: CLLocation) {
        guard phase == .navigating, var p = progress else { return }
        let events = p.update(.init(lat: l.coordinate.latitude, lng: l.coordinate.longitude))
        progress = p
        GhostSession.shared.update(l, overLimitCount: trip.overLimitCount)
        DriveLiveActivity.shared.next = p.nextManeuver?.instruction
        for e in events {
            switch e {
            case .speak(let text): say(text)
            case .arrived:
                DriveLiveActivity.shared.next = "Arrived"
                say("You have arrived" + (destination?.name.map { " at \($0)" } ?? ""))
                phase = .arrived
                GhostSession.shared.stop()
                print("SpeedWatch NAV ARRIVED"); fflush(stdout)
            case .reroute:
                Task { await reroute() }
            }
        }
    }

    private func reroute() async {
        guard !rerouting, let destination else { return }
        rerouting = true
        defer { rerouting = false }
        say("Rerouting")
        print("SpeedWatch NAV REROUTE"); fflush(stdout)
        await plan(to: destination)
        if route != nil { phase = .navigating; progress = route.map(Self.progress(for:)) }
    }

    private func say(_ text: String) {
        print("SpeedWatch NAV SPEAK \(text)"); fflush(stdout)
        trip.speak(text)
    }

    // MARK: Read-outs for the UI

    var remainingTime: TimeInterval? {
        guard let route, let p = progress, p.total > 0 else { return nil }
        return route.expectedTravelTime * p.remaining / p.total
    }

    static func progress(for route: MKRoute) -> RouteProgress {
        let pts = coordinates(route.polyline).map { [$0.latitude, $0.longitude] }
        let probe = RouteProgress(points: pts, maneuvers: [])
        var maneuvers: [RouteProgress.Maneuver] = []
        // A step's text describes the maneuver at the END of its polyline (the
        // arrival step covers the last stretch), so the maneuver point is `.last`.
        for step in route.steps.dropFirst() where !step.instructions.isEmpty {
            guard let c = coordinates(step.polyline).last else { continue }
            maneuvers.append(.init(along: probe.alongRoute(of: .init(lat: c.latitude, lng: c.longitude)),
                                   instruction: step.instructions))
        }
        return RouteProgress(points: pts, maneuvers: maneuvers)
    }

    static func coordinates(_ line: MKPolyline) -> [CLLocationCoordinate2D] {
        var coords = [CLLocationCoordinate2D](repeating: kCLLocationCoordinate2DInvalid, count: line.pointCount)
        line.getCoordinates(&coords, range: NSRange(location: 0, length: line.pointCount))
        return coords
    }

    #if DEBUG
    /// For the CI drive: the route sampled every ~100 m.
    private func printRoute(_ route: MKRoute) {
        var out: [CLLocationCoordinate2D] = []
        var last: CLLocation?
        for c in Self.coordinates(route.polyline) {
            let l = CLLocation(latitude: c.latitude, longitude: c.longitude)
            if last == nil || l.distance(from: last!) >= 100 { out.append(c); last = l }
        }
        if let end = Self.coordinates(route.polyline).last { out.append(end) }
        print("SpeedWatch NAV ROUTE " + out.map { String(format: "%.6f,%.6f", $0.latitude, $0.longitude) }.joined(separator: " "))
        fflush(stdout)
    }

    /// CI hook: route from the current location to "lat,lng" and start guidance.
    func debugNavigate(to spec: String) async {
        let parts = spec.split(separator: ",").compactMap { Double($0) }
        guard parts.count == 2 else { return }
        // Wait for a first fix so the route starts where the simulator is.
        for _ in 0..<40 where trip.location.fix == nil { try? await Task.sleep(for: .milliseconds(500)) }
        let item = MKMapItem(placemark: MKPlacemark(coordinate: .init(latitude: parts[0], longitude: parts[1])))
        item.name = "Test destination"
        await plan(to: item)
        start()
    }

    /// CI hook: plan a route from the current location (no guidance).
    func debugPlan(to spec: String) async {
        let parts = spec.split(separator: ",").compactMap { Double($0) }
        guard parts.count == 2 else { return }
        for _ in 0..<40 where trip.location.fix == nil { try? await Task.sleep(for: .milliseconds(500)) }
        let item = MKMapItem(placemark: MKPlacemark(coordinate: .init(latitude: parts[0], longitude: parts[1])))
        item.name = "Test destination"
        await plan(to: item)
    }
    #endif
}
