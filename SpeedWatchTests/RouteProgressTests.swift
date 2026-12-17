import XCTest
@testable import SpeedWatch

final class RouteProgressTests: XCTestCase {
    let lat0 = 37.30, lng0 = -121.90
    func east(_ m: Double) -> Double { lng0 + m / (111_320 * cos(lat0 * .pi / 180)) }
    func north(_ m: Double) -> Double { lat0 + m / 111_320 }

    /// A straight 2 km route heading east, with turns at 1000 m and 1800 m.
    func makeRoute() -> RouteProgress {
        let pts = stride(from: 0.0, through: 2000, by: 100).map { [lat0, east($0)] }
        return RouteProgress(points: pts, maneuvers: [
            .init(along: 1000, instruction: "Turn left onto A St"),
            .init(along: 1800, instruction: "Turn right onto B St"),
        ])
    }

    func drive(_ r: inout RouteProgress, from a: Double, to b: Double, step: Double = 10,
               offsetNorth: Double = 0, t0: Date = Date(timeIntervalSince1970: 0)) -> [RouteProgress.Event] {
        var out: [RouteProgress.Event] = []
        var x = a, t = t0
        while x <= b {
            out += r.update(.init(lat: north(offsetNorth), lng: east(x)), now: t)
            x += step; t += 1
        }
        return out
    }

    func testTotalLengthAndProjection() {
        var r = makeRoute()
        XCTAssertEqual(r.total, 2000, accuracy: 2)
        _ = r.update(.init(lat: north(20), lng: east(750)))
        XCTAssertEqual(r.along, 750, accuracy: 1)
        XCTAssertEqual(r.offset, 20, accuracy: 0.5)
        XCTAssertEqual(r.distanceToNext ?? 0, 250, accuracy: 1)
    }

    func testAnnouncementsInOrderOncePerTier() {
        var r = makeRoute()
        let events = drive(&r, from: 0, to: 2000)
        let spoken = events.compactMap { if case .speak(let s) = $0 { s } else { nil } }
        XCTAssertEqual(spoken, [
            "In three quarters of a mile, turn left onto A St",
            "In a quarter mile, turn left onto A St",
            "Turn left onto A St",
            // 800 m gap: the far tier is skipped for the second turn.
            "In a quarter mile, turn right onto B St",
            "Turn right onto B St",
        ])
        XCTAssertEqual(events.last, .arrived)
        XCTAssertTrue(r.arrived)
    }

    func testOpeningAnnouncementIsNotRepeated() {
        var r = RouteProgress(points: (0...10).map { [lat0, east(Double($0) * 100)] }, maneuvers: [
            .init(along: 20, instruction: "Turn left onto Silva Ave"),
            .init(along: 1000, instruction: "Arrive"),
        ])
        XCTAssertEqual(r.openingAnnouncement(), "Turn left onto Silva Ave")
        let spoken = drive(&r, from: 0, to: 30).compactMap { if case .speak(let s) = $0 { s } else { nil } }
        XCTAssertFalse(spoken.contains("Turn left onto Silva Ave"))

        var far = makeRoute()
        XCTAssertEqual(far.openingAnnouncement(), "In three quarters of a mile, turn left onto A St")
        let next = drive(&far, from: 0, to: 950).compactMap { if case .speak(let s) = $0 { s } else { nil } }
        XCTAssertEqual(next, ["In a quarter mile, turn left onto A St", "Turn left onto A St"])
    }

    func testNoRepeatWhenStationary() {
        var r = makeRoute()
        _ = drive(&r, from: 0, to: 700)
        var again: [RouteProgress.Event] = []
        for i in 0..<20 { again += r.update(.init(lat: lat0, lng: east(700)), now: Date(timeIntervalSince1970: 1000 + Double(i))) }
        XCTAssertEqual(again, [])
    }

    func testOffRouteTriggersRerouteAfterThreeFixesWithCooldown() {
        var r = makeRoute()
        _ = drive(&r, from: 0, to: 300)
        let t = Date(timeIntervalSince1970: 500)
        XCTAssertEqual(r.update(.init(lat: north(80), lng: east(310)), now: t), [])
        XCTAssertEqual(r.update(.init(lat: north(90), lng: east(320)), now: t + 1), [])
        XCTAssertEqual(r.update(.init(lat: north(100), lng: east(330)), now: t + 2), [.reroute])
        // Still off route but inside the cooldown: no second reroute yet.
        for i in 3..<10 {
            XCTAssertEqual(r.update(.init(lat: north(100), lng: east(330)), now: t + Double(i)), [])
        }
        XCTAssertEqual(r.update(.init(lat: north(100), lng: east(330)), now: t + 20), [.reroute])
    }

    func testBriefGPSJumpDoesNotReroute() {
        var r = makeRoute()
        _ = drive(&r, from: 0, to: 300)
        XCTAssertEqual(r.update(.init(lat: north(120), lng: east(310))), [])
        XCTAssertEqual(r.update(.init(lat: north(2), lng: east(320))), [])
        XCTAssertEqual(r.update(.init(lat: north(120), lng: east(330))), [])
        XCTAssertEqual(r.update(.init(lat: north(110), lng: east(340))), [])
    }

    func testDistanceFormatting() {
        XCTAssertEqual(RouteProgress.spokenDistance(1609), "1 mile")
        XCTAssertEqual(RouteProgress.spokenDistance(5 * 1609), "5 miles")
        XCTAssertEqual(RouteProgress.spokenDistance(400), "a quarter mile")
        XCTAssertEqual(RouteProgress.spokenDistance(800), "half a mile")
        XCTAssertEqual(RouteProgress.spokenDistance(150), "500 feet")
        XCTAssertEqual(RouteProgress.shortDistance(150), "500 ft")
        XCTAssertEqual(RouteProgress.shortDistance(1609.344 * 2.34), "2.3 mi")
    }

    func testManeuverIcons() {
        XCTAssertEqual(maneuverIcon("Turn left onto Main St"), "arrow.turn.up.left")
        XCTAssertEqual(maneuverIcon("Turn right onto Main St"), "arrow.turn.up.right")
        XCTAssertEqual(maneuverIcon("Keep left at the fork"), "arrow.up.left")
        XCTAssertEqual(maneuverIcon("Take exit 12 toward San Jose"), "arrow.up.right")
        XCTAssertEqual(maneuverIcon("Make a U-turn"), "arrow.uturn.left")
        XCTAssertEqual(maneuverIcon("Arrive at the destination"), "mappin.circle.fill")
        XCTAssertEqual(maneuverIcon("Continue onto I-280"), "arrow.up")
    }

    // MARK: Map drawing (traveled vs ahead, heading-up)

    func testSplitMeetsAtCutPoint() {
        let r = makeRoute()
        let (done, ahead) = r.split(atAlong: 750)
        XCTAssertEqual(done.first!, r.points.first!)
        XCTAssertEqual(ahead.last!, r.points.last!)
        XCTAssertEqual(done.last!, ahead.first!)
        XCTAssertEqual(done.last![1], east(750), accuracy: 1e-7)
        XCTAssertEqual(done.count + ahead.count, r.points.count + 2)
    }

    func testSplitAtEnds() {
        let r = makeRoute()
        XCTAssertEqual(r.split(atAlong: -5).traveled.count, 2)
        XCTAssertEqual(r.split(atAlong: 99_999).ahead.count, 2)
    }

    func testBearingFollowsTheLine() {
        // East-west route: bearing 90. A route north then east turns 0 -> 90.
        XCTAssertEqual(makeRoute().bearing(atAlong: 500), 90, accuracy: 0.5)
        let pts = [[lat0, lng0], [north(500), lng0], [north(500), east(500)]]
        let r = RouteProgress(points: pts, maneuvers: [])
        XCTAssertEqual(r.bearing(atAlong: 100), 0, accuracy: 0.5)
        XCTAssertEqual(r.bearing(atAlong: 700), 90, accuracy: 0.5)
        XCTAssertEqual(r.bearing(atAlong: 999), 90, accuracy: 0.5)   // at the very end: last stretch
        XCTAssertEqual(RouteProgress.bearing([lat0, east(10)], [lat0, lng0]), 270, accuracy: 0.5)
    }
}
