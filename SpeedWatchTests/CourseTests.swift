import MapKit
import XCTest
@testable import SpeedWatch

/// Custom drives: following the road, scoring, what counts, and home privacy.
final class CourseTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_790_000_000)
    private let lat0 = 37.2, lng0 = -121.9

    /// Metres east and north of a corner of San Jose.
    private func pt(_ x: Double, _ y: Double) -> [Double] {
        [lat0 + y / 111_319.5, lng0 + x / (111_319.5 * cos(lat0 * .pi / 180))]
    }

    /// Seven stretches of 600 m joined by hairpins 40 m apart: the next road
    /// over is always close enough to be mistaken for progress.
    private var switchbacks: [[Double]] {
        var out: [[Double]] = []
        for row in 0..<7 {
            let xs = row % 2 == 0 ? [0.0, 600] : [600.0, 0]
            out += xs.map { pt($0, Double(row) * 40) }
        }
        return out
    }

    private func fixes(_ line: [[Double]], mps: Double = 12, every: Double = 1, from: Double = 0, to: Double = 1) -> [CourseTracker.Fix] {
        let p = RouteProgress(points: line, maneuvers: [])
        var out: [CourseTracker.Fix] = [], d = p.total * from, t = 0.0
        while d <= p.total * to {
            let c = p.coordinate(atAlong: d)
            out.append(.init(lat: c[0], lng: c[1], mps: mps, course: p.bearing(atAlong: d), time: t0 + t, speedAccuracy: 0.5))
            d += mps * every; t += every
        }
        return out
    }

    private func run(_ t: inout CourseTracker, _ f: [CourseTracker.Fix]) -> [CourseTracker.Event] { f.compactMap { t.update($0) } }

    private func result(_ e: [CourseTracker.Event]) -> CourseTracker.Result? {
        for x in e { if case .finished(let r) = x { return r } }
        return nil
    }

    func testDrivingItAllCounts() throws {
        var t = CourseTracker(line: switchbacks)
        let e = run(&t, fixes(switchbacks))
        XCTAssertEqual(e.first, .started)
        let r = try XCTUnwrap(result(e))
        XCTAssertLessThanOrEqual(t.missed, 1)
        XCTAssertNotNil(r.smooth)
        XCTAssertEqual(r.maxMph, 12 * 2.236936, accuracy: 0.1)
        XCTAssertEqual(t.fraction, 1)
    }

    func testDriftingGPSStillCounts() {
        var t = CourseTracker(line: switchbacks)
        let f = fixes(switchbacks).enumerated().map { i, f in
            var g = f; g.lat += 0.0001 * sin(Double(i)); g.lng += 0.0001 * cos(Double(i) * 1.7); return g
        }
        XCTAssertNotNil(result(run(&t, f)))
    }

    func testShortcutUpTheHairpinsDoesNotCount() {
        // Straight up one side: passes within reach of every hairpin on that side.
        var t = CourseTracker(line: switchbacks)
        let e = run(&t, fixes([pt(0, 0), pt(0, 240), pt(0, 3000)]))
        XCTAssertNil(result(e))
    }

    func testBackwardsAndHalfDoNotCount() {
        var back = CourseTracker(line: switchbacks)
        XCTAssertNil(result(run(&back, fixes(switchbacks.reversed()))))
        var half = CourseTracker(line: switchbacks)
        XCTAssertNil(result(run(&half, fixes(switchbacks, from: 0.5))))
    }

    func testLoopStartsAndFinishesAtTheSamePlace() {
        let square = [pt(0, 0), pt(1500, 0), pt(1500, 1500), pt(0, 1500), pt(0, 0)]
        var t = CourseTracker(line: square)
        var e = run(&t, Array(fixes(square).prefix(20)))
        XCTAssertEqual(e, [.started])                 // not finished on the first lap's first yards
        e = run(&t, Array(fixes(square).dropFirst(20)))
        XCTAssertNotNil(result(e))
    }

    func testLeavingAndStartingAgain() {
        let road = [pt(0, 0), pt(6000, 0)]
        var t = CourseTracker(line: road)
        let e = run(&t, fixes(road, to: 0.3) + fixes([pt(1800, 100), pt(1800, 4000)]))
        XCTAssertEqual(e, [.started, .left])
        XCTAssertFalse(t.isRunning)
        XCTAssertEqual(run(&t, fixes(road)).first, .started)
    }

    func testShortGapsAreForgivenLongOnesAreNot() {
        let road = [pt(0, 0), pt(9000, 2000)]
        let f = fixes(road)
        var short = CourseTracker(line: road)
        XCTAssertNotNil(result(run(&short, Array(f[0..<200] + f[215...]))))
        // Skipping a kilometre and a half of a winding road isn't driving it.
        var long = CourseTracker(line: switchbacks)
        let g = fixes(switchbacks)
        XCTAssertNil(result(run(&long, Array(g[0..<100] + g[225...]))))
    }

    func testWaitingAtTheStartDoesNotAffectTheRun() throws {
        let f = fixes(switchbacks)
        var plain = CourseTracker(line: switchbacks), waited = CourseTracker(line: switchbacks)
        var parked = f[0]; parked.mps = 0
        let wait = (0..<120).map { i -> CourseTracker.Fix in var p = parked; p.time = t0 - 200 + Double(i); return p }
        let a = try XCTUnwrap(result(run(&plain, f))), b = try XCTUnwrap(result(run(&waited, wait + f)))
        XCTAssertEqual(a.smooth, b.smooth)
        XCTAssertEqual(a.movingSeconds, b.movingSeconds, accuracy: 0.1)
    }

    func testJudging() {
        func r(_ s: Double? = 85, mph: Double = 50, moving: Double = 600) -> CourseTracker.Result {
            .init(smooth: s, inputs: 20, movingSeconds: moving, maxMph: mph)
        }
        XCTAssertEqual(CourseRun.judge(r(), kind: .car, overLimit: 0, expectedSeconds: 600), .yes)
        XCTAssertEqual(CourseRun.judge(r(), kind: .motorcycle, overLimit: 0, expectedSeconds: 600), .yes)
        XCTAssertEqual(CourseRun.judge(r(), kind: .bicycle, overLimit: 0, expectedSeconds: 600), .wrongVehicle)
        XCTAssertEqual(CourseRun.judge(r(), kind: .car, overLimit: 1, expectedSeconds: 600), .speeding)
        XCTAssertEqual(CourseRun.judge(r(mph: 95), kind: .car, overLimit: 0, expectedSeconds: 600), .speeding)
        XCTAssertEqual(CourseRun.judge(r(nil), kind: .car, overLimit: 0, expectedSeconds: 600), .noScore)
        XCTAssertEqual(CourseRun.judge(r(moving: 1600), kind: .car, overLimit: 0, expectedSeconds: 600), .tooSlow)
    }

    func testPinsNearHome() {
        let home = pt(0, 0), far = pt(5000, 0)
        let trips = (0..<2).map { i in
            TripRecord(start: t0 + Double(i) * 9000, end: t0 + Double(i) * 9000 + 600, miles: 3,
                       startLat: home[0], startLng: home[1], endLat: home[0], endLng: home[1])
        }
        let near = pt(200, 100)
        let pins = [CoursePin(name: "a", lat: near[0], lng: near[1]), CoursePin(name: "b", lat: far[0], lng: far[1])]
        XCTAssertEqual(CourseMath.pinsNearHome(pins, trips: trips), [0])
        XCTAssertEqual(CourseMath.pinsNearHome(pins, trips: Array(trips.prefix(1))), [])
    }

    func testPublishRules() {
        var c = Course(name: "x", pins: [], line: [], miles: 5, corners: 10, expectedSeconds: 600)
        XCTAssertNil(CourseMath.publishProblem(c))
        c.corners = 2; XCTAssertEqual(CourseMath.publishProblem(c), .tooSimple)
        c.miles = 0.5; XCTAssertEqual(CourseMath.publishProblem(c), .tooShort)
        c.miles = 151; XCTAssertEqual(CourseMath.publishProblem(c), .tooLong)
    }

    @MainActor func testBuilderPins() {
        let b = CourseBuilder()
        func c(_ x: Double) -> CLLocationCoordinate2D { let p = pt(x, 0); return .init(latitude: p[0], longitude: p[1]) }
        XCTAssertTrue(b.add(c(0), name: "a"))
        XCTAssertFalse(b.add(c(10), name: "same place"))
        XCTAssertFalse(b.isComplete)
        XCTAssertTrue(b.add(c(1000), name: "b"))
        b.closeLoop()
        XCTAssertTrue(b.isLoop)
        XCTAssertEqual(b.pins.map(\.name), ["a", "b", "a"])
        b.closeLoop()
        XCTAssertEqual(b.pins.count, 3)
        b.removeLast()
        b.move(from: IndexSet(integer: 1), to: 0)
        XCTAssertEqual(b.pins.map(\.name), ["b", "a"])
        XCTAssertNil(b.course(named: "not routed yet"))
        for i in 2..<30 { b.add(c(Double(i) * 1000), name: "\(i)") }
        XCTAssertEqual(b.pins.count, CourseMath.maxPins)
    }

    func testPassingAPinIsNotAnArrival() {
        let p = RouteProgress(points: [pt(0, 0), pt(2000, 0)], maneuvers: [.init(along: 500, instruction: "Turn left"),
                                                                          .init(along: 2000, instruction: "Arrive at the destination")])
        let q = NavigationModel.passingThrough(p, pin: "pin 2")
        XCTAssertEqual(q.maneuvers.map(\.instruction), ["Turn left", "Continue past pin 2"])
    }

    func testServerRowsDecode() throws {
        let feed = #"[{"id":"7c0e8f6e-3e0f-4a53-9d0b-0b0a3a0f0001","local_id":null,"author":"7c0e8f6e-3e0f-4a53-9d0b-0b0a3a0f0002","handle":"a_b","name":"X y","blurb":null,"miles":10.0,"corners":40,"start_lat":37.2,"start_lng":-121.88,"away":7.0,"status":"visible","drivers":2,"record":85.1,"record_handle":null,"my_best":85,"created_at":"2026-12-29T03:00:00.123456+00:00"}]"#
        let p = try XCTUnwrap(try Community.decoder.decode([PublishedCourse].self, from: Data(feed.utf8)).first)
        XCTAssertEqual(p.record, 85.1)
        XCTAssertNil(p.localID)
        let row = #"[{"place":1,"people":2,"user_id":"7c0e8f6e-3e0f-4a53-9d0b-0b0a3a0f0002","handle":"a","car":null,"best":85.1,"best_on":"2026-12-29","is_me":true}]"#
        XCTAssertEqual(try JSONDecoder().decode([CourseBoardRow].self, from: Data(row.utf8)).first?.place, 1)
        let s = #"{"best":85.1,"place":1,"people":2,"record":true,"old_record":85.0,"mine_before":false}"#
        XCTAssertTrue(try JSONDecoder().decode(CourseBoards.Standing.self, from: Data(s.utf8)).record)
    }
}
