import XCTest
@testable import SpeedWatch

/// Slow or stopped traffic must not end an automatic drive.
final class TrafficTests: XCTestCase {
    func testJamDoesNotEndDrive() {
        // 8 minutes without moving, motion chip still says "in a vehicle".
        XCTAssertFalse(ParkDetector.shouldEnd(still: 480, walkingFor: nil, sinceInCar: 30, carConnected: false))
        // Car stereo connected: still in the car even after 15 minutes.
        XCTAssertFalse(ParkDetector.shouldEnd(still: 900, walkingFor: nil, sinceInCar: nil, carConnected: true))
        // A 3-minute red light / jam with no motion data at all: keep going.
        XCTAssertFalse(ParkDetector.shouldEnd(still: 180, walkingFor: nil, sinceInCar: nil, carConnected: false))
    }

    func testParkingEndsDrive() {
        // Got out and walked off.
        XCTAssertTrue(ParkDetector.shouldEnd(still: 90, walkingFor: 70, sinceInCar: 20, carConnected: false))
        // Long stop with no sign of being in a car.
        XCTAssertTrue(ParkDetector.shouldEnd(still: 450, walkingFor: nil, sinceInCar: 600, carConnected: false))
        // Idling in the driveway forever.
        XCTAssertTrue(ParkDetector.shouldEnd(still: 21 * 60, walkingFor: nil, sinceInCar: 5, carConnected: true))
    }

    func testAsksBeforeEndingWhenUnsure() {
        typealias P = ParkDetector
        // 4+ minutes still, phone can't tell: ask once.
        XCTAssertEqual(P.decide(still: 250, walkingFor: nil, sinceInCar: nil, carConnected: false, asked: false, confirmedAgo: nil), .ask)
        XCTAssertEqual(P.decide(still: 300, walkingFor: nil, sinceInCar: nil, carConnected: false, asked: true, confirmedAgo: nil), .keep)
        // No answer: ends at 7 minutes.
        XCTAssertEqual(P.decide(still: 430, walkingFor: nil, sinceInCar: nil, carConnected: false, asked: true, confirmedAgo: nil), .end)
        // "Still driving" tapped: keeps going for 15 minutes.
        XCTAssertEqual(P.decide(still: 600, walkingFor: nil, sinceInCar: nil, carConnected: false, asked: false, confirmedAgo: 300), .keep)
        // ...but walking away still ends it.
        XCTAssertEqual(P.decide(still: 600, walkingFor: 90, sinceInCar: nil, carConnected: false, asked: false, confirmedAgo: 60), .end)
        // In a jam the motion chip answers for you: no question at all.
        XCTAssertEqual(P.decide(still: 400, walkingFor: nil, sinceInCar: 10, carConnected: false, asked: false, confirmedAgo: nil), .keep)
    }

    func testSplitDriveIsStitched() throws {
        let t0 = Date(timeIntervalSince1970: 1_780_000_000)
        let car = UUID()
        let a = TripRecord(start: t0, end: t0 + 600, miles: 5, startLat: 37.30, startLng: -121.90, endLat: 37.35, endLng: -121.90,
                           maxSpeedMph: 60, path: [[37.30, -121.90, 0], [37.35, -121.90, 600]], vehicleID: car,
                           movingSeconds: 500, stoppedSeconds: 100)
        var b = TripRecord(start: t0 + 900, end: t0 + 1500, miles: 4, startLat: 37.3505, startLng: -121.90, endLat: 37.40, endLng: -121.90,
                           maxSpeedMph: 65, path: [[37.3505, -121.90, 0], [37.40, -121.90, 600]], vehicleID: car,
                           movingSeconds: 550, stoppedSeconds: 50)
        let m = try XCTUnwrap(TripStitch.merge(a, b))
        XCTAssertEqual(m.id, a.id)
        XCTAssertEqual(m.miles, 9, accuracy: 0.001)
        XCTAssertEqual(m.end, b.end)
        XCTAssertEqual(m.maxSpeedMph, 65)
        XCTAssertEqual(m.path.count, 4)
        XCTAssertEqual(m.path[2][2], 900, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(m.stoppedSeconds), 100 + 50 + 300, accuracy: 0.01)

        b.start = t0 + 600 + 3600; b.end = b.start + 600            // an hour later: separate drives
        XCTAssertNil(TripStitch.merge(a, b))
        b.start = t0 + 700; b.startLat = 37.40                     // far away: separate
        XCTAssertNil(TripStitch.merge(a, b))
    }

    @MainActor
    func testHistoryStoreJoinsSplitDrive() {
        let store = HistoryStore(url: nil)
        let t0 = Date(timeIntervalSince1970: 1_780_000_000)
        store.add(TripRecord(start: t0, end: t0 + 600, miles: 5, startLat: 37.30, startLng: -121.90, endLat: 37.35, endLng: -121.90))
        store.add(TripRecord(start: t0 + 800, end: t0 + 1400, miles: 4, startLat: 37.3501, startLng: -121.90, endLat: 37.40, endLng: -121.90))
        XCTAssertEqual(store.trips.count, 1)
        XCTAssertEqual(store.trips[0].miles, 9, accuracy: 0.001)
    }
}
