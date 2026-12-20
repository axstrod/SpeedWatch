import CoreLocation
import CoreMotion
import Foundation
import Observation
import UIKit

/// How drives get recorded automatically, picked once on first launch and
/// changeable in Garage › Drives.
enum AutoRecordMode: String, CaseIterable, Identifiable {
    /// Every drive, even with the app closed (needs "Always" location).
    case always
    /// Drives start on their own only while SpeedWatch is open (needs only "While Using").
    case whileOpen
    /// Only when you tap Start.
    case never
    var id: Self { self }
    var title: String {
        switch self { case .always: "Always"; case .whileOpen: "Only while the app is open"; case .never: "Never" }
    }
    var detail: String {
        switch self {
        case .always: "Every drive is logged, even when SpeedWatch is closed. Needs Location set to Always."
        case .whileOpen: "Drives start on their own while SpeedWatch is open, and keep recording if you lock the phone."
        case .never: "Nothing records until you tap Start."
        }
    }
    static let key = "autoRecordMode"
    /// Saved mode; older installs map their on/off switch to Always/Never.
    static func load(_ d: UserDefaults = .standard) -> AutoRecordMode {
        if let raw = d.string(forKey: key), let m = AutoRecordMode(rawValue: raw) { return m }
        return d.bool(forKey: "autoDetectDrives") ? .always : .never
    }
}

/// Starts a trip when the phone is in a moving car and ends it after the car
/// has been parked for a few minutes.
@MainActor
@Observable
final class AutoDriveDetector {
    static let parkedAfter: TimeInterval = ParkDetector.parkedAfter
    static let drivingMps = 6.7          // 15 mph

    private(set) var mode = AutoRecordMode.load()
    var isEnabled: Bool { mode != .never }
    var needsAlways: Bool { mode == .always && trip.location.auth != .always }

    @ObservationIgnored private let trip: TripSession
    @ObservationIgnored private let motion = CMMotionActivityManager()
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var lastNotDriving: Date?
    /// Last time motion said "in a vehicle", moving or not (traffic shows as automotive + stationary).
    @ObservationIgnored private var lastInCar: Date?
    @ObservationIgnored private var askedAt: Date?
    @ObservationIgnored private var confirmedAt: Date?

    init(trip: TripSession) {
        self.trip = trip
        trip.location.onPassiveFix = { [weak self] l in
            MainActor.assumeIsolated { self?.passive(l) }
        }
        // Free for everyone: automatic tracking is never behind a paywall.
        if isEnabled { activate() }
        CarLink.shared.onConnect = { [weak self] in
            guard let self, CarLink.shared.requireCar else { return }
            self.startIfNeeded(reason: "car connected")
        }
    }

    func setEnabled(_ on: Bool) { setMode(on ? .always : .never) }

    func setMode(_ m: AutoRecordMode) {
        mode = m
        UserDefaults.standard.set(m.rawValue, forKey: AutoRecordMode.key)
        UserDefaults.standard.set(m != .never, forKey: "autoDetectDrives")
        deactivate()
        switch m {
        case .always:
            if trip.location.auth == .whenInUse || trip.location.auth == .unknown { trip.location.requestAlways() }
            DriveNotifier.requestPermission()
            activate()
        case .whileOpen:
            if trip.location.auth == .unknown { trip.location.requestWhenInUse() }
            DriveNotifier.requestPermission()
            activate()
        case .never:
            break
        }
    }

    /// Location permission this mode can start drives with right now.
    private var authOK: Bool {
        switch mode {
        case .always: trip.location.auth == .always
        case .whileOpen: (trip.location.auth == .always || trip.location.auth == .whenInUse)
            && UIApplication.shared.applicationState == .active
        case .never: false
        }
    }

    private func activate() {
        // Significant-change wake-ups only help with Always (the app is closed otherwise).
        if mode == .always { trip.location.setSignificantChanges(true) }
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
        if a.automotive { lastInCar = Date() }
        if moving(a) {
            lastNotDriving = nil
            startIfNeeded(reason: "motion")
        } else if a.walking || a.running || (kind != .bicycle && a.cycling) {
            // Only real steps count as "got out". Sitting still (a red light,
            // a jam) is not walking away.
            if lastNotDriving == nil { lastNotDriving = a.startDate }
        }
    }

    /// Woken by a significant location change: confirm we're in a car, then start.
    /// Opening the app mid-drive ("only while open" mode): start if the phone has been in a car.
    func appBecameActive() {
        guard isEnabled, !trip.isActive, CMMotionActivityManager.isActivityAvailable() else { return }
        motion.queryActivityStarting(from: Date().addingTimeInterval(-120), to: Date(), to: .main) { [weak self] acts, _ in
            MainActor.assumeIsolated {
                guard let self, let last = acts?.last else { return }
                if self.moving(last) { self.startIfNeeded(reason: "opened") }
            }
        }
    }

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
        guard isEnabled, !trip.isActive, authOK, kind != .aircraft else { return }
        // "Only with my car": trains, buses and rideshares don't start a drive.
        guard CarLink.shared.allowsAutoStart else {
            print("SpeedWatch AUTO skipped (\(reason)): car not connected"); fflush(stdout)
            return
        }
        trip.start(auto: true)
        if trip.isActive { DriveNotifier.driveStarted(vehicle: trip.history.vehicle(id: CarLink.shared.connectedVehicleID ?? trip.history.defaultVehicleID)) }
        print("SpeedWatch AUTO trip started (\(reason))"); fflush(stdout)
    }

    private func checkParked() {
        guard trip.isActive, trip.autoStarted else { return }
        let now = Date()
        let still = now.timeIntervalSince(trip.lastMovedAt)
        if still < 30 { askedAt = nil }      // moving again: a later stop may ask again
        let decision = ParkDetector.decide(still: still,
                                           walkingFor: lastNotDriving.map { now.timeIntervalSince($0) },
                                           sinceInCar: lastInCar.map { now.timeIntervalSince($0) },
                                           carConnected: CarLink.shared.connectedName != nil,
                                           asked: askedAt != nil,
                                           confirmedAgo: confirmedAt.map { now.timeIntervalSince($0) })
        switch decision {
        case .keep: return
        case .ask:
            askedAt = now
            DriveNotifier.askStillDriving()
            print("SpeedWatch AUTO asked: still in traffic?"); fflush(stdout)
            return
        case .end:
            endAutoDrive()
        }
    }

    /// "Still driving" on the notification.
    func confirmStillDriving() {
        confirmedAt = Date()
        askedAt = nil
        DriveNotifier.clearStillDriving()
    }

    /// "End drive" on the notification, or the detector deciding you've parked.
    func endAutoDrive() {
        guard trip.isActive, trip.autoStarted else { return }
        DriveNotifier.clearStillDriving()
        askedAt = nil; confirmedAt = nil
        trip.stop()
        lastNotDriving = nil
        lastInCar = nil
        print("SpeedWatch AUTO trip stopped"); fflush(stdout)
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

/// When an automatic drive is over. Slow or stopped traffic must not end it:
/// the phone's motion chip keeps reporting "in a vehicle" while you sit in a
/// jam, and a connected car stereo means you're still in the car. When the
/// phone can't tell, it asks with a notification ("Still in traffic?") that
/// has Still driving / End drive buttons, and only ends the drive if nobody
/// answers. A drive also ends when you walk away from the car. If a stop does
/// split a drive anyway, HistoryStore stitches the halves back (TripStitch).
enum ParkDetector {
    enum Decision: Equatable { case keep, ask, end }

    /// Still this long with no sign of being in a car: ask.
    static let askAfter: TimeInterval = 240
    /// Still this long, no sign of a car and no answer: parked.
    static let parkedAfter: TimeInterval = 420
    /// Still this long no matter what (engine idling in a driveway): parked.
    static let maxStandstill: TimeInterval = 20 * 60
    /// Motion said "in a vehicle" this recently: still in traffic.
    static let inCarWindow: TimeInterval = 120
    /// "Still driving" tapped: don't ask or end for this long.
    static let confirmHolds: TimeInterval = 15 * 60

    static func decide(still: TimeInterval, walkingFor: TimeInterval?, sinceInCar: TimeInterval?,
                       carConnected: Bool, asked: Bool, confirmedAgo: TimeInterval?) -> Decision {
        if let w = walkingFor, w > 60, still > 60 { return .end }      // got out and walked off
        if still > maxStandstill { return .end }
        if let c = confirmedAgo, c < confirmHolds { return .keep }      // you said you're still driving
        if carConnected { return .keep }                               // stereo still on: still in the car
        if let c = sinceInCar, c < inCarWindow { return .keep }         // stop-and-go or a jam
        if still > parkedAfter { return .end }
        if still > askAfter { return asked ? .keep : .ask }
        return .keep
    }

    static func shouldEnd(still: TimeInterval, walkingFor: TimeInterval?, sinceInCar: TimeInterval?, carConnected: Bool) -> Bool {
        decide(still: still, walkingFor: walkingFor, sinceInCar: sinceInCar, carConnected: carConnected,
               asked: true, confirmedAgo: nil) == .end
    }
}
