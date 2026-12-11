import CoreLocation
import XCTest
@testable import SpeedWatch

@MainActor
final class BatchFiveTests: XCTestCase {
    // MARK: Fuel

    func testFuelMPGWithOdometer() {
        let v = UUID()
        let d0 = Date(timeIntervalSince1970: 1_000_000)
        let e = [
            FuelEntry(vehicleID: v, date: d0, gallons: 10, totalCost: 50, odometer: 1000),
            FuelEntry(vehicleID: v, date: d0.addingTimeInterval(86400), gallons: 5, totalCost: 25, odometer: nil, fullTank: false),
            FuelEntry(vehicleID: v, date: d0.addingTimeInterval(2 * 86400), gallons: 5, totalCost: 25, odometer: 1250),
        ]
        let s = FuelStats.compute(e, now: d0)
        XCTAssertEqual(s.mpgHistory.count, 1)
        XCTAssertEqual(s.avgMPG ?? 0, 25, accuracy: 0.01)          // 250 mi / 10 gal since the first full
        XCTAssertEqual(s.avgPrice, 5, accuracy: 0.001)
        XCTAssertEqual(s.costPerMile ?? 0, 0.2, accuracy: 0.001)
        XCTAssertEqual(s.spent, 100, accuracy: 0.001)
    }

    func testFuelMPGFromDrives() {
        let v = UUID()
        let d0 = Date(timeIntervalSince1970: 1_000_000)
        let e = [FuelEntry(vehicleID: v, date: d0, gallons: 12, totalCost: 60),
                 FuelEntry(vehicleID: v, date: d0.addingTimeInterval(86400), gallons: 8, totalCost: 40)]
        let s = FuelStats.compute(e, now: d0) { _, _ in 240 }
        XCTAssertEqual(s.avgMPG ?? 0, 30, accuracy: 0.01)
        XCTAssertNil(FuelStats.compute(Array(e.prefix(1))).avgMPG)
    }

    // MARK: Coach

    private func corner(at along: Double) -> RunCue {
        RunCue(along: along, kind: .corner(direction: .left, grade: 3, tightening: false, long: false), point: [37, -122])
    }

    /// trace points every 10 m at the given speeds (m/s); time from distance/speed.
    private func trace(_ speeds: [(Double, Double)]) -> [[Double]] {
        var t = 0.0, prev: Double?
        return speeds.map { a, v in
            if let p = prev { t += (a - p) / max(1, v) }
            prev = a
            return [a, v, t]
        }
    }

    func testCoachGoodCorner() {
        // Brakes 200 → 160 m (before turn-in at 175), slowest at the apex (200), then gains.
        let tr = trace([(90, 20), (110, 20), (130, 17), (150, 14), (165, 12), (180, 11.5), (200, 11), (220, 13), (240, 15), (260, 17)])
        let n = CornerCoach.analyze([corner(at: 200)], trace: tr)
        XCTAssertEqual(n.first?.verdict, .good)
        XCTAssertGreaterThan(n.first?.profile?.count ?? 0, 5)
        XCTAssertEqual(n.first?.profile?.last?[0] ?? 0, 60, accuracy: 0.1)
        XCTAssertEqual(CornerCoach.cleanPercent(n), 100)
        XCTAssertEqual(CornerCoach.cleanPercent([]), 0)
    }

    func testCoachLateBrake() {
        let tr = trace([(90, 20), (110, 20), (130, 20), (150, 20), (170, 20), (185, 16), (195, 12), (205, 10), (220, 12), (240, 14)])
        XCTAssertEqual(CornerCoach.analyze([corner(at: 200)], trace: tr).first?.verdict, .lateBrake)
    }

    func testCoachEarlyThrottle() {
        let tr = trace([(90, 20), (100, 16), (110, 13), (125, 11), (140, 11), (155, 12.5), (175, 13.5), (200, 14.5), (220, 16), (240, 18)])
        XCTAssertEqual(CornerCoach.analyze([corner(at: 200)], trace: tr).first?.verdict, .earlyThrottle)
        XCTAssertNotNil(CornerCoach.headline(CornerCoach.analyze([corner(at: 200)], trace: tr)))
    }

    // MARK: Hazards

    func testDistanceToLine() {
        let line = [CLLocationCoordinate2D(latitude: 37.0, longitude: -122.0), CLLocationCoordinate2D(latitude: 37.01, longitude: -122.0)]
        let near = CLLocationCoordinate2D(latitude: 37.005, longitude: -122.0005)   // ~44 m east
        let far = CLLocationCoordinate2D(latitude: 37.005, longitude: -122.002)     // ~178 m
        XCTAssertEqual(HazardStore.distance(from: near, to: line), 44.4, accuracy: 3)
        XCTAssertTrue(HazardStore.isOnRoad(near, line: line))
        XCTAssertFalse(HazardStore.isOnRoad(far, line: line))
        XCTAssertFalse(HazardStore.isOnRoad(nil, line: line))
    }

    func testHazardDecode() throws {
        let json = #"[{"id":"e615d7fb-4e15-418d-b147-11117feb0f90","road_id":"rd-hicks","kind":"gravel","lat":37.2,"lng":-121.88,"note":null,"created_at":"2026-12-10T19:57:40.764493+00:00","expires_at":"2026-12-10T21:57:40.764493+00:00","still":0,"mine":true}]"#
        let h = try Community.decoder.decode([RoadHazard].self, from: Data(json.utf8))
        XCTAssertEqual(h.first?.type, .gravel)
        XCTAssertEqual(HazardStore.ahead(h, near: .init(latitude: 37.201, longitude: -121.88), within: 400).count, 1)
        XCTAssertEqual(HazardStore.ahead(h, near: .init(latitude: 37.21, longitude: -121.88), within: 400).count, 0)
    }

    // MARK: Events

    func testEventDecodeAndWhen() throws {
        let json = #"[{"id":"67178f4a-383d-4ba0-a3b8-56b90b23a74c","author_handle":"zz","mine":true,"title":"Test meet","place":"Lot","lat":37.3,"lng":-121.9,"starts_at":"2026-12-11T19:57:38+00:00","ends_at":null,"scenes":["jdm"],"note":null,"status":"visible","going":0,"maybe":1,"my_answer":"maybe"}]"#
        let e = try Community.decoder.decode([MeetEvent].self, from: Data(json.utf8))[0]
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let now = e.starts_at.addingTimeInterval(-86400)
        XCTAssertTrue(e.when(now: now, calendar: cal).hasPrefix("Tomorrow"))
        XCTAssertEqual(e.when(now: e.starts_at.addingTimeInterval(600), calendar: cal), "Live now")
        XCTAssertFalse(e.isLive(now: e.starts_at.addingTimeInterval(5 * 3600)))
    }

    // MARK: Live Activity

    func testLiveActivityThrottle() {
        typealias S = DriveActivityAttributes.ContentState
        let t = Date()
        let a = S(speedMph: 30, limitMph: 25, over: false, alert: nil, next: nil)
        XCTAssertTrue(DriveLiveActivity.shouldSend(a, after: nil, lastSent: .distantPast, now: t))
        XCTAssertFalse(DriveLiveActivity.shouldSend(S(speedMph: 31, limitMph: 25, over: false, alert: nil, next: nil), after: a, lastSent: t, now: t.addingTimeInterval(5)))
        XCTAssertFalse(DriveLiveActivity.shouldSend(S(speedMph: 35, limitMph: 25, over: false, alert: nil, next: nil), after: a, lastSent: t, now: t.addingTimeInterval(1)))
        XCTAssertTrue(DriveLiveActivity.shouldSend(S(speedMph: 35, limitMph: 25, over: false, alert: nil, next: nil), after: a, lastSent: t, now: t.addingTimeInterval(3)))
        XCTAssertTrue(DriveLiveActivity.shouldSend(S(speedMph: 30, limitMph: 25, over: false, alert: "Camera", next: nil), after: a, lastSent: t, now: t))
    }

    // MARK: Travel modes

    func testTravelModes() {
        XCTAssertEqual(TravelMode.car.transportType, .automobile)
        XCTAssertEqual(TravelMode.walk.transportType, .walking)
        XCTAssertEqual(TravelMode.transit.transportType, .transit)
        XCTAssertEqual(TravelMode.bike.transportType.rawValue, 1 << 3)
        XCTAssertTrue(TravelMode.car.cameraAlerts)
        XCTAssertFalse(TravelMode.bike.cameraAlerts)
        XCTAssertFalse(TravelMode.walk.recordsHistory)
        XCTAssertTrue(TravelMode.bike.recordsHistory)
    }
}

@MainActor
final class ApexTests: XCTestCase {
    func testComboAndMilestones() {
        var s = ApexSession()
        XCTAssertNil(s.grade(.good))
        XCTAssertNil(s.grade(.good))
        XCTAssertEqual(s.grade(.good), "Clean. 3 in a row.")
        XCTAssertEqual(s.combo, 3)
        XCTAssertEqual(s.grade(.lateBrake), "Combo broken at 3. Brake earlier.")
        XCTAssertEqual(s.combo, 0)
        XCTAssertEqual(s.bestCombo, 3)
        XCTAssertEqual(s.cleanPercent, 75)
        XCTAssertGreaterThan(s.xp, 0)
    }

    func testOverLimitCanKeepCombo() {
        var s = ApexSession()
        for _ in 0..<5 { _ = s.grade(.good) }
        let xp = s.xp
        let line = s.overLimit(resetsCombo: false)
        XCTAssertEqual(s.combo, 5)
        XCTAssertTrue(s.voided)
        XCTAssertFalse(line.contains("Combo reset"))
        _ = s.grade(.good)
        XCTAssertEqual(s.combo, 6)
        XCTAssertEqual(s.xp, xp)                // still no XP after a speed alert
    }

    func testOverLimitVoidsBest() {
        var s = ApexSession()
        for _ in 0..<8 { _ = s.grade(.good) }
        let xpBefore = s.xp
        _ = s.overLimit()
        XCTAssertEqual(s.combo, 0)
        _ = s.grade(.good)
        XCTAssertEqual(s.xp, xpBefore)          // no XP after a speed alert
        var p = ApexProfile()
        let o = p.finish(route: "Hicks Rd", session: s, hairpinsClean: 0)
        XCTAssertNil(p.bests["Hicks Rd"])
        XCTAssertFalse(o.newBest)
    }

    func testPersonalBestAndBadges() {
        var p = ApexProfile()
        var a = ApexSession()
        for i in 0..<10 { _ = a.grade(i == 4 ? .earlyThrottle : .good) }
        let o1 = p.finish(route: "Hicks Rd", session: a, hairpinsClean: 1)
        XCTAssertFalse(o1.newBest)               // first time sets the bar, no "new best"
        XCTAssertEqual(p.bests["Hicks Rd"], 90)
        XCTAssertTrue(p.badges.contains("first"))
        var b = ApexSession()
        for _ in 0..<10 { _ = b.grade(.good) }
        let o2 = p.finish(route: "Hicks Rd", session: b, hairpinsClean: 0)
        XCTAssertTrue(o2.newBest)
        XCTAssertTrue(o2.spoken.contains { $0.contains("New personal best") })
        XCTAssertTrue(p.badges.contains("perfect"))
        XCTAssertTrue(p.badges.contains("combo10"))
    }

    func testLevels() {
        var p = ApexProfile()
        XCTAssertEqual(p.level.name, "Rookie")
        p.xp = 1_500
        XCTAssertEqual(p.level.name, "Club")
        XCTAssertEqual(p.levelProgress, 0.25, accuracy: 0.001)
        p.xp = 25_000
        XCTAssertEqual(p.level.name, "Apex")
        XCTAssertEqual(p.levelProgress, 1)
    }

    func testTipsFollowHabits() {
        let n = [CornerCoachNote(index: 1, label: "", lat: 0, lng: 0, verdict: .earlyThrottle, minMph: 20),
                 CornerCoachNote(index: 2, label: "", lat: 0, lng: 0, verdict: .earlyThrottle, minMph: 20),
                 CornerCoachNote(index: 3, label: "", lat: 0, lng: 0, verdict: .lateBrake, minMph: 20)]
        XCTAssertEqual(ProTips.forHabits(n).first?.title, "Patience at the apex")
    }
}
