import XCTest
@testable import SpeedWatch

final class BikeRideTests: XCTestCase {
    private let net = BikeNetwork.load()

    /// A straight line of points every ~10 m going north from a start point.
    private func line(from p: [Double], meters: Double) -> [[Double]] {
        let n = Int(meters / 10)
        var pts: [[Double]] = []
        for i in 0...n {
            let d: Double = Double(i)
            let lat: Double = p[0] + d * 10.0 / 111_320.0
            let pt: [Double] = [lat, p[1], d, 100.0 + d]
            pts.append(pt)
        }
        return pts
    }

    func testDistanceAndGain() {
        let pts = line(from: [37.0, -122.06], meters: 1000)
        XCTAssertEqual(BikeRideMath.distance(pts), 1000, accuracy: 5)
        XCTAssertEqual(BikeRideMath.gainM(pts), 99, accuracy: 4)
    }

    func testShareableTrimsEndsAndArea() {
        let pts = line(from: [37.0, -122.06], meters: 1000)
        let s = BikeRideMath.shareable(pts, trim: 300)
        XCTAssertEqual(BikeRideMath.distance(s), 400, accuracy: 25, "300 m cut from each end")
        XCTAssertGreaterThan(BikeRideMath.dist(s[0], pts[0]), 290)
        // starting outside the trail area (e.g. at home in town) leaves nothing near home
        let home = line(from: [36.90, -122.06], meters: 200)
        XCTAssertTrue(BikeRideMath.shareable(home).isEmpty)
    }

    func testMatchesTheTrailRidden() throws {
        let jugs = try XCTUnwrap(net.trails.first { $0.name == "Jugs" })
        let pts = jugs.lines.flatMap { BikeRideMath.densify($0, every: 8) }
        let ids = BikeRideMath.matchTrails(pts, trails: net.trails)
        XCTAssertTrue(ids.contains("b-jugs"))
        XCTAssertFalse(ids.contains("b-u-con-trail"))
    }

    func testGPX() {
        let gpx = """
        <?xml version="1.0"?><gpx><trk><trkseg>
        <trkpt lat="37.0297" lon="-122.1085"><ele>300.5</ele><time>2026-12-11T17:00:00Z</time></trkpt>
        <trkpt lat="37.0290" lon="-122.1080"><ele>290</ele><time>2026-12-11T17:01:00Z</time></trkpt>
        </trkseg></trk></gpx>
        """
        let pts = GPXReader.read(Data(gpx.utf8))
        XCTAssertEqual(pts.count, 2)
        XCTAssertEqual(pts[0][0], 37.0297, accuracy: 1e-9)
        XCTAssertEqual(pts[1][2] - pts[0][2], 60, accuracy: 0.5)
        XCTAssertEqual(pts[0][3], 300.5, accuracy: 0.01)
    }

    @MainActor
    func testBikePassWeeklyDrop() throws {
        let d = try XCTUnwrap(UserDefaults(suiteName: "BikePassTest"))
        d.removePersistentDomain(forName: "BikePassTest")
        let pass = BikePass(defaults: d)
        let jugs = try XCTUnwrap(net.trails.first { $0.name == "Jugs" })
        let ucon = try XCTUnwrap(net.trails.first { $0.name == "U-Con Trail" })
        XCTAssertTrue(jugs.isPremium)
        XCTAssertFalse(ucon.isPremium)
        XCTAssertFalse(pass.isUnlocked(jugs))
        XCTAssertTrue(pass.isUnlocked(ucon))
        XCTAssertEqual(pass.name(jugs), "Locals-only trail")
        XCTAssertNil(pass.weeklyDrop(trails: net.trails), "free tier gets no drops")

        pass.setTier(.trailPass)
        let monday = Date(timeIntervalSince1970: 1_765_756_800)   // 2025-12-15
        let first = pass.weeklyDrop(trails: net.trails, now: monday) { $0.first { $0.id == "b-jugs" } }
        XCTAssertEqual(first?.id, "b-jugs")
        XCTAssertTrue(pass.isUnlocked(jugs))
        XCTAssertNil(pass.weeklyDrop(trails: net.trails, now: monday.addingTimeInterval(3 * 86_400)), "one per week")
        let next = pass.weeklyDrop(trails: net.trails, now: monday.addingTimeInterval(7 * 86_400))
        XCTAssertNotNil(next)
        XCTAssertNotEqual(next?.id, "b-jugs", "never re-unlocks one you have")
        XCTAssertEqual(BikePass(defaults: d).unlocked.count, 2, "unlocks are kept")

        pass.setTier(.allAccess)
        XCTAssertTrue(net.trails.allSatisfy(pass.isUnlocked))
        d.removePersistentDomain(forName: "BikePassTest")
    }
}
