import CoreLocation
import Observation

@Observable
final class LocationService: NSObject, CLLocationManagerDelegate {
    enum AuthState { case unknown, whenInUse, always, denied }
    private(set) var auth: AuthState = .unknown
    private(set) var reducedAccuracy = false
    private(set) var fix: CLLocation?
    private(set) var isRunning = false
    /// Called for every accepted fix (accuracy under 50 m).
    @ObservationIgnored var onFix: ((CLLocation) -> Void)?
    /// Called for wake-up fixes (significant changes, a departure probe) while no trip is running.
    @ObservationIgnored var onPassiveFix: ((CLLocation) -> Void)?
    /// Called when the phone leaves the spot it was parked at (geofence exit).
    @ObservationIgnored var onDeparture: (() -> Void)?
    /// Short burst of GPS after a wake-up, to see whether we're really driving.
    private(set) var probing = false
    @ObservationIgnored private var probeEnds: Date?
    static let parkedRegionID = "sw.parked"
    static let parkedRadius: CLLocationDistance = 150

    @ObservationIgnored private let manager = CLLocationManager()
    @ObservationIgnored private var lastMoveAt = Date()
    @ObservationIgnored private var lastMovePoint: CLLocation?
    static let idleAfter: TimeInterval = 120
    static let idleRadius: CLLocationDistance = 25

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        manager.distanceFilter = 10
        manager.activityType = .automotiveNavigation
        manager.pausesLocationUpdatesAutomatically = false
        manager.showsBackgroundLocationIndicator = true
        manager.allowsBackgroundLocationUpdates = false   // enabled on trip start
        updateAuth(manager)
    }

    func requestWhenInUse() { manager.requestWhenInUseAuthorization() }
    func requestAlways()    { manager.requestAlwaysAuthorization() }

    func requestFullAccuracy() {
        manager.requestTemporaryFullAccuracyAuthorization(withPurposeKey: "SpeedCameraAlerts")
    }

    func start() {
        guard auth == .whenInUse || auth == .always else { return requestWhenInUse() }
        // Keeps recording with the screen locked. With "While Using" this works
        // because updates start in the foreground (iOS shows the blue pill), so
        // a manual drive never needs "Always".
        manager.allowsBackgroundLocationUpdates = true
        manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        lastMoveAt = Date(); lastMovePoint = nil
        probing = false; probeEnds = nil
        manager.startUpdatingLocation()
        isRunning = true
    }

    /// After a wake-up (left the parking spot, significant change): turn GPS on
    /// for a short while so its speed readings can tell a drive from a walk.
    /// Fixes go to onPassiveFix. Keeps the app awake in the background while it runs.
    func startProbe(seconds: TimeInterval = 120) {
        guard !isRunning, auth == .always || auth == .whenInUse else { return }
        probeEnds = Date().addingTimeInterval(seconds)
        guard !probing else { return }
        probing = true
        manager.allowsBackgroundLocationUpdates = true
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.startUpdatingLocation()
    }

    func stopProbe() {
        guard probing else { return }
        probing = false; probeEnds = nil
        guard !isRunning else { return }
        manager.stopUpdatingLocation()
        manager.allowsBackgroundLocationUpdates = false
    }

    /// Geofence around where the car is parked: leaving it wakes the app
    /// (even after it was closed, with "Always"), much sooner than a significant change.
    func watchDeparture(from l: CLLocation) {
        guard auth == .always, CLLocationManager.isMonitoringAvailable(for: CLCircularRegion.self) else { return }
        let r = CLCircularRegion(center: l.coordinate, radius: Self.parkedRadius, identifier: Self.parkedRegionID)
        r.notifyOnExit = true
        r.notifyOnEntry = false
        manager.startMonitoring(for: r)
    }

    func stopWatchingDeparture() {
        for r in manager.monitoredRegions where r.identifier == Self.parkedRegionID { manager.stopMonitoring(for: r) }
    }

    /// Last position iOS knows, even with GPS off.
    var lastKnown: CLLocation? { manager.location }

    func locationManager(_ m: CLLocationManager, didExitRegion region: CLRegion) {
        guard region.identifier == Self.parkedRegionID else { return }
        onDeparture?()
    }

    /// Low-power wake-ups about every 500 m, used to notice a drive starting.
    func setSignificantChanges(_ on: Bool) {
        guard CLLocationManager.significantLocationChangeMonitoringAvailable() else { return }
        if on { manager.startMonitoringSignificantLocationChanges() }
        else { manager.stopMonitoringSignificantLocationChanges() }
    }

    func stop() {
        manager.stopUpdatingLocation()
        manager.allowsBackgroundLocationUpdates = false   // blue indicator goes away
        isRunning = false
        fix = nil
    }

    private func updateAuth(_ m: CLLocationManager) {
        auth = switch m.authorizationStatus {
        case .authorizedAlways: .always
        case .authorizedWhenInUse: .whenInUse
        case .denied, .restricted: .denied
        default: .unknown
        }
        reducedAccuracy = m.accuracyAuthorization == .reducedAccuracy
    }

    func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        updateAuth(m)
        if isRunning { m.allowsBackgroundLocationUpdates = (auth == .always || auth == .whenInUse) }
        if auth == .denied, isRunning { stop() }
    }

    func locationManager(_ m: CLLocationManager, didUpdateLocations locs: [CLLocation]) {
        guard isRunning else {
            // Significant-change wake-ups and departure probes while no trip is running.
            for l in locs where l.horizontalAccuracy >= 0 { onPassiveFix?(l) }
            if probing, let end = probeEnds, Date() > end { stopProbe() }
            return
        }
        // Every fix in a batch counts (background deliveries can bundle several),
        // but poor fixes (tunnels, urban canyons) are skipped rather than alerted on.
        for l in locs where l.horizontalAccuracy >= 0 && l.horizontalAccuracy < 50 {
            fix = l
            adaptAccuracy(to: l)
            onFix?(l)
        }
    }

    func locationManager(_ m: CLLocationManager, didFailWithError error: Error) {}

    /// Battery: after 2 minutes without moving, drop to 10 m accuracy; restore on movement.
    private func adaptAccuracy(to l: CLLocation) {
        if let p = lastMovePoint, l.distance(from: p) < Self.idleRadius {
            if l.timestamp.timeIntervalSince(lastMoveAt) > Self.idleAfter,
               manager.desiredAccuracy != kCLLocationAccuracyNearestTenMeters {
                manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
            }
        } else {
            lastMovePoint = l
            lastMoveAt = l.timestamp
            if manager.desiredAccuracy != kCLLocationAccuracyBestForNavigation {
                manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
            }
        }
    }
}
