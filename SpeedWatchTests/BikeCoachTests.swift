import XCTest
@testable import SpeedWatch

final class BikeCoachTests: XCTestCase {
    private let net = BikeNetwork.load()

    /// North 60 m, a tight right-hand hairpin (r = 5 m), then south 60 m.
    private func hairpin() -> [[Double]] {
        let o: [Double] = [37.0, -122.06]
        let ky = 110_540.0
        let kx: Double = 111_320.0 * cos(37.0 * Double.pi / 180.0)
        var xy: [(Double, Double)] = []
        for i in 0...12 { xy.append((0.0, Double(i) * 5.0)) }
        for k in 1...12 {
            let a: Double = Double.pi - Double(k) * Double.pi / 12.0   // centre (5, 60), sweeping clockwise
            xy.append((5.0 + 5.0 * cos(a), 60.0 + 5.0 * sin(a)))
        }
        for i in 1...12 { xy.append((10.0, 60.0 - Double(i) * 5.0)) }
        return xy.map { p in [o[0] + p.1 / ky, o[1] + p.0 / kx] }
    }

    func testHairpinIsASwitchbackRight() {
        let cues = BikeCoachMath.corners(hairpin())
        XCTAssertEqual(cues.count, 1, "\(cues)")
        XCTAssertEqual(cues.first?.kind, .switchback)
        XCTAssertEqual(cues.first?.side, .right)
        XCTAssertEqual(cues.first?.text, "Switchback right")
        XCTAssertEqual(cues.first?.reversed(length: 130).side, .left, "ridden the other way it's a left")
    }

    func testStraightLineHasNoCues() {
        let line: [[Double]] = (0...40).map { i in [37.0 + Double(i) * 5.0 / 110_540.0, -122.06] }
        XCTAssertTrue(BikeCoachMath.corners(line).isEmpty)
    }

    func testEmmaHasSwitchbacks() throws {
        let emma = try XCTUnwrap(net.trails.first { $0.name == "Emma McCrary Trail" })
        let line = try XCTUnwrap(emma.lines.max { $0.count < $1.count })
        let cues = BikeCoachMath.corners(line)
        XCTAssertGreaterThan(cues.filter { $0.kind == .switchback }.count, 3)
    }

    func testSteepFromProfile() {
        // flat 100 m, then 30 % down for 40 m
        let prof: [[Double]] = [[0, 500], [100 / 1609.344, 500], [120 / 1609.344, 480.3], [140 / 1609.344, 460.6]]
        let s = BikeCoachMath.steeps(profile: prof, lengthM: 140)
        XCTAssertEqual(s.count, 1)
        XCTAssertEqual(s.first?.atM ?? 0, 100, accuracy: 1)
    }

    @MainActor
    func testLiveCallsAheadAndLearnsJumps() throws {
        let d = try XCTUnwrap(UserDefaults(suiteName: "BikeCoachTest"))
        d.removePersistentDomain(forName: "BikeCoachTest")
        var said: [String] = []
        let coach = BikeCoach(defaults: d) { text, _ in said.append(text) }
        coach.availableOverride = true
        coach.enabled = true
        let emma = try XCTUnwrap(net.trails.first { $0.name == "Emma McCrary Trail" })
        let line = try XCTUnwrap(emma.lines.max { $0.count < $1.count })
        let pts = BikeRideMath.densify(line, every: 8)
        coach.rideStarted()
        for p in pts { coach.update(lat: p[0], lng: p[1], speed: 5, trails: net.trails) }
        XCTAssertTrue(said.contains("On Emma McCrary Trail"), "\(said)")
        XCTAssertGreaterThan(said.filter { $0.hasPrefix("Switchback") }.count, 3, "\(said)")
        let n = said.count
        // Same lap again from the top: nothing repeats until a new ride.
        for p in pts { coach.update(lat: p[0], lng: p[1], speed: 5, trails: net.trails) }
        XCTAssertEqual(said.count, n)

        // A learned jump is called on the next lap.
        let mid = pts[pts.count / 2]
        coach.learnJump(trailID: emma.id, lat: mid[0], lng: mid[1], seconds: 0.4)
        XCTAssertEqual(coach.jumpSpots.count, 1)
        coach.rideEnded(); coach.rideStarted(); said = []
        for p in pts { coach.update(lat: p[0], lng: p[1], speed: 5, trails: net.trails) }
        XCTAssertTrue(said.contains("Jump"), "\(said)")

        // Ridden backwards, a cue's side flips.
        coach.rideEnded(); coach.rideStarted(); said = []
        for p in pts.reversed() { coach.update(lat: p[0], lng: p[1], speed: 5, trails: net.trails) }
        XCTAssertGreaterThan(said.count, 3)

        // Voice off (music on): no speech, the phone buzzes instead and the call still shows.
        var buzzes = 0
        coach.buzz = { buzzes += 1 }
        coach.voiceOn = false
        coach.rideEnded(); coach.rideStarted(); said = []
        for p in pts { coach.update(lat: p[0], lng: p[1], speed: 5, trails: net.trails) }
        XCTAssertTrue(said.isEmpty)
        XCTAssertGreaterThan(buzzes, 3)
        XCTAssertNotNil(coach.lastCue)
        coach.voiceOn = true

        coach.enabled = false
        coach.rideEnded(); coach.rideStarted(); said = []
        for p in pts { coach.update(lat: p[0], lng: p[1], speed: 5, trails: net.trails) }
        XCTAssertTrue(said.isEmpty, "off means silent")
        d.removePersistentDomain(forName: "BikeCoachTest")
    }
}
