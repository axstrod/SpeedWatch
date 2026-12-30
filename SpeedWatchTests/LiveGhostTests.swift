import CoreLocation
import XCTest
@testable import SpeedWatch

@MainActor
final class LiveGhostTests: XCTestCase {
    /// A 10-minute drive due north, one point a minute (~1 km apart).
    private func trip(start: Date = Date(timeIntervalSince1970: 1_000_000), timed: Bool = true,
                      from lat0: Double = 37.0) -> TripRecord {
        var pts: [[Double]] = []
        for i in 0...10 {
            let lat: Double = lat0 + Double(i) * 0.009
            let t: Double = Double(i) * 60
            pts.append(timed ? [lat, -122.0, t] : [lat, -122.0])
        }
        let startLat: Double = pts[0][0]
        let endLat: Double = pts[10][0]
        let end: Date = start.addingTimeInterval(600)
        return TripRecord(start: start, end: end, miles: 6.2, startLat: startLat, startLng: -122.0,
                          endLat: endLat, endLng: -122.0, path: pts)
    }

    func testRecorderStoresTimes() {
        var r = TripRecorder()
        let t0 = Date(timeIntervalSince1970: 0)
        for i in 0..<20 { r.add(.init(lat: 37 + Double(i) * 0.001, lng: -122, speed: 10, time: t0 + Double(i) * 10)) }
        let rec = r.finish(at: t0 + 200)!
        XCTAssertTrue(rec.path.allSatisfy { $0.count == 3 })
        XCTAssertEqual(rec.path.first?[2], 0)
        XCTAssertEqual(rec.path.last?[2] ?? 0, 190, accuracy: 0.01)
        XCTAssertNotNil(GhostTrack(rec))
    }

    func testOldTripsHaveNoGhost() {
        XCTAssertNil(GhostTrack(trip(timed: false)))
    }

    func testPositionInterpolates() {
        let g = GhostTrack(trip())!
        XCTAssertEqual(g.duration, 600)
        XCTAssertEqual(g.position(at: 90).latitude, 37.0135, accuracy: 1e-6)    // halfway between minutes 1 and 2
        XCTAssertEqual(g.position(at: -5).latitude, 37.0, accuracy: 1e-9)
        XCTAssertEqual(g.position(at: 9999).latitude, 37.09, accuracy: 1e-9)    // parked at the end
    }

    func testTimeNear() {
        let g = GhostTrack(trip())!
        let m = g.timeNear(.init(latitude: 37.0271, longitude: -122))
        XCTAssertEqual(m.time, 180)
        XCTAssertLessThan(m.offM, 50)
    }

    func testFindPicksMostRecentMatchingTrip() {
        let older = trip(start: Date(timeIntervalSince1970: 1_000_000))
        let newer = trip(start: Date(timeIntervalSince1970: 2_000_000))
        let elsewhere = trip(start: Date(timeIntervalSince1970: 3_000_000), from: 38.0)
        let g = GhostTrack.find(in: [older, elsewhere, newer], from: .init(latitude: 37.001, longitude: -122),
                                to: .init(latitude: 37.09, longitude: -122))
        XCTAssertEqual(g?.tripID, newer.id)
        XCTAssertNil(GhostTrack.find(in: [elsewhere], from: .init(latitude: 37, longitude: -122), to: .init(latitude: 37.09, longitude: -122)))
    }

    /// Ghost is free: no Premium check between the switch and the ghost.
    func testGhostShowsWithoutPremium() throws {
        try XCTSkipIf(Premium.isActive, "this simulator has Premium on")
        let history = HistoryStore(url: nil)
        history.add(trip())
        let g = GhostSession()
        let wasOn = g.isOn
        defer { g.stop(); g.isOn = wasOn }
        g.prepare(from: .init(latitude: 37, longitude: -122), to: .init(latitude: 37.09, longitude: -122), history: history)
        XCTAssertTrue(g.isAvailable)
        g.isOn = false
        XCTAssertFalse(g.isShowing)
        g.isOn = true
        g.start(overLimitCount: 0)
        XCTAssertTrue(g.isShowing)
        XCTAssertNotNil(g.ghost)
        XCTAssertFalse(PremiumFeature.allCases.map(\.title).contains("Ghost"))
    }

    func testGapText() {
        XCTAssertEqual(GhostSession.gapText(12), "Ghost 12 s ahead")
        XCTAssertEqual(GhostSession.gapText(-75), "You're 1:15 ahead")
        XCTAssertEqual(GhostSession.gapText(0.4), "Even with the ghost")
    }
}
