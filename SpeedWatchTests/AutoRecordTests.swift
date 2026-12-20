import CoreLocation
import CoreMotion
import XCTest
@testable import SpeedWatch

/// Automatic drives: telling a drive from a walk after a wake-up, the
/// "drive saved" notification, and the readiness checklist.
final class AutoRecordTests: XCTestCase {
    private func fix(_ lat: Double, _ t: TimeInterval, speed: Double, acc: Double = 5, spAcc: Double = 1) -> CLLocation {
        CLLocation(coordinate: .init(latitude: lat, longitude: -121.9), altitude: 0, horizontalAccuracy: acc,
                   verticalAccuracy: -1, course: 0, courseAccuracy: -1, speed: speed, speedAccuracy: spAcc,
                   timestamp: Date(timeIntervalSince1970: 1_000_000 + t))
    }

    func testTwoFastReadingsMeanDriving() {
        let f = [fix(37.0, 0, speed: 3), fix(37.0003, 5, speed: 9), fix(37.0006, 10, speed: 12)]
        XCTAssertTrue(DriveEvidence.isDriving(f, kind: .car))
    }

    func testWalkIsNotADrive() {
        // 1.4 m/s for a minute, and one GPS spike.
        let f = (0..<12).map { fix(37.0 + Double($0) * 0.00006, Double($0) * 5, speed: $0 == 6 ? 15 : 1.4) }
        XCTAssertFalse(DriveEvidence.isDriving(f, kind: .car))
    }

    func testDistanceCoveredCountsWithoutSpeed() {
        // No speed readings, but 600 m in 30 s.
        let f = [fix(37.0, 0, speed: -1, spAcc: -1), fix(37.0054, 30, speed: -1, spAcc: -1)]
        XCTAssertTrue(DriveEvidence.isDriving(f, kind: .car))
        XCTAssertFalse(DriveEvidence.isDriving(f, kind: .aircraft))
    }

    func testSavedNotificationText() {
        let t = TripRecord(start: Date(timeIntervalSince1970: 0), end: Date(timeIntervalSince1970: 534), miles: 3.2,
                           startLat: 37, startLng: -121.9, endLat: 37.04, endLng: -121.9, maxSpeedMph: 52)
        let s = DriveNotifier.savedText(t)
        XCTAssertEqual(s.title, "Drive saved")
        XCTAssertTrue(s.body.hasPrefix("3.2 mi in 9 min, top speed 52 mph"), s.body)
    }

    func testReadinessListsWhatBlocksRecording() {
        let r = AutoRecordReadiness.check(mode: .always, location: .whenInUse, preciseOff: false, motion: .denied,
                                          notificationsOff: false, requireCar: true, pairedCars: 0)
        XCTAssertEqual(r.problems.map(\.id), ["always", "motion", "car"])
        let ok = AutoRecordReadiness.check(mode: .always, location: .always, preciseOff: false, motion: .authorized,
                                           notificationsOff: false, requireCar: false, pairedCars: 0)
        XCTAssertTrue(ok.ready)
        // "Only while open" doesn't need Always.
        XCTAssertTrue(AutoRecordReadiness.check(mode: .whileOpen, location: .whenInUse, preciseOff: false, motion: .authorized,
                                                notificationsOff: false, requireCar: false, pairedCars: 0).ready)
        XCTAssertTrue(AutoRecordReadiness.check(mode: .never, location: .denied, preciseOff: true, motion: .denied,
                                                notificationsOff: true, requireCar: true, pairedCars: 0).ready)
    }

    func testParkingSpotSeedsTheDrive() {
        var r = TripRecorder(kind: .car)
        r.add(.init(lat: 37.0, lng: -121.9, speed: -1, time: Date(timeIntervalSince1970: 0)))
        r.add(.init(lat: 37.005, lng: -121.9, speed: 15, time: Date(timeIntervalSince1970: 60), speedAccuracy: 1))
        XCTAssertEqual(r.first?.lat, 37.0)
        XCTAssertGreaterThan(r.miles, 0.3)
    }
}
