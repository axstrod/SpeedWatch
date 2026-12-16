import CarPlay
import MapKit
import UIKit

/// SpeedWatch on the car's screen. A navigation-style CarPlay app: the map
/// with speed cameras and your position, camera alerts as CarPlay banners,
/// the Twisties routes as a list (pick one to get guided to its start), and
/// nearby cameras.
///
/// CarPlay shows this only when the app is signed with Apple's CarPlay
/// navigation entitlement (com.apple.developer.carplay-maps), which Apple
/// grants on request to paid developer accounts. Sideloaded builds compile
/// it but the car won't list the app.
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate, CPMapTemplateDelegate {
    private var interface: CPInterfaceController?
    private var window: CPWindow?
    private var mapTemplate: CPMapTemplate?
    private let mapVC = CarMapViewController()
    private var timer: Timer?
    private var lastEvent: AlertEngine.Event?
    private var session: CPNavigationSession?
    private var shownManeuver: String?
    private var startedTrip = false

    // MARK: Connect / disconnect

    func templateApplicationScene(_ scene: CPTemplateApplicationScene,
                                  didConnect interfaceController: CPInterfaceController, to window: CPWindow) {
        interface = interfaceController
        self.window = window
        window.rootViewController = mapVC

        let t = CPMapTemplate()
        t.mapDelegate = self
        t.automaticallyHidesNavigationBar = false
        t.leadingNavigationBarButtons = [CPBarButton(title: SectionName.navLabel) { [weak self] _ in self?.showRoutes() }]
        t.trailingNavigationBarButtons = [CPBarButton(title: "Cameras") { [weak self] _ in self?.showCameras() }]
        t.mapButtons = [
            mapButton("location.fill") { [weak self] in self?.mapVC.recenter() },
            mapButton("plus.magnifyingglass") { [weak self] in self?.mapVC.zoom(by: 0.5) },
            mapButton("minus.magnifyingglass") { [weak self] in self?.mapVC.zoom(by: 2) },
        ]
        mapTemplate = t
        interfaceController.setRootTemplate(t, animated: false, completion: nil)

        // Camera alerts need a running drive; start one if none is.
        let trip = AppModel.shared.trip
        if !trip.isActive { trip.start(); startedTrip = trip.isActive }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        print("SpeedWatch CARPLAY connected"); fflush(stdout)
    }

    func templateApplicationScene(_ scene: CPTemplateApplicationScene,
                                  didDisconnect interfaceController: CPInterfaceController, from window: CPWindow) {
        timer?.invalidate(); timer = nil
        session?.finishTrip(); session = nil
        if startedTrip, AppModel.shared.nav.phase != .navigating, !AppModel.shared.run.isActive {
            AppModel.shared.trip.stop()
        }
        startedTrip = false
        interface = nil; self.window = nil; mapTemplate = nil
    }

    private func mapButton(_ symbol: String, _ action: @escaping () -> Void) -> CPMapButton {
        let b = CPMapButton { _ in action() }
        b.image = UIImage(systemName: symbol)
        return b
    }

    // MARK: Every second: alerts, speed, guidance

    private func tick() {
        let trip = AppModel.shared.trip
        mapVC.update(speedMph: trip.speedMph, limit: trip.nearestLimit, over: trip.isOver)
        if let e = trip.lastEvent, e != lastEvent {
            lastEvent = e
            showAlert(e)
        }
        let nav = AppModel.shared.nav
        mapVC.showRoute(nav.phase == .navigating ? nav.route?.polyline : nil)
        if nav.phase == .navigating, let p = nav.progress {
            if session == nil, let dest = nav.destination, let route = nav.route { startSession(to: dest, route: route) }
            if let m = p.nextManeuver, m.instruction != shownManeuver, let session {
                shownManeuver = m.instruction
                let cm = CPManeuver()
                cm.instructionVariants = [m.instruction]
                cm.symbolImage = UIImage(systemName: Self.symbol(for: m.instruction))
                session.upcomingManeuvers = [cm]
            }
            if let session, let cm = session.upcomingManeuvers.first, let d = p.distanceToNext {
                let est = CPTravelEstimates(distanceRemaining: Measurement(value: d / 1609.344, unit: UnitLength.miles),
                                            timeRemaining: nav.remainingTime ?? 0)
                session.updateEstimates(est, for: cm)
            }
        } else if let s = session {
            s.finishTrip(); session = nil; shownManeuver = nil
        }
    }

    private func showAlert(_ e: AlertEngine.Event) {
        let text = AlertPlayer.text(for: e)
        let limit = e.camera.speedLimitMph.map { "\($0) mph" } ?? "Speed camera"
        let alert = CPNavigationAlert(titleVariants: [text], subtitleVariants: [e.camera.street, limit],
                                      image: UIImage(systemName: "camera.fill"),
                                      primaryAction: CPAlertAction(title: "OK", style: .default) { [weak self] _ in
                                          self?.mapTemplate?.dismissNavigationAlert(animated: true) { _ in }
                                      },
                                      secondaryAction: nil, duration: 8)
        mapTemplate?.present(navigationAlert: alert, animated: true)
    }

    private func startSession(to dest: MKMapItem, route: MKRoute) {
        guard let t = mapTemplate else { return }
        let choice = CPRouteChoice(summaryVariants: [route.name.isEmpty ? "Route" : route.name],
                                   additionalInformationVariants: [Units.distance(route.distance)],
                                   selectionSummaryVariants: [])
        let trip = CPTrip(origin: MKMapItem.forCurrentLocation(), destination: dest, routeChoices: [choice])
        session = t.startNavigationSession(for: trip)
        shownManeuver = nil
    }

    nonisolated static func symbol(for instruction: String) -> String {
        let s = instruction.lowercased()
        if s.contains("u-turn") { return "arrow.uturn.down" }
        if s.contains("left") { return s.contains("slight") || s.contains("keep") ? "arrow.up.left" : "arrow.turn.up.left" }
        if s.contains("right") { return s.contains("slight") || s.contains("keep") ? "arrow.up.right" : "arrow.turn.up.right" }
        if s.contains("arrive") || s.contains("destination") { return "flag.checkered" }
        return "arrow.up"
    }

    // MARK: Lists

    private func showRoutes() {
        let routes = RouteStore.shared.records + RouteTemplates.all
        let items: [CPListItem] = routes.prefix(CPListTemplate.maximumItemCount).map { r in
            let item = CPListItem(text: r.name, detailText: "\(r.kind.title) · start: \(r.start?.name ?? "")")
            item.handler = { [weak self] _, done in
                if let s = r.start {
                    let dest = MKMapItem(placemark: MKPlacemark(coordinate: s.coordinate))
                    dest.name = "\(r.name) start"
                    Task { @MainActor in
                        await AppModel.shared.nav.plan(to: dest)
                        AppModel.shared.nav.start()
                    }
                }
                self?.interface?.popToRootTemplate(animated: true, completion: nil)
                done()
            }
            return item
        }
        let list = CPListTemplate(title: SectionName.navLabel, sections: [CPListSection(items: items)])
        interface?.pushTemplate(list, animated: true, completion: nil)
    }

    private func showCameras() {
        let here = AppModel.shared.trip.location.fix?.coordinate ?? mapVC.center
        let cams = CameraStore.shared.cameras
            .map { ($0, $0.distance(from: here)) }
            .sorted { $0.1 < $1.1 }
            .prefix(12)
        let items: [CPListItem] = cams.map { c, d in
            let limit = c.speedLimitMph.map { "\($0) mph · " } ?? ""
            let item = CPListItem(text: c.street, detailText: limit + Units.distance(d))
            item.setImage(UIImage(systemName: "camera.fill"))
            return item
        }
        let list = CPListTemplate(title: "Nearby cameras", sections: [CPListSection(items: items)])
        interface?.pushTemplate(list, animated: true, completion: nil)
    }
}

/// The map on the car's screen.
final class CarMapViewController: UIViewController {
    private let map = MKMapView()
    private let speed = UILabel()
    private var routeOverlay: MKPolyline?
    var center: CLLocationCoordinate2D { map.centerCoordinate }

    override func viewDidLoad() {
        super.viewDidLoad()
        map.frame = view.bounds
        map.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        map.overrideUserInterfaceStyle = .dark
        map.showsUserLocation = true
        map.pointOfInterestFilter = .excludingAll
        map.preferredConfiguration = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
        map.delegate = self
        view.addSubview(map)
        for c in CameraStore.shared.cameras {
            let a = MKPointAnnotation()
            a.coordinate = CLLocationCoordinate2D(latitude: c.lat, longitude: c.lng)
            a.title = c.street
            map.addAnnotation(a)
        }
        speed.font = .monospacedDigitSystemFont(ofSize: 22, weight: .bold)
        speed.textColor = .white
        speed.textAlignment = .center
        speed.backgroundColor = UIColor.black.withAlphaComponent(0.7)
        speed.layer.cornerRadius = 10
        speed.clipsToBounds = true
        view.addSubview(speed)
        recenter()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let safe = view.safeAreaLayoutGuide.layoutFrame
        speed.frame = CGRect(x: safe.maxX - 120, y: safe.maxY - 58, width: 110, height: 48)
    }

    func recenter() { map.setUserTrackingMode(.followWithHeading, animated: true) }

    func zoom(by factor: Double) {
        let cam = map.camera.copy() as? MKMapCamera ?? MKMapCamera()
        cam.centerCoordinateDistance = min(80_000, max(250, cam.centerCoordinateDistance * factor))
        map.setCamera(cam, animated: true)
    }

    func update(speedMph: Double?, limit: Int?, over: Bool) {
        guard isViewLoaded else { return }
        let s = speedMph.map { "\(Int($0.rounded()))" } ?? "--"
        speed.text = limit.map { "\(s) / \($0)" } ?? "\(s) mph"
        speed.backgroundColor = (over ? UIColor.systemRed : UIColor.black).withAlphaComponent(0.75)
    }

    func showRoute(_ line: MKPolyline?) {
        guard isViewLoaded, line !== routeOverlay else { return }
        if let old = routeOverlay { map.removeOverlay(old) }
        routeOverlay = line
        if let line { map.addOverlay(line, level: .aboveRoads) }
    }
}

extension CarMapViewController: MKMapViewDelegate {
    func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
        let r = MKPolylineRenderer(overlay: overlay)
        r.strokeColor = .systemBlue
        r.lineWidth = 8
        return r
    }

    func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
        guard !(annotation is MKUserLocation) else { return nil }
        let v = mapView.dequeueReusableAnnotationView(withIdentifier: "cam") as? MKMarkerAnnotationView
            ?? MKMarkerAnnotationView(annotation: annotation, reuseIdentifier: "cam")
        v.annotation = annotation
        v.glyphImage = UIImage(systemName: "camera.fill")
        v.markerTintColor = .systemOrange
        v.displayPriority = .required
        return v
    }
}
