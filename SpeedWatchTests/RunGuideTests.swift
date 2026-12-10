import XCTest
@testable import SpeedWatch

/// Corner-level call-outs, junction discipline, GPS loss.
final class RunGuideTests: XCTestCase {
    // A straight line north from (37.25, -122.0), 2 km, points every 50 m.
    private let pts: [[Double]] = (0...40).map { [37.25 + Double($0) * 50 / 110_540, -122.0] }
    private func lat(_ m: Double) -> Double { 37.25 + m / 110_540 }
    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    private func guide() -> RunGuide {
        RunGuide(points: pts, cues: [
            RunCue(along: 500, kind: .corner(direction: .left, grade: 3, tightening: false, long: false), point: [lat(500), -122.0]),
            RunCue(along: 540, kind: .corner(direction: .right, grade: 4, tightening: true, long: false), point: [lat(540), -122.0]),
            RunCue(along: 1000, kind: .junction(instruction: "Turn right onto Skyline Blvd", road: "Skyline Blvd"), point: [lat(1000), -122.0]),
            RunCue(along: 1990, kind: .finish, point: [lat(1990), -122.0]),
        ], firstRoad: "Highway 9")
    }

    private func drive(_ g: inout RunGuide, to m: Double, speed: Double = 20, t: Double, lng: Double = -122.0) -> [RunGuide.Event] {
        g.update(lat: lat(m), lng: lng, speedMps: speed, accuracy: 5, now: t0.addingTimeInterval(t))
    }

    func testCornerCalloutsChainAndLead() {
        var g = guide()
        XCTAssertEqual(drive(&g, to: 100, t: 0), [])
        // Lead at 20 m/s is 90 m: nothing at 380 m out, callout at 420 (80 m before).
        XCTAssertEqual(drive(&g, to: 380, t: 14), [])
        XCTAssertEqual(drive(&g, to: 420, t: 16), [.callout("left 3 into right 4 tightening", pan: -0.7)])
        XCTAssertEqual(drive(&g, to: 450, t: 17), [], "said once")
        XCTAssertEqual(g.stayOn, "Highway 9")
    }

    func testCalloutPan() {
        func cue(_ d: Corner.Direction, _ g: Int) -> RunCue {
            RunCue(along: 0, kind: .corner(direction: d, grade: g, tightening: false, long: false), point: [0, 0])
        }
        XCTAssertEqual(RunGuide.pan(for: cue(.left, 1)), -1.0)
        XCTAssertEqual(RunGuide.pan(for: cue(.right, 2)), 1.0)
        XCTAssertEqual(RunGuide.pan(for: cue(.right, 4)), 0.7)
        XCTAssertEqual(RunGuide.pan(for: RunCue(along: 0, kind: .finish, point: [0, 0])), 0)
    }

    func testJunctionFarAndNearThenStayOn() {
        var g = guide()
        _ = drive(&g, to: 560, t: 0)
        let far = drive(&g, to: 640, t: 4)
        XCTAssertEqual(far.count, 1)
        XCTAssertTrue(far.first.map { if case .speak(let s) = $0 { return s.hasPrefix("In ") && s.contains("turn right onto Skyline") } else { return false } } ?? false, "\(far)")
        XCTAssertEqual(drive(&g, to: 930, t: 18), [.speak("Turn right onto Skyline Blvd")])
        _ = drive(&g, to: 1030, t: 23)
        XCTAssertEqual(g.stayOn, "Skyline Blvd")
    }

    func testCountdownUnder300Feet() {
        var g = guide()
        _ = drive(&g, to: 300, t: 0)
        XCTAssertNil(g.countdown)
        _ = drive(&g, to: 455, t: 8)
        XCTAssertNotNil(g.countdown)
        XCTAssertLessThan(g.distanceToNext ?? 999, 91.44)
        XCTAssertEqual(g.countdown ?? 0, 1 - (g.distanceToNext ?? 0) / 91.44, accuracy: 0.001)
    }

    func testMissedTurnRoutesBackToJunction() {
        var g = guide()
        _ = drive(&g, to: 900, t: 0)
        _ = drive(&g, to: 1010, t: 5)
        // Three fixes well off the line (east by ~200 m) just past the junction.
        var events: [RunGuide.Event] = []
        for k in 0..<3 { events += drive(&g, to: 1030 + Double(k) * 10, t: 30 + Double(k), lng: -121.9977) }
        XCTAssertTrue(events.contains(.chime), "\(events)")
        XCTAssertTrue(events.contains(.missedTurn(target: [lat(1000), -122.0], name: "Skyline Blvd")), "\(events)")
        XCTAssertEqual(g.missedTurns, 1)
    }

    func testGpsLossFreezesAndResumesSilently() {
        var g = guide()
        _ = drive(&g, to: 200, t: 0)
        XCTAssertEqual(g.tick(now: t0.addingTimeInterval(3)), [])
        XCTAssertEqual(g.tick(now: t0.addingTimeInterval(7)), [.signalLost, .speak("Signal lost")])
        XCTAssertTrue(g.frozen)
        XCTAssertEqual(g.tick(now: t0.addingTimeInterval(9)), [], "announced once")
        let back = drive(&g, to: 260, t: 10)
        XCTAssertFalse(g.frozen)
        XCTAssertFalse(back.contains(.speak("Signal lost")))
    }

    func testFinish() {
        var g = guide()
        _ = drive(&g, to: 1900, t: 0)
        let e = drive(&g, to: 1995, t: 5)
        XCTAssertTrue(e.contains(.arrived), "\(e)")
    }

    func testRoadNameParsing() {
        XCTAssertEqual(RunGuide.roadName(in: "Turn right onto Skyline Blvd"), "Skyline Blvd")
        XCTAssertEqual(RunGuide.roadName(in: "Keep left on CA-9"), "CA-9")
        XCTAssertEqual(RunGuide.roadName(in: "Make a U-turn"), "")
    }

    func testCleanRunScore() {
        XCTAssertEqual(RunRecord.score(missedTurns: 0, overLimit: 0, signalLosses: 0), 100)
        XCTAssertEqual(RunRecord.score(missedTurns: 1, overLimit: 1, signalLosses: 1), 71)
    }

    func testTemplatesAreComplete() {
        XCTAssertEqual(RouteTemplates.all.count, 11)
        for t in RouteTemplates.all {
            XCTAssertGreaterThanOrEqual(t.waypoints.count, 2, t.name)
            XCTAssertTrue(t.waypoints.allSatisfy { abs($0.lat) > 30 && abs($0.lng) > 100 }, t.name)   // roads list may be empty for catalogue-only roads
        }
    }
}

extension RunGuideTests {
    func testNoSignalLossWhileStopped() {
        var g = RunGuide(points: (0...40).map { [37.25 + Double($0) * 50 / 110_540, -122.0] },
                         cues: [], firstRoad: "Hicks Rd")
        let t0 = Date(timeIntervalSince1970: 2_000_000)
        _ = g.update(lat: 37.2501, lng: -122.0, speedMps: 0, accuracy: 5, now: t0)
        XCTAssertEqual(g.tick(now: t0.addingTimeInterval(30)), [], "parked at a light: no 'signal lost'")
        XCTAssertFalse(g.frozen)
    }
}
