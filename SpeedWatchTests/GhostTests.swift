import XCTest
@testable import SpeedWatch

final class GhostTests: XCTestCase {
    private func run(_ start: TimeInterval, template: String? = "tpl", scores: [Int], smooth: Int? = nil) -> RunRecord {
        var r = RunRecord(routeName: "Hicks", templateID: template, start: Date(timeIntervalSince1970: start),
                          end: Date(timeIntervalSince1970: start + 600), miles: 7, maxMph: 40, corners: scores.count,
                          camerasPassed: 0, missedTurns: 0, overLimitAlerts: 0, signalLosses: 0, cleanRunScore: 100)
        r.cornerScores = scores.enumerated().map { i, s in
            CornerScore(index: i + 1, along: Double(i) * 200 + 10, label: "left \(i + 1)", lat: 0, lng: 0, score: s)
        }
        r.smoothness = smooth
        return r
    }

    func testPicksLatestEarlierRunOfSameRoute() {
        let a = run(100, scores: [50]), b = run(200, scores: [60]), other = run(250, template: "x", scores: [1])
        let now = run(300, scores: [70])
        XCTAssertEqual(GhostComparison.previous(for: now, in: [a, b, other, now])?.id, b.id)
        XCTAssertNil(GhostComparison.previous(for: a, in: [a, b, now]))
    }

    func testCornerByCorner() {
        let before = run(100, scores: [60, 80, 70, 50], smooth: 65)
        var now = run(200, scores: [75, 78, 55, 70], smooth: 70)
        // Shift the new run's corners a little along the route: still matched.
        now.cornerScores = now.cornerScores?.map { var c = $0; c.along += 15; return c }
        let g = GhostComparison.compare(now, with: before)!
        XCTAssertEqual(g.corners.map(\.delta), [15, -2, -15, 20])
        XCTAssertEqual(g.smoother.map(\.index), [1, 4])
        XCTAssertEqual(g.rougher.map(\.index), [3])
        XCTAssertEqual(g.smoothnessDelta, 5)
        XCTAssertEqual(g.spokenSummary, "Smoother than last time on 2 of 4 corners.")
    }

    func testNoScoresNoGhost() {
        XCTAssertNil(GhostComparison.compare(run(200, scores: []), with: run(100, scores: [50])))
    }
}
