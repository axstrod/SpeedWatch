import XCTest
@testable import SpeedWatch

final class ReplayFeelTests: XCTestCase {
    private let lat0 = 37.33, lng0 = -121.89
    private func at(_ x: Double, _ y: Double, _ t: Double) -> [Double] {
        [lat0 + y / 111_195, lng0 + x / (111_195 * cos(lat0 * .pi / 180)), t]
    }
    private func trip(_ p: [[Double]], events: [DriveDetail.Event] = []) -> TripRecord {
        var t = TripRecord(start: Date(timeIntervalSince1970: 1_790_000_000), end: Date(timeIntervalSince1970: 1_790_000_000 + p.last![2]), miles: 1,
                           startLat: lat0, startLng: lng0, endLat: lat0, endLng: lng0, maxSpeedMph: 60, path: p)
        t.detail = DriveDetail(events: events)
        return t
    }
    private func forces(_ p: [[Double]], _ t: Double, events: [DriveDetail.Event] = []) throws -> ReplayForces {
        let path = FlyoverPath(points: p.map { Array($0.prefix(2)) })
        return try XCTUnwrap(ReplayTimeline(trip(p), path: path)).forces(at: t, path: path, events: events)
    }
    /// North, then a quarter circle with a 100 m radius, then on. 15 m/s all the way.
    private func corner(right: Bool) -> [[Double]] {
        let s = right ? 1.0 : -1.0, arc = 50 * Double.pi
        return stride(from: 0.0, through: 600 + arc, by: 10).map { d in
            if d < 300 { return at(0, d, d / 15) }
            if d < 300 + arc { let a = (d - 300) / 100; return at(s * 100 * (1 - cos(a)), 300 + 100 * sin(a), d / 15) }
            return at(s * (100 + d - 300 - arc), 400, d / 15)
        }
    }

    func testCornersPushTheRightWay() throws {
        let mid = (300 + 25 * Double.pi) / 15
        let r = try forces(corner(right: true), mid), l = try forces(corner(right: false), mid)
        XCTAssertEqual(r.side, 15 * 15 / 100 / 9.81, accuracy: 0.03)
        XCTAssertEqual(l.side, -r.side, accuracy: 0.01)
        XCTAssertLessThan(r.lean, 0); XCTAssertGreaterThan(l.lean, 0)
        XCTAssertLessThanOrEqual(abs(r.lean), ReplayForces.maxLean)
        XCTAssertEqual(try forces(corner(right: true), 10).side, 0, accuracy: 0.005)
        XCTAssertEqual(try forces(corner(right: true), 10).forward, 0, accuracy: 0.01)
    }

    func testBrakingDipsAndHardMomentsCount() throws {
        // 20 m/s for 15 s, slowing to 5 m/s over 6 s, then steady.
        var p: [[Double]] = [], y = 0.0
        for i in 0...35 { let t = Double(i); p.append(at(0, y, t)); y += t < 15 ? 20 : t < 21 ? 20 - (t - 15) * 2.5 : 5 }
        let f = try forces(p, 18)
        XCTAssertLessThan(f.forward, -0.12)
        XCTAssertLessThan(f.dip, 0); XCTAssertLessThan(f.stretch, 1)
        let hard = DriveDetail.Event(kind: .brake, t: 10, lat: lat0, lng: lng0, value: 0.38)
        XCTAssertEqual(try forces(p, 10, events: [hard]).forward, -0.38, accuracy: 0.001)
    }

    func testALeaningMapStillCoversTheScreen() {
        for s in [CGSize(width: 402, height: 874), CGSize(width: 874, height: 402)] {
            let big = ReplayForces.cover(s)
            for deg in [-ReplayForces.maxLean, 1, ReplayForces.maxLean] {
                let a = deg * .pi / 180
                for (sx, sy) in [(1.0, 1.0), (1, -1), (-1, 1), (-1, -1)] {      // each screen corner, seen from the map
                    let x = sx * s.width / 2, y = sy * s.height / 2
                    XCTAssertLessThanOrEqual(abs(x * cos(a) + y * sin(a)), big.width / 2 + 0.001)
                    XCTAssertLessThanOrEqual(abs(y * cos(a) - x * sin(a)), big.height / 2 + 0.001)
                }
            }
        }
    }

    @MainActor func testTheCameraOnlyMovesWhenAskedTo() throws {
        let player = try XCTUnwrap(FlyoverPlayer.replay(trip(corner(right: true))))
        player.seek(toFraction: 0.5)
        let plain = player.camera
        XCTAssertEqual(player.lean, 0)
        player.motion = true
        XCTAssertLessThan(player.lean, -0.5)
        player.setMode(.bird)
        XCTAssertEqual(player.lean, 0, accuracy: 0.01)
        player.setMode(.chase); player.motion = false
        XCTAssertEqual(player.lean, 0, accuracy: 0.01)
        XCTAssertEqual(player.camera.pitch, plain.pitch, accuracy: 0.01)
    }

    func testTheSkyMatchesTheSunAndTheReport() {
        func look(_ sun: Double, _ text: String, miles: Double? = nil) -> ReplayLook {
            ReplayLook(sunElevation: sun, weather: .init(t: 0, tempF: 50, text: text, visibilityMiles: miles, measured: .now))
        }
        XCTAssertEqual(ReplayLook(sunElevation: 45), look(45, "Clear"))
        XCTAssertEqual(look(45, "Clear").dark, 0)
        XCTAssertEqual(look(-30, "Clear").dark, 1)
        XCTAssertGreaterThan(look(2, "Clear").warm, 0.9)
        XCTAssertEqual(look(2, "Overcast").warm, 0)
        XCTAssertGreaterThan(look(45, "Heavy Rain").rain, look(45, "Light Rain").rain)
        XCTAssertEqual(look(45, "Showers in Vicinity").rain, 0)
        XCTAssertEqual(look(45, "Light Snow").rain, 0); XCTAssertGreaterThan(look(45, "Light Snow").snow, 0)
        XCTAssertGreaterThan(look(45, "Fog/Mist", miles: 0.25).fog, look(45, "Fog/Mist", miles: 3).fog)
    }

    func testSoundGrowsWithSpeedAndRepeatsCleanly() {
        XCTAssertEqual(ReplayMix(mph: 0), ReplayMix(mph: -5))
        XCTAssertEqual(ReplayMix(mph: 0).road, 0)
        XCTAssertGreaterThan(ReplayMix(mph: 0, rain: 1).rain, 0)          // rain is heard while waiting
        XCTAssertGreaterThan(ReplayMix(mph: 65).wind, ReplayMix(mph: 30).wind)
        for n in ReplayNoise.allCases {
            let s = n.samples(rate: 8000, seconds: 1)
            XCTAssertEqual(s.count, 8000)
            XCTAssertLessThanOrEqual(s.map(abs).max()!, 1)
            let jump = zip(s, s.dropFirst()).map { abs($0 - $1) }.max()!
            XCTAssertLessThanOrEqual(abs(s.last! - s[0]), jump * 1.5)     // no click where it repeats
        }
    }
}
