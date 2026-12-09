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
        if isEnabled { activate() }
    }

    func setEnabled(_ on: Bool) {
        isEnabled = on
        UserDefaults.standard.set(on, forKey: "autoDetectDrives")
        if on {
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

    private func activity(_ a: CMMotionActivity) {
        if a.automotive && a.confidence != .low {
            lastNotDriving = nil
            startIfNeeded(reason: "motion")
        } else if a.walking || a.running || a.cycling || (a.stationary && !a.automotive) {
            if lastNotDriving == nil { lastNotDriving = a.startDate }
        }
    }

    /// Woken by a significant location change: confirm we're in a car, then start.
    private func passive(_ l: CLLocation) {
        guard isEnabled, !trip.isActive else { return }
        if l.speed >= Self.drivingMps { return startIfNeeded(reason: "speed") }
        guard CMMotionActivityManager.isActivityAvailable() else { return }
        motion.queryActivityStarting(from: Date().addingTimeInterval(-300), to: Date(), to: .main) { [weak self] acts, _ in
            let driving = (acts ?? []).contains { $0.automotive && $0.confidence != .low }
            MainActor.assumeIsolated { if driving { self?.startIfNeeded(reason: "wake") } }
        }
    }

    private func startIfNeeded(reason: String) {
        guard isEnabled, !trip.isActive, trip.location.auth == .always else { return }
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

    private init() {
        trip = TripSession(store: .shared)
        nav = NavigationModel(trip: trip)
        autoDrive = AutoDriveDetector(trip: trip)
    }
}
