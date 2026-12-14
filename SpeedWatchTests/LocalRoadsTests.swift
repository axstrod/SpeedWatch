import XCTest
@testable import SpeedWatch

@MainActor
final class LocalRoadsTests: XCTestCase {
    func testMilpitasBundleLoadsAndEveryRoadIsMeasured() {
        let a = LocalRoads.milpitas
        XCTAssertEqual(a.name, "Milpitas hills")
        XCTAssertGreaterThanOrEqual(a.roads.count, 15)
        for r in a.roads {
            XCTAssertNotNil(a.shapes[r.id], "\(r.id) has no line")
            XCTAssertGreaterThan(a.line(r).count, 10, r.id)
            XCTAssertTrue((1...5).contains(r.traffic), r.id)
            XCTAssertEqual(a.geometry[r.id]?.elevations.count, 100, r.id)
        }
    }

    func testRankingsAreOrdered() {
        let a = LocalRoads.milpitas
        for s in LocalSort.allCases {
            let v = a.ranked(s).map { a.value($0, s) }
            XCTAssertEqual(v, v.sorted(by: >), s.rawValue)
        }
        XCTAssertEqual(a.ranked(.longest).first?.id, "mp-calaveras-full")
        XCTAssertEqual(a.ranked(.quiet).first?.id, "mp-welch")
        XCTAssertEqual(a.ranked(.quiet).last?.traffic, 5)
        XCTAssertNotEqual(a.ranked(.twisty).first?.id, a.ranked(.straight).first?.id)
    }

    func testDenoiseDropsWobbleButKeepsRealClimb() {
        let wobble: [Double] = [100, 103, 99, 130, 100, 102]
        XCTAssertEqual(Set(LocalRoads.denoised(wobble)), [100])
        let climb: [Double] = [100, 110, 120, 130]
        XCTAssertEqual(LocalRoads.denoised(climb), climb)
        // Sierra Rd climbs roughly 1,800-1,900 ft bottom to top.
        let a = LocalRoads.milpitas
        let sierra = a.road("mp-sierra")!
        XCTAssertEqual(a.shapes[sierra.id]!.climbFt!, 1_880, accuracy: 150)
        XCTAssertGreaterThan(a.gradePct(sierra)!, 5)
    }

    func testRoadBecomesDriveEntry() {
        let r = LocalRoads.milpitas.roads[0]
        XCTAssertEqual(r.entry.survey, r.id)
        XCTAssertEqual(r.entry.verified, "measured")
    }
}
