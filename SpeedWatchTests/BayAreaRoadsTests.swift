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

    /// The router used to drive to a pin on a side road and back (tools/cut_detours.py takes that out).
    func testLinesHaveNoDetoursAndMilesMatch() throws {
        let c = catalog
        for (id, most) in ["skaggs": 35.0, "butts-canyon": 19.5, "marshall-petaluma": 14, "mt-veeder": 11.5, "sage-canyon": 26, "pierce": 1.3,
                           "nicasio": 5, "twin-peaks": 1.3, "tesla-corral": 21] {
            let r = try XCTUnwrap(c.roads.first { $0.id == id }, id)
            XCTAssertLessThan(r.lengthMi, most, id)
        }
        let paradise = try XCTUnwrap(c.roads.first { $0.id == "paradise" })
        XCTAssertGreaterThan(paradise.lengthMi, 8, "Paradise Drive goes all the way around")
        for r in c.roads {
            let line = c.line(r)
            guard line.count > 1 else { continue }
            let m = zip(line, line.dropFirst()).reduce(0.0) {
                $0 + CLLocation(latitude: $1.0.latitude, longitude: $1.0.longitude).distance(from: CLLocation(latitude: $1.1.latitude, longitude: $1.1.longitude))
            }
            XCTAssertEqual(m / 1609.344, r.lengthMi, accuracy: 0.1 + r.lengthMi * 0.01, r.id)
        }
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
