import CoreLocation
import Observation
import UIKit
import os

@MainActor
@Observable
final class TripSession {
    let location: LocationService
    private let store: CameraStore
    let history: HistoryStore
    private let extras: ExtrasStore
    @ObservationIgnored private var extraState = ExtraAlertEngine.State()
    @ObservationIgnored private var hazardState = HazardAlertEngine.State()
    @ObservationIgnored private var hazardRefresh: Task<Void, Never>?
    @ObservationIgnored private var recorder = TripRecorder()
    @ObservationIgnored private let player = AlertPlayer()
    @ObservationIgnored private var state = AlertEngine.State()
    @ObservationIgnored private let log = Logger(subsystem: "SpeedWatch", category: "Trip")

    /// Extra listener for every fix during a trip (turn-by-turn guidance).
    @ObservationIgnored var onFix: ((CLLocation) -> Void)?
    /// Run mode listens here (navigation owns `onFix`).
    @ObservationIgnored var onRunFix: ((CLLocation) -> Void)?
    /// A custom drive being scored listens here (CourseSession).
    @ObservationIgnored var onCourseFix: ((CLLocation) -> Void)?

    private(set) var isActive = false
    /// Started by drive auto-detection rather than the Start button.
    private(set) var autoStarted = false
    /// Vehicle type for the current trip (from the default vehicle in the garage).
    private(set) var kind: VehicleKind = .car
    /// Last time the car moved more than ~25 m (auto-stop uses it).
    private(set) var lastMovedAt = Date()
    @ObservationIgnored private var lastMovedPoint: CLLocation?
    private(set) var speedMph: Double?
    private(set) var nearestLimit: Int?
    private(set) var lastEvent: AlertEngine.Event?
    /// "Camera 35 mph · 800 ft" while one is close; shown on a connected car screen.
    private(set) var cameraAhead: String?
    /// The last spoken heads-up that isn't a speed camera (school, police, crash...).
    struct Notice: Equatable { var text: String; var at: Date }
    private(set) var notice: Notice?
    /// Live trip stats for the drive cluster.
    private(set) var tripMiles = 0.0
    private(set) var movingSeconds = 0.0
    private(set) var stoppedSeconds = 0.0
    private(set) var altitudeFt: Double?
    /// Set by navigation before starting: bike and walk routes get no camera
    /// alerts, and walks aren't saved as drives. Reset to car on stop.
    var travelMode: TravelMode = .car
    /// Over-limit alerts since launch (runs watch it to void Apex scoring).
    private(set) var overLimitCount = 0

    var isOver: Bool {
        guard let s = speedMph, let l = nearestLimit else { return false }
        return s > Double(l + 11)
    }

    init(store: CameraStore = .shared, location: LocationService = LocationService(),
         history: HistoryStore? = nil, extras: ExtrasStore = .shared) {
        self.store = store
        self.extras = extras
        self.history = history ?? .shared
        self.location = location
        location.onFix = { [weak self] l in
            MainActor.assumeIsolated { self?.handle(l) }
        }
    }

    /// Ask for When In Use on first launch (not Always: asking cold gets denied).
    func onFirstAppear() {
        if location.auth == .unknown { location.requestWhenInUse() }
    }

    /// `origin`: where the car sat before an automatic start was noticed (the
    /// parking spot). It becomes the drive's first point, and the gap to the
    /// first GPS fix is filled with the road route when the drive saves.
    func start(auto: Bool = false, origin: CLLocation? = nil) {
        guard !isActive else { return }
        if location.auth == .denied { return }
        autoStarted = auto
        lastMovedAt = Date(); lastMovedPoint = nil
        // No "Always" prompt here: a manual drive records with the screen off on
        // "While Using". Only automatic drive detection asks for Always.
        state = AlertEngine.State()
        // A paired car Bluetooth / CarPlay picks the car; otherwise the default one.
        let v = history.vehicle(id: CarLink.shared.connectedVehicleID) ?? history.vehicle(id: history.defaultVehicleID)
        kind = travelMode.cameraAlerts ? (v?.kind ?? .car) : .bicycle
        recorder = TripRecorder(kind: kind, vehicleID: v?.id, stopMap: .shared, signals: .shared)
        if auto, let o = origin, Date().timeIntervalSince(o.timestamp) < 20 * 60, o.horizontalAccuracy >= 0, o.horizontalAccuracy < 200 {
            recorder.add(.init(lat: o.coordinate.latitude, lng: o.coordinate.longitude,
                               speed: -1, time: o.timestamp, speedAccuracy: -1, altitude: nil))
        }
        extraState = ExtraAlertEngine.State()
        hazardState = HazardAlertEngine.State()
        lastEvent = nil; cameraAhead = nil; notice = nil
        tripMiles = 0; movingSeconds = 0; stoppedSeconds = 0; altitudeFt = nil
        UIApplication.shared.isIdleTimerDisabled = !auto || CarScreen.shared.isConnected
        location.start()
        isActive = location.isRunning
        if !isActive { UIApplication.shared.isIdleTimerDisabled = false }
        if isActive { DriveLiveActivity.shared.start(title: DriveLiveActivity.shared.title) }
        if isActive { CrashDetector.shared.tripStarted() }
        if isActive { RecapReminder.driveStarted() }      // no weekly recap in the middle of a drive
        if isActive && !auto { Task { await CrewDrives.shared.pingStart() } }   // auto starts ping via DriveNotifier
        if isActive {
            // Live driver reports (police, cyclists...) for spoken heads-ups.
            hazardRefresh?.cancel()
            hazardRefresh = Task { @MainActor in
                while !Task.isCancelled {
                    await HazardStore.shared.load()
                    try? await Task.sleep(for: .seconds(90))
                }
            }
        }
        log.info("trip start, auth=\(String(describing: self.location.auth), privacy: .public)")
    }

    func stop() {
        if isActive, travelMode.recordsHistory, let record = recorder.finish() { history.add(record) }
        if isActive { Task { await CrewDrives.shared.pingEnd(); await CrewDrives.shared.uploadWeek(); await DriverBoard.shared.upload() } }
        travelMode = .car
        recorder = TripRecorder()
        DriveLiveActivity.shared.end()
        DriveLiveActivity.shared.title = "Driving"
        CrashDetector.shared.tripStopped()
        hazardRefresh?.cancel(); hazardRefresh = nil
        if isActive, kind == .car || kind == .motorcycle { ParkingStore.shared.tripEnded(at: location.fix) }
        location.stop()
        UIApplication.shared.isIdleTimerDisabled = false
        if isActive { RecapReminder.refresh(trips: history.trips, driving: false) }
        isActive = false
        autoStarted = false
        speedMph = nil
        nearestLimit = nil
        cameraAhead = nil; notice = nil
        state = AlertEngine.State()
        log.info("trip stop")
    }

    func enableBackgroundAlerts() {
        if location.auth == .whenInUse { location.requestAlways() }
    }

    func speak(_ text: String, pan: Double = 0) { player.say(text, pan: pan) }

    private func handle(_ l: CLLocation) {
        guard isActive else { return }
        onFix?(l)
        onRunFix?(l)
        onCourseFix?(l)
        CrashDetector.shared.fix(l)
        if lastMovedPoint.map({ l.distance(from: $0) > 25 }) ?? true {
            lastMovedPoint = l; lastMovedAt = l.timestamp
        }
        recorder.add(.init(lat: l.coordinate.latitude, lng: l.coordinate.longitude,
                           speed: l.speed, time: l.timestamp, speedAccuracy: l.speedAccuracy,
                           altitude: l.verticalAccuracy > 0 && l.verticalAccuracy < 50 ? l.altitude : nil,
                           course: l.course, accuracy: l.horizontalAccuracy))
        tripMiles = recorder.miles
        movingSeconds = recorder.movingSeconds
        stoppedSeconds = recorder.stoppedSeconds
        WidgetRefresh.moved(miles: tripMiles)
        altitudeFt = recorder.altitude.map { $0 * 3.28084 }
        let fix = AlertEngine.Fix(lat: l.coordinate.latitude, lng: l.coordinate.longitude,
                                  course: l.course, speed: l.speed)
        // Bounding-box prefilter (~1 km) before any distance math.
        let nearby = store.cameras.filter {
            abs($0.lat - fix.lat) < 0.01 && abs($0.lng - fix.lng) < 0.01
        }
        speedMph = l.speed >= 0 ? fix.speedMph : nil
        guard kind.roadAlerts else { nearestLimit = nil; return }   // bikes and aircraft: no road alerts
        let near = AlertEngine.nearestZone(fix: fix, near: nearby)
        nearestLimit = near.flatMap { $0.0.limit(in: $0.1) }
        WatchBridge.shared.speed(speedMph, limit: nearestLimit)
        if let event = AlertEngine.evaluate(fix: fix, near: nearby, state: &state) {
            lastEvent = event
            recorder.cameraPasses += 1
            if case .overLimit = event { recorder.overLimitAlerts += 1; overLimitCount += 1 }
            let text = AlertPlayer.text(for: event)
            print("SpeedWatch ALERT \(event.camera.street): \(text)")
            fflush(stdout)
            player.play(event)
            if case .overLimit = event { WatchBridge.shared.camera(text, over: true) } else { WatchBridge.shared.camera(text, over: false) }
        }
        let ahead = store.nearestAhead(of: l, within: 800)
        let alertText = ahead.map { c in
            "Camera" + (c.speedLimitMph.map { " \($0) mph" } ?? "") + " · " + Units.distance(c.distance(from: l.coordinate))
        }
        cameraAhead = alertText
        DriveLiveActivity.shared.update(speedMph: speedMph, limitMph: nearestLimit, over: isOver, alert: alertText)
        if let extra = ExtraAlertEngine.evaluate(lat: fix.lat, lng: fix.lng, now: l.timestamp,
                                                 redLights: extras.redLights, schools: extras.schools,
                                                 state: &extraState) {
            let text = ExtraAlertEngine.text(for: extra)
            print("SpeedWatch EXTRA ALERT \(text)"); fflush(stdout)   // not counted as a camera ALERT by CI
            if case .redLight = extra { recorder.cameraPasses += 1 }
            player.say(text)
            notice = Notice(text: text, at: l.timestamp)
        }
        if let hit = HazardAlertEngine.evaluate(lat: fix.lat, lng: fix.lng, course: l.course,
                                                hazards: HazardStore.shared.hazards, state: &hazardState) {
            let text = HazardAlertEngine.text(for: hit.0, distance: hit.1)
            print("SpeedWatch REPORT ALERT \(text)"); fflush(stdout)
            player.say(text)
            notice = Notice(text: text, at: l.timestamp)
        }
    }
}
