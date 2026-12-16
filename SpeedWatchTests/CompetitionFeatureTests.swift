import XCTest
@testable import SpeedWatch

/// Crash detection, OBD-II parsing, offline tiles, leaderboard rules, badges, share cards.
final class CompetitionFeatureTests: XCTestCase {

    // MARK: Crash

    func testCrashNeedsImpactWhileMovingThenStop() {
        var c = CrashLogic()
        XCTAssertFalse(c.speed(35, at: 0))
        XCTAssertFalse(c.speed(34, at: 1))
        c.impact(6.5, at: 1.2)
        XCTAssertNotNil(c.impactAt)
        XCTAssertFalse(c.speed(12, at: 3))
        XCTAssertTrue(c.speed(1, at: 6))
    }

    func testDroppedPhoneInMovingCarIsNotACrash() {
        var c = CrashLogic()
        _ = c.speed(40, at: 0)
        c.impact(5, at: 0.5)
        var hit = false
        for t in stride(from: 1.0, through: 30, by: 1) { hit = hit || c.speed(40, at: t) }
        XCTAssertFalse(hit)
    }

    func testImpactWhileParkedIsIgnored() {
        var c = CrashLogic()
        _ = c.speed(0, at: 0)
        c.impact(8, at: 0.5)
        XCTAssertNil(c.impactAt)
        XCTAssertFalse(c.speed(0, at: 2))
    }

    func testSmallBumpIsIgnored() {
        var c = CrashLogic()
        _ = c.speed(30, at: 0)
        c.impact(2.5, at: 0.5)
        XCTAssertNil(c.impactAt)
    }

    func testSOSTemplateFill() {
        let t = Date(timeIntervalSince1970: 0)
        let s = CrashDetector.fill("{name} has crashed on {road}", name: "John", road: "Hicks Road", time: t)
        XCTAssertEqual(s, "John has crashed on Hicks Road")
        XCTAssertEqual(CrashDetector.fill("{name} on {road}", name: "", road: nil, time: t), "Your friend on an unknown road")
    }

    // MARK: OBD-II

    func testOBDParsesRPMWithAndWithoutSpaces() {
        XCTAssertEqual(OBDParser.value("41 0C 1A F8\r\r>", pid: .rpm)!, 1726, accuracy: 0.01)
        XCTAssertEqual(OBDParser.value("410C1AF8", pid: .rpm)!, 1726, accuracy: 0.01)
        XCTAssertEqual(OBDParser.value("SEARCHING...\r41 0C 0F A0\r>", pid: .rpm)!, 1000, accuracy: 0.01)
    }

    func testOBDOtherPIDs() {
        XCTAssertEqual(OBDParser.value("41 11 FF", pid: .throttle)!, 100, accuracy: 0.01)
        XCTAssertEqual(OBDParser.value("41 0D 64", pid: .speed)!, 62.14, accuracy: 0.01)
        XCTAssertEqual(OBDParser.value("41 05 5A", pid: .coolant)!, 122, accuracy: 0.01)
        XCTAssertEqual(OBDParser.boostPsi(manifold: 200, baro: 100), 14.5, accuracy: 0.01)
    }

    func testOBDNoData() {
        XCTAssertNil(OBDParser.value("NO DATA\r>", pid: .rpm))
        XCTAssertNil(OBDParser.value("41 0D 64", pid: .rpm))     // reply to another PID
        XCTAssertNil(OBDParser.value("?", pid: .throttle))
    }

    // MARK: Offline

    func testTileCentersCoverTheRoute() {
        let line = (0...100).map { [37.0 + Double($0) * 0.0009, -121.9] }   // ~10 km north
        let c = OfflinePackStore.tileCenters(line)
        XCTAssertEqual(c.first, line.first)
        XCTAssertEqual(c.last, line.last)
        XCTAssertTrue((9...11).contains(c.count), "\(c.count)")
    }

    func testPackKeyChangesWithStops() {
        var r = SavedRoute(name: "A", blurb: "", kind: .oneWay,
                           waypoints: [Waypoint(name: "s", lat: 37, lng: -121), Waypoint(name: "e", lat: 37.1, lng: -121)],
                           roadIDs: [], targetMinutes: 10)
        let k = OfflinePackStore.key(for: r)
        XCTAssertEqual(k, OfflinePackStore.key(for: r))
        r.waypoints[1].lat = 37.2
        XCTAssertNotEqual(k, OfflinePackStore.key(for: r))
    }

    func testMercatorScreenPlacement() {
        let mid = CGPoint(x: 100, y: 100)
        let p = Mercator.screen(lat: 37, lng: -121, centerLat: 37, centerLng: -121, at: mid, pointsPerUnit: 1e6)
        XCTAssertEqual(p, mid)
        let north = Mercator.screen(lat: 37.01, lng: -121, centerLat: 37, centerLng: -121, at: mid, pointsPerUnit: 1e6)
        XCTAssertLessThan(north.y, mid.y)
    }

    // MARK: Leaderboards

    func testLeaderboardEligibility() {
        var r = RunRecord.demo
        XCTAssertEqual(Leaderboards.eligibility(r), .ok)
        r.overLimitAlerts = 1
        XCTAssertEqual(Leaderboards.eligibility(r), .speedAlert)
        r.overLimitAlerts = 0; r.templateID = nil
        XCTAssertEqual(Leaderboards.eligibility(r), .notARoute)
        r.templateID = "t"; r.smoothness = nil
        XCTAssertEqual(Leaderboards.eligibility(r), .noSmoothness)
    }

    // MARK: Badges

    func testBadgesNeverCountSpeed() {
        var fast = RunRecord.demo
        fast.maxMph = 140
        fast.smoothness = 40
        let b = Challenges.badges(runs: [fast], routeCount: 5)
        XCTAssertTrue(b.first { $0.id == "run1" }!.earned)
        XCTAssertFalse(b.first { $0.id == "silk" }!.earned)
    }

    func testSeasons() {
        let cal = Calendar(identifier: .gregorian)
        let dec = cal.date(from: DateComponents(year: 2026, month: 12, day: 16))!
        let jan = cal.date(from: DateComponents(year: 2027, month: 1, day: 10))!
        XCTAssertEqual(Challenges.Season.season(containing: dec, calendar: cal).name, "Winter 2026–27")
        XCTAssertEqual(Challenges.Season.season(containing: jan, calendar: cal).name, "Winter 2026–27")
        XCTAssertEqual(Challenges.Season.season(containing: cal.date(from: DateComponents(year: 2027, month: 7, day: 1))!, calendar: cal).name, "Summer 2027")
    }

    func testSeasonalSmoothNeedsNoSpeedAlert() {
        var r = RunRecord.demo
        r.start = Challenges.Season.current.start.addingTimeInterval(3600)
        r.smoothness = 95; r.overLimitAlerts = 1
        let s = Challenges.seasonal(runs: [r, r, r], season: .current)
        XCTAssertEqual(s.first { $0.id == "s-smooth" }!.progress, 0)
    }

    // MARK: Share

    func testShareFitStaysInBox() {
        let box = CGRect(x: 10, y: 10, width: 300, height: 500)
        let pts = ShareMedia.fit(RunRecord.demo.path, into: box)
        XCTAssertEqual(pts.count, RunRecord.demo.path.count)
        for p in pts { XCTAssertTrue(box.insetBy(dx: -0.5, dy: -0.5).contains(p)) }
    }

    func testRunVideoRenders() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("run-test.mp4")
        try? FileManager.default.removeItem(at: url)
        try RunVideoMaker.render(.demo, accent: .orange, to: url)
        let size = (try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
        XCTAssertGreaterThan(size, 50_000)
    }

    func testCarPlaySymbols() {
        XCTAssertEqual(CarPlaySceneDelegate.symbol(for: "Turn left onto Hicks Rd"), "arrow.turn.up.left")
        XCTAssertEqual(CarPlaySceneDelegate.symbol(for: "Keep right"), "arrow.up.right")
        XCTAssertEqual(CarPlaySceneDelegate.symbol(for: "Arrive at the destination"), "flag.checkered")
    }
}
