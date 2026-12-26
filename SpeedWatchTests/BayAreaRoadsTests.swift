import CoreLocation
import XCTest
@testable import SpeedWatch

@MainActor
final class BayAreaRoadsTests: XCTestCase {
    private var catalog: BayAreaRoads { BayAreaRoads.shared }

    func testCatalogCoversTheBayAreaWithLines() {
        let c = catalog
        XCTAssertGreaterThanOrEqual(c.roads.count, 100)
        XCTAssertEqual(Set(c.roads.map(\.id)).count, c.roads.count, "ids are unique")
        for region in ["Marin", "Sonoma", "Napa", "East Bay", "San Francisco", "Peninsula", "South Bay", "Santa Cruz Mtns"] {
            XCTAssertTrue(c.regions.contains(region), "missing \(region)")
        }
        let withLines = c.roads.filter { c.line($0).count > 1 }.count
        XCTAssertGreaterThanOrEqual(Double(withLines) / Double(c.roads.count), 0.9, "most roads have a traced line")
    }

    func testEveryMoodListsTenToTwentyRoads() {
        let c = catalog
        for m in RoadMood.allCases {
            let n = c.roads(for: m).count
            XCTAssertTrue((10...20).contains(n), "\(m.rawValue) lists \(n)")
        }
    }

    /// Free users get the same five roads per mood as curvecrew.com.
    func testFreePreviewHasFiveRoadsForEveryMood() {
        let c = catalog
        for m in RoadMood.allCases {
            let five = c.preview(for: m)
            XCTAssertEqual(five.count, 5, m.rawValue)
            XCTAssertEqual(Set(five.map(\.id)).count, 5, m.rawValue)
            XCTAssertTrue(five.allSatisfy { $0.moods.contains(m) && c.isPreview($0.id) && c.line($0).count > 1 }, m.rawValue)
        }
        XCTAssertEqual(c.preview(for: .twisty).map(\.id), ["h9", "oldlahonda", "kings", "pagemill", "skaggs"])
        XCTAssertTrue(c.roads.contains { !c.isPreview($0.id) })
    }

    func testNightQueryPrefersQuietOpenTwistyRoads() {
        let q = RoadQuery.parse("I want fast, windy roads, with minimal traffic, and low pedestrian count at night")
        XCTAssertTrue(q.night)
        XCTAssertGreaterThan(q.twisty, 0)
        XCTAssertGreaterThan(q.flow, 0)
        XCTAssertLessThan(q.traffic, 0)
        XCTAssertLessThan(q.peds, 0)
        let picks = q.rank(catalog, origin: nil, limit: 10)
        XCTAssertFalse(picks.isEmpty)
        XCTAssertTrue(picks.allSatisfy { $0.night != .gated }, "no gated park roads at night")
        XCTAssertTrue(picks.prefix(5).allSatisfy { $0.traffic <= 2 && $0.peds <= 2 })
    }

    func testRegionAndCoastWords() {
        let q = RoadQuery.parse("calm coastal drive in Marin")
        XCTAssertEqual(q.regions, ["Marin"])
        XCTAssertTrue(q.moods.contains(.coast))
        let picks = q.rank(catalog, origin: nil, limit: 5)
        XCTAssertTrue(picks.allSatisfy { $0.region == "Marin" })
        XCTAssertTrue(picks.first?.moods.contains(.coast) ?? false)
    }
}
