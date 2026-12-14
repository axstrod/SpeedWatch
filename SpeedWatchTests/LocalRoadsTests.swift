import XCTest
@testable import SpeedWatch

@MainActor
final class LocalRoadsTests: XCTestCase {
    func testMilpitasBundleLoadsAndEveryRoadIsMeasured() {
        let a = LocalRoads.milpitas
        XCTAssertEqual(a.name, "Milpitas hills")
        XCTAssertGreaterThanOrEqual(a.roads.count, 8)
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
        XCTAssertEqual(a.ranked(.longest).first?.id, "mp-calaveras-reservoir")
        XCTAssertEqual(a.ranked(.quiet).first?.id, "mp-welch")
        XCTAssertEqual(a.ranked(.quiet).last?.traffic, 5)
        XCTAssertNotEqual(a.ranked(.twisty).first?.id, a.ranked(.straight).first?.id)
    }

    func testRoadBecomesDriveEntry() {
        let r = LocalRoads.milpitas.roads[0]
        XCTAssertEqual(r.entry.survey, r.id)
        XCTAssertEqual(r.entry.verified, "measured")
    }
}
