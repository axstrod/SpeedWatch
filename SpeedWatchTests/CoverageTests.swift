import XCTest
@testable import SpeedWatch

final class CoverageTests: XCTestCase {
    /// A straight line north from 37.0, -122.0, `m` metres long, a point every 10 m.
    private func line(_ m: Double, from start: Double = 0, lng: Double = -122.0) -> [[Double]] {
        stride(from: start, through: m, by: 10).map { [37.0 + $0 / 110_540, lng] }
    }

    func testFullPartialAndNone() {
        let road = line(2000)
        XCTAssertEqual(RoadCoverage.fraction(line: road, paths: [line(2000)]), 1, accuracy: 0.001)
        let half = RoadCoverage.fraction(line: road, paths: [line(1000)])
        XCTAssertEqual(half, 0.5, accuracy: 0.05)
        XCTAssertEqual(RoadCoverage.fraction(line: road, paths: []), 0)
        // A parallel road 200 m east doesn't count.
        let east = -122.0 + 200 / (111_320 * cos(37.0 * .pi / 180))
        XCTAssertEqual(RoadCoverage.fraction(line: road, paths: [line(2000, lng: east)]), 0)
    }

    func testSparsePathWithinTolerance() {
        // Trip paths keep a point every 30 m, offset 15 m from the centre line.
        let off = -122.0 + 15 / (111_320 * cos(37.0 * .pi / 180))
        let sparse = stride(from: 0.0, through: 2000, by: 30).map { [37.0 + $0 / 110_540, off] }
        XCTAssertGreaterThan(RoadCoverage.fraction(line: line(2000), paths: [sparse]), 0.95)
    }

    func testBadges() {
        func entry(_ id: String, _ types: [DriveType]) -> DriveEntry {
            DriveEntry(id: id, name: id, segment: "", survey: "sv-\(id)", types: types, pullouts: [], notes: "",
                       cautions: [], verified: "measured", sources: [])
        }
        let none = CoverageBadge.all(conquered: [], stats: [:])
        XCTAssertTrue(none.allSatisfy { !$0.earned })
        let some = CoverageBadge.all(conquered: [entry("a", [.tight]), entry("b", [.climb, .flowing])], stats: [:])
        let earned = Set(some.filter(\.earned).map(\.id))
        XCTAssertEqual(earned, ["first", "tight", "climb", "flowing"])
        XCTAssertEqual(some.first { $0.id == "five" }?.progress ?? 0, 0.4, accuracy: 0.001)
        XCTAssertEqual(some.first { $0.id == "fullset" }?.progress ?? 0, 0.6, accuracy: 0.001)
    }
}
