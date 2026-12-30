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

    /// Where the arrow sits while guiding: on the route line when you're on it,
    /// otherwise the raw GPS fix. `heading` is degrees from north.
    struct Puck: Equatable {
        var lat: Double
        var lng: Double
        var heading: Double
        var speed: Double            // m/s, 0 when unknown
        var coordinate: CLLocationCoordinate2D { .init(latitude: lat, longitude: lng) }
    }
    private(set) var puck: Puck?
    /// The route split at the puck: already covered (drawn pale) and still ahead.
    private(set) var traveledLine: [CLLocationCoordinate2D] = []
    private(set) var aheadLine: [CLLocationCoordinate2D] = []

    /// A custom drive is guided pin to pin. Every leg is fetched before setting
    /// off, so losing signal in the hills doesn't end guidance at the next pin.
    struct CourseLeg {
        var route: MKRoute
        var name: String
        var coordinate: CLLocationCoordinate2D
    }
    private(set) var upcoming: [CourseLeg] = []
    @ObservationIgnored private var currentLeg: CourseLeg?
    /// The legs after this one, for the map.
    private(set) var upcomingLines: [[CLLocationCoordinate2D]] = []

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
        CourseSession.shared.stop()
        upcoming = []
        upcomingLines = []
        currentLeg = nil
        if startedTrip { trip.stop(); startedTrip = false }
        // The drive can go on after Exit: take the old turn off the card.
        DriveLiveActivity.shared.next = nil
        DriveLiveActivity.shared.nextIn = nil
        transitETA = nil
        phase = .idle
        destination = nil
        routes = []
        progress = nil
        clearPuck()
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
            if rerouting && response.routes.isEmpty { return }   // keep guiding on the old line
            routes = response.routes
            selectedRoute = 0
            if rerouting { return }        // stay in guidance: no bounce through the preview card
            if mode == .car || mode == .bike {
                GhostSession.shared.prepare(from: trip.location.fix?.coordinate, to: item.placemark.coordinate)
            }
            phase = routes.isEmpty && mode == .car ? .searching : .preview
            if routes.isEmpty { errorText = mode.noRoute }
        } catch {
            print("SpeedWatch NAV ERROR \(error)"); fflush(stdout)
            if rerouting { return }        // offline mid-drive: keep the old route up
            routes = []
            // Keep the card up for bike/walk so the mode can be switched back.
            errorText = mode == .car ? "Couldn't get directions. Check your connection and location, then try again." : mode.noRoute
            phase = mode == .car ? .searching : .preview
        }
    }

    /// One tap from Recent: plan the fastest route and start guidance right away.
    func go(to d: RecentDestination) async {
        await plan(to: d.coordinate, name: d.name)
        guard phase == .preview, !routes.isEmpty, mode != .transit else { return }
        if trip.isActive { start() } else { CrashDetector.shared.beforeDrive { [weak self] in self?.start() } }
    }

    // MARK: Guidance

    func start() {
        guard let route else { return }
        // A custom drive's pins would push real places out of Recent.
        if let d = destination, !CourseSession.shared.isOn { RecentDestinations.record(d) }
        progress = guidance(for: route)
        startedAt = Date()
        clearPuck()
        updatePuck(trip.location.fix)
        phase = .navigating
        DriveLiveActivity.shared.title = destination?.name.map { "To \($0)" } ?? "Navigating"
        DriveLiveActivity.shared.next = progress?.nextManeuver?.instruction
        DriveLiveActivity.shared.nextIn = progress?.distanceToNext.map(Units.distance)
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

    // MARK: Custom drives

    /// Guides through every leg in order, without stopping at the pins between.
    func startCourse(_ legs: [CourseLeg]) {
        guard let first = legs.first else { return }
        if mode != .car { mode = .car }
        GhostSession.shared.prepare(from: nil, to: first.coordinate)   // forget an earlier trip's ghost
        setLegs(first, then: Array(legs.dropFirst()))
        start()
    }

    /// Leaves out the pin being driven to and heads for the one after it.
    func skipPin() {
        guard phase == .navigating, !upcoming.isEmpty else { return }
        nextLeg()
        // The next leg starts at the skipped pin, so route to its end from here.
        Task { await reroute() }
    }

    private func setLegs(_ leg: CourseLeg, then rest: [CourseLeg]) {
        currentLeg = leg
        let item = MKMapItem(placemark: MKPlacemark(coordinate: leg.coordinate))
        item.name = leg.name
        destination = item
        routes = [leg.route]
        selectedRoute = 0
        upcoming = rest
        upcomingLines = rest.map { Self.coordinates($0.route.polyline) }
    }

    private func nextLeg() {
        guard let leg = upcoming.first else { return }
        setLegs(leg, then: Array(upcoming.dropFirst()))
        var p = guidance(for: leg.route)
        if let l = trip.location.fix { _ = p.update(.init(lat: l.coordinate.latitude, lng: l.coordinate.longitude)) }
        progress = p
        updatePuck(trip.location.fix)
        print("SpeedWatch NAV LEG \(leg.name)"); fflush(stdout)
    }

    /// Between pins there's nothing to arrive at, so the last instruction says to carry on.
    private func guidance(for route: MKRoute) -> RouteProgress {
        let p = Self.progress(for: route)
        return upcoming.isEmpty ? p : Self.passingThrough(p, pin: destination?.name ?? "the pin")
    }

    nonisolated static func passingThrough(_ p: RouteProgress, pin: String) -> RouteProgress {
        guard var last = p.maneuvers.last, last.along > p.total - 60 else { return p }
        last.instruction = "Continue past \(pin)"
        return RouteProgress(points: p.points, maneuvers: Array(p.maneuvers.dropLast()) + [last])
    }

    /// Hands the destination to Apple Maps in the current mode (transit steps live there).
    func openInAppleMaps() {
        guard let d = destination else { return }
        d.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: mode.appleMapsMode])
    }

    private func handle(_ l: CLLocation) {
        guard phase == .navigating, var p = progress else { return }
        let events = p.update(.init(lat: l.coordinate.latitude, lng: l.coordinate.longitude))
        progress = p
        updatePuck(l)
        GhostSession.shared.update(l, overLimitCount: trip.overLimitCount)
        DriveLiveActivity.shared.next = p.nextManeuver?.instruction
        DriveLiveActivity.shared.nextIn = p.distanceToNext.map(Units.distance)
        for e in events {
            switch e {
            case .speak(let text): say(text)
            case .arrived where !upcoming.isEmpty:
                nextLeg()
                return
            case .arrived:
                DriveLiveActivity.shared.next = "Arrived"
                DriveLiveActivity.shared.nextIn = nil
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
        // Reached the pin or pressed Exit while Apple was answering: that answer is old.
        guard phase == .navigating, self.destination === destination else {
            if phase == .navigating, let leg = currentLeg { routes = [leg.route]; selectedRoute = 0 }
            if phase == .idle { routes = [] }
            return
        }
        if let route {
            progress = guidance(for: route)
            if let l = trip.location.fix, var p = progress {
                _ = p.update(.init(lat: l.coordinate.latitude, lng: l.coordinate.longitude))
                progress = p
            }
            updatePuck(trip.location.fix)
            phase = .navigating
        }
    }

    // MARK: Arrow and route split

    private func clearPuck() {
        puck = nil
        traveledLine = []
        aheadLine = []
    }

    /// Snaps the arrow to the route while you're on it (like any nav app), and
    /// splits the line there. Off the route, the arrow follows GPS and the
    /// direction you're actually moving.
    private func updatePuck(_ fix: CLLocation?) {
        guard let p = progress, p.points.count >= 2 else { return }
        let speed = max(0, fix?.speed ?? 0)
        let onRoute = fix == nil || p.offset <= 25
        let along = p.along
        let (done, ahead) = p.split(atAlong: along)
        traveledLine = done.map { .init(latitude: $0[0], longitude: $0[1]) }
        aheadLine = ahead.map { .init(latitude: $0[0], longitude: $0[1]) }
        if onRoute {
            let c = p.coordinate(atAlong: along)
            puck = Puck(lat: c[0], lng: c[1], heading: p.bearing(atAlong: along), speed: speed)
        } else if let fix {
            // GPS course is only meaningful while moving; otherwise keep the last heading.
            let heading = fix.course >= 0 && speed > 1.5 ? fix.course : (puck?.heading ?? p.bearing(atAlong: along))
            puck = Puck(lat: fix.coordinate.latitude, lng: fix.coordinate.longitude, heading: heading, speed: speed)
        }
    }

    private func say(_ text: String) {
        print("SpeedWatch NAV SPEAK \(text)"); fflush(stdout)
        guard Voice.shared.mode.speaksTurns else { return }   // muted with the speaker button
        trip.speak(text)
    }

    // MARK: Read-outs for the UI

    var remainingTime: TimeInterval? {
        guard let route, let p = progress, p.total > 0 else { return nil }
        return route.expectedTravelTime * p.remaining / p.total + upcoming.reduce(0) { $0 + $1.route.expectedTravelTime }
    }

    /// Metres left, through every pin still to come.
    var remainingDistance: Double {
        (progress?.remaining ?? 0) + upcoming.reduce(0) { $0 + $1.route.distance }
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
        #if DEBUG
        // CI: a fake police report 60% along the route checks the spoken heads-up.
        if UserDefaults.standard.bool(forKey: "SWFakePolice"), out.count > 2 {
            let p = out[Int(Double(out.count - 1) * 0.6)]
            HazardStore.shared.injectForTesting(RoadHazard(id: UUID(), road_id: HazardStore.driveRoad, kind: "police",
                                                           lat: p.latitude, lng: p.longitude, note: nil, created_at: Date(),
                                                           expires_at: Date().addingTimeInterval(1800), still: 0, mine: false))
            print("SpeedWatch FAKE POLICE at \(p.latitude),\(p.longitude)")
        }
        #endif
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
