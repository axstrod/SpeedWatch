import XCTest
@testable import SpeedWatch

final class AlertEngineTests: XCTestCase {
    // A north-south zone ~220 m long through (37.33, -121.89), northbound, 35 mph.
    let lat0 = 37.33, lng0 = -121.89
    lazy var zoneN = Zone(heading: 0, bearing: 0, speedLimitMph: 35,
                          line: [[lat0 - 0.001, lng0], [lat0, lng0], [lat0 + 0.001, lng0]])
    lazy var cam = Camera(id: "T1", street: "Test Ave", segment: "Test", district: 1,
                          headings: [0], speedLimitMph: 35, lat: lat0, lng: lng0,
                          zones: [zoneN], source: "test")

    /// Metres → degrees at this latitude.
    func north(_ m: Double) -> Double { lat0 + m / 111_320 }
    func east(_ m: Double) -> Double { lng0 + m / (111_320 * cos(lat0 * .pi / 180)) }

    func fix(northM: Double = -200, eastM: Double = 0, course: Double = 0, mph: Double = 30) -> AlertEngine.Fix {
        .init(lat: north(northM), lng: east(eastM), course: course, speed: mph / AlertEngine.mpsToMph)
    }

    let t0 = Date(timeIntervalSince1970: 1_000_000)

    // MARK: Geometry

    func testDistanceToPointOnLineIsZero() {
        XCTAssertEqual(AlertEngine.meters(lat: lat0, lng: lng0, to: zoneN.line), 0, accuracy: 0.01)
        XCTAssertEqual(AlertEngine.meters(lat: north(50), lng: lng0, to: zoneN.line), 0, accuracy: 0.01)
    }

    func testPerpendicularOffset() {
        XCTAssertEqual(AlertEngine.meters(lat: lat0, lng: east(30), to: zoneN.line), 30, accuracy: 0.2)
        XCTAssertEqual(AlertEngine.meters(lat: north(20), lng: east(-12.5), to: zoneN.line), 12.5, accuracy: 0.2)
    }

    func testBeyondEndMeasuresToEndpoint() {
        // 111 m past the north end along the axis, 0 offset.
        let d = AlertEngine.meters(lat: north(111.32 + 100), lng: lng0, to: zoneN.line)
        XCTAssertEqual(d, 100, accuracy: 0.5)
    }

    // MARK: Decision

    func testFar500mStaysSilent() {
        var s = AlertEngine.State()
        XCTAssertNil(AlertEngine.evaluate(fix: fix(northM: -611), near: [cam], state: &s, now: t0)) // 500 m from south end
        XCTAssertNil(AlertEngine.evaluate(fix: fix(northM: 0, eastM: 500), near: [cam], state: &s, now: t0))
    }

    func testHeading30OffFires() {
        var s = AlertEngine.State()
        XCTAssertNotNil(AlertEngine.evaluate(fix: fix(course: 30), near: [cam], state: &s, now: t0))
    }

    func testHeading60OffDoesNotFire() {
        var s = AlertEngine.State()
        XCTAssertNil(AlertEngine.evaluate(fix: fix(course: 60), near: [cam], state: &s, now: t0))
        XCTAssertNil(AlertEngine.evaluate(fix: fix(course: 180), near: [cam], state: &s, now: t0))
    }

    func testHeadingWrap350vs10() {
        XCTAssertTrue(AlertEngine.headingMatches(350, [10]))
        XCTAssertTrue(AlertEngine.headingMatches(10, [350]))
        XCTAssertFalse(AlertEngine.headingMatches(300, [10]))
        var s = AlertEngine.State()
        XCTAssertNotNil(AlertEngine.evaluate(fix: fix(course: 350), near: [cam], state: &s, now: t0))
    }

    func testStationaryCourseDoesNotFilter() {
        XCTAssertTrue(AlertEngine.headingMatches(-1, [90]))
    }

    func testSecondFixInsideBandStaysSilent() {
        var s = AlertEngine.State()
        XCTAssertNotNil(AlertEngine.evaluate(fix: fix(northM: -200), near: [cam], state: &s, now: t0))
        XCTAssertNil(AlertEngine.evaluate(fix: fix(northM: -100), near: [cam], state: &s, now: t0 + 30))
        XCTAssertNil(AlertEngine.evaluate(fix: fix(northM: 0), near: [cam], state: &s, now: t0 + 60))
        // Stationary at the edge of the band: no repeat.
        for i in 0..<10 {
            XCTAssertNil(AlertEngine.evaluate(fix: fix(northM: -350, course: -1, mph: 0), near: [cam], state: &s,
                                              now: t0 + 100 + Double(i) * 30))
        }
    }

    func testExitPast400ThenReturnFiresAgain() {
        var s = AlertEngine.State()
        XCTAssertNotNil(AlertEngine.evaluate(fix: fix(northM: -200), near: [cam], state: &s, now: t0))
        XCTAssertNil(AlertEngine.evaluate(fix: fix(northM: 600), near: [cam], state: &s, now: t0 + 60)) // >400 m past
        XCTAssertNotNil(AlertEngine.evaluate(fix: fix(northM: -200), near: [cam], state: &s, now: t0 + 120))
    }

    func testMinGapBetweenAlerts() {
        var s = AlertEngine.State()
        XCTAssertNotNil(AlertEngine.evaluate(fix: fix(northM: -200), near: [cam], state: &s, now: t0))
        XCTAssertNil(AlertEngine.evaluate(fix: fix(northM: 600), near: [cam], state: &s, now: t0 + 5))
        XCTAssertNil(AlertEngine.evaluate(fix: fix(northM: -200), near: [cam], state: &s, now: t0 + 10),
                     "inside the 20 s gap")
    }

    func testOverLimitEscalates() {
        var s = AlertEngine.State()
        guard case .overLimit(_, _, let mph)? = AlertEngine.evaluate(fix: fix(mph: 50), near: [cam], state: &s, now: t0)
        else { return XCTFail("expected overLimit") }
        XCTAssertEqual(mph, 50, accuracy: 0.01)
        var s2 = AlertEngine.State()
        guard case .approach? = AlertEngine.evaluate(fix: fix(mph: 45.9), near: [cam], state: &s2, now: t0)
        else { return XCTFail("just under the 46 mph threshold: plain approach") }
    }

    func testNilLimitStillFiresApproach() {
        let z = Zone(heading: 0, bearing: 0, speedLimitMph: nil, line: zoneN.line)
        let c = Camera(id: "T2", street: "No Limit Rd", segment: "", district: 1, headings: [0],
                       speedLimitMph: nil, lat: lat0, lng: lng0, zones: [z], source: "test")
        var s = AlertEngine.State()
        guard case .approach? = AlertEngine.evaluate(fix: fix(mph: 90), near: [c], state: &s, now: t0)
        else { return XCTFail("nil limit must still alert on approach") }
    }

    func testUTurnArmsOppositeDirection() {
        let zoneS = Zone(heading: 180, bearing: 180, speedLimitMph: 35, line: zoneN.line.reversed())
        let c = Camera(id: "T3", street: "Two Way", segment: "", district: 1, headings: [0, 180],
                       speedLimitMph: 35, lat: lat0, lng: lng0, zones: [zoneN, zoneS], source: "test")
        var s = AlertEngine.State()
        guard case .approach(_, let z1)? = AlertEngine.evaluate(fix: fix(northM: -200, course: 0), near: [c], state: &s, now: t0)
        else { return XCTFail() }
        XCTAssertEqual(z1.bearing, 0)
        guard case .approach(_, let z2)? = AlertEngine.evaluate(fix: fix(northM: 50, course: 180), near: [c], state: &s, now: t0 + 30)
        else { return XCTFail("U-turn should fire the southbound zone") }
        XCTAssertEqual(z2.bearing, 180)
    }

    func testStationaryAtTwoWayCameraAlertsOnce() {
        let zoneS = Zone(heading: 180, bearing: 180, speedLimitMph: 35, line: zoneN.line.reversed())
        let c = Camera(id: "T4", street: "Two Way", segment: "", district: 1, headings: [0, 180],
                       speedLimitMph: 35, lat: lat0, lng: lng0, zones: [zoneN, zoneS], source: "test")
        var s = AlertEngine.State()
        XCTAssertNotNil(AlertEngine.evaluate(fix: fix(northM: -150, course: -1, mph: 0), near: [c], state: &s, now: t0))
        for i in 1...10 {
            XCTAssertNil(AlertEngine.evaluate(fix: fix(northM: -150, course: -1, mph: 0), near: [c], state: &s,
                                              now: t0 + Double(i) * 30), "repeat at \(i)")
        }
    }

    func testParallelStreetSameHeadingIsOutsideRadius() {
        var s = AlertEngine.State()
        XCTAssertNil(AlertEngine.evaluate(fix: fix(northM: 0, eastM: 260), near: [cam], state: &s, now: t0))
    }

    func testSpeechDiffersForOverLimit() {
        let a = AlertPlayer.text(for: .approach(cam, zoneN))
        let o = AlertPlayer.text(for: .overLimit(cam, zoneN, 52))
        XCTAssertNotEqual(a, o)
        XCTAssertTrue(o.contains("Slow down"))
        XCTAssertEqual(AlertPlayer.text(for: .approach(Camera(id: "x", street: "", segment: "", district: 1, headings: [],
            speedLimitMph: nil, lat: 0, lng: 0, zones: [], source: ""), Zone(heading: 0, bearing: 0, speedLimitMph: nil, line: []))),
            "Speed camera ahead")
    }

    func testFineTiers() {
        XCTAssertNil(cam.fine(for: 45))
        XCTAssertEqual(cam.fine(for: 46), 50)
        XCTAssertEqual(cam.fine(for: 50), 50)
        XCTAssertEqual(cam.fine(for: 51), 100)
        XCTAssertEqual(cam.fine(for: 60), 100)
        XCTAssertEqual(cam.fine(for: 61), 200)
        XCTAssertEqual(cam.fine(for: 100), 500)
    }
}
