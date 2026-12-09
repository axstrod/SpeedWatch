import XCTest
@testable import SpeedWatch

final class FlyoverPathTests: XCTestCase {
    let lat0 = 37.30, lng0 = -121.90
    func east(_ m: Double) -> Double { lng0 + m / (111_320 * cos(lat0 * .pi / 180)) }
    func north(_ m: Double) -> Double { lat0 + m / 111_320 }

    /// 1 km east, then 1 km north.
    lazy var path = FlyoverPath(points: [[lat0, lng0], [lat0, east(1000)], [north(1000), east(1000)]],
                                maneuvers: [.init(along: 1000, instruction: "Turn left onto Hicks Rd")])

    func testLengthAndInterpolation() {
        XCTAssertEqual(path.total, 2000, accuracy: 2)
        let p = path.point(at: 500)
        XCTAssertEqual(p[0], lat0, accuracy: 1e-9)
        XCTAssertEqual(p[1], east(500), accuracy: 1e-6)
        XCTAssertEqual(path.point(at: -50), [lat0, lng0])
        XCTAssertEqual(path.point(at: 99_999)[0], north(1000), accuracy: 1e-9)
    }

    func testHeadingFollowsTheRoadAndTurnsSmoothly() {
        XCTAssertEqual(path.pose(at: 300).heading, 90, accuracy: 1)      // east
        XCTAssertEqual(path.pose(at: 1500).heading, 0, accuracy: 1)      // north
        let mid = path.pose(at: 1000).heading                            // blending through the corner
        XCTAssertGreaterThan(mid, 10); XCTAssertLessThan(mid, 80)
        XCTAssertEqual(path.pose(at: 2000).heading, 0, accuracy: 1)      // end keeps the last direction
    }

    func testUpcomingManeuver() {
        let u = path.upcoming(after: 400)
        XCTAssertEqual(u?.0.instruction, "Turn left onto Hicks Rd")
        XCTAssertEqual(u?.1 ?? 0, 600, accuracy: 0.1)
        XCTAssertNil(path.upcoming(after: 1200))
    }

    @MainActor
    func testPlayerSeek() {
        let player = FlyoverPlayer(path: path, destinationName: "Mt Umunhum")
        player.seek(toFraction: 0.5)
        XCTAssertEqual(player.along, path.total / 2, accuracy: 0.01)
        XCTAssertEqual(player.camera.heading, FlyoverPlayer.camera(for: path, at: path.total / 2, mode: .chase).heading, accuracy: 0.01)
        XCTAssertFalse(player.finished)
        player.seek(toFraction: 2)
        XCTAssertTrue(player.finished)
    }

    @MainActor
    func testDriverViewLooksDownTheRoad() {
        let player = FlyoverPlayer(path: path, destinationName: "Mt Umunhum")
        player.seek(toFraction: 0.2)                     // 400 m along the eastbound leg
        player.setMode(.driver)
        XCTAssertEqual(player.camera.heading, 90, accuracy: 1)
        XCTAssertEqual(player.camera.distance, 260, accuracy: 0.1)
        XCTAssertEqual(player.camera.centerCoordinate.longitude, east(650), accuracy: 1e-5)
    }

    @MainActor
    func testBacksideIsCloseAndBirdIsHigh() {
        let player = FlyoverPlayer(path: path, destinationName: "Mt Umunhum")
        player.seek(toFraction: 0.2)
        player.setMode(.chase)
        XCTAssertLessThan(player.camera.distance, 300)
        XCTAssertEqual(player.camera.heading, 90, accuracy: 1)
        player.setMode(.bird)
        XCTAssertGreaterThan(player.camera.distance, 1000)
        XCTAssertLessThan(player.camera.pitch, 45)
        XCTAssertEqual(FlyoverPlayer.Mode.allCases.map(\.title), ["First person", "Backside", "Bird view"])
    }
}
