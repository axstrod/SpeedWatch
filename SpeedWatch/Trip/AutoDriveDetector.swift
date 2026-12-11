import CoreLocation
import CoreMotion
import Foundation
import Observation

/// Starts a trip when the phone is in a moving car and ends it after the car
/// has been parked for a few minutes. Needs "Always" location access.
@MainActor
@Observable
final class AutoDriveDetector {
    static let parkedAfter: TimeInterval = 180
    static let drivingMps = 6.7          // 15 mph

    private(set) var isEnabled = UserDefaults.standard.bool(forKey: "autoDetectDrives")
    var needsAlways: Bool { trip.location.auth != .always }

    @ObservationIgnored private let trip: TripSession
    @ObservationIgnored private let motion = CMMotionActivityManager()
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var lastNotDriving: Date?

    init(trip: TripSession) {
        self.trip = trip
        trip.location.onPassiveFix = { [weak self] l in
            MainActor.assumeIsolated { self?.passive(l) }
        }
        if isEnabled && Premium.isActive { activate() }
    }

    func setEnabled(_ on: Bool) {
        isEnabled = on
        UserDefaults.standard.set(on, forKey: "autoDetectDrives")
        if on {
            guard Premium.isActive else { return }
            if trip.location.auth == .whenInUse { trip.location.requestAlways() }
            activate()
        } else {
            deactivate()
        }
    }

    private func activate() {
        trip.location.setSignificantChanges(true)
        if CMMotionActivityManager.isActivityAvailable() {
            motion.startActivityUpdates(to: .main) { [weak self] a in
                guard let a else { return }
                MainActor.assumeIsolated { self?.activity(a) }
            }
        }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkParked() }
        }
    }

    private func deactivate() {
        trip.location.setSignificantChanges(false)
        motion.stopActivityUpdates()
        timer?.invalidate(); timer = nil
    }

    /// Default vehicle type: bikes look for cycling, aircraft never auto-start.
    private var kind: VehicleKind { trip.history.vehicle(id: trip.history.defaultVehicleID)?.kind ?? .car }

    private func moving(_ a: CMMotionActivity) -> Bool {
        guard a.confidence != .low else { return false }
        switch kind {
        case .car, .motorcycle: return a.automotive
        case .bicycle: return a.cycling
        case .aircraft: return false
        }
    }

    private func activity(_ a: CMMotionActivity) {
        if moving(a) {
            lastNotDriving = nil
            startIfNeeded(reason: "motion")
        } else if a.walking || a.running || (a.stationary && !a.automotive) || (kind != .bicycle && a.cycling) {
            if lastNotDriving == nil { lastNotDriving = a.startDate }
        }
    }

    /// Woken by a significant location change: confirm we're in a car, then start.
    private func passive(_ l: CLLocation) {
        guard isEnabled, !trip.isActive else { return }
        if kind != .aircraft, kind != .bicycle, l.speed >= Self.drivingMps { return startIfNeeded(reason: "speed") }
        guard CMMotionActivityManager.isActivityAvailable() else { return }
        motion.queryActivityStarting(from: Date().addingTimeInterval(-300), to: Date(), to: .main) { [weak self] acts, _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if (acts ?? []).contains(where: { self.moving($0) }) { self.startIfNeeded(reason: "wake") }
            }
        }
    }

    private func startIfNeeded(reason: String) {
        guard isEnabled, !trip.isActive, trip.location.auth == .always, kind != .aircraft else { return }
        trip.start(auto: true)
        print("SpeedWatch AUTO trip started (\(reason))"); fflush(stdout)
    }

    private func checkParked() {
        guard trip.isActive, trip.autoStarted else { return }
        let still = Date().timeIntervalSince(trip.lastMovedAt)
        let walkedAway = lastNotDriving.map { Date().timeIntervalSince($0) > 120 } ?? false
        if still > Self.parkedAfter || (walkedAway && still > 60) {
            trip.stop()
            lastNotDriving = nil
            print("SpeedWatch AUTO trip stopped"); fflush(stdout)
        }
    }
}

/// App-wide objects, created once at launch (also on background relaunches,
/// when no screen is built), so drive detection works without the UI.
@MainActor
final class AppModel {
    static let shared = AppModel()
    let trip: TripSession
    let nav: NavigationModel
    let autoDrive: AutoDriveDetector
    let run: RunModel

    private init() {
        trip = TripSession(store: .shared)
        nav = NavigationModel(trip: trip)
        autoDrive = AutoDriveDetector(trip: trip)
        run = RunModel(trip: trip)
    }
}
