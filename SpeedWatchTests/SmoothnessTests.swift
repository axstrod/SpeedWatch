import XCTest
@testable import SpeedWatch

final class SmoothnessTests: XCTestCase {
    /// 25 Hz samples along 0…200 m with lateral g following `g(t)`.
    private func samples(_ g: (Double) -> Double) -> [SmoothnessScorer.Sample] {
        (0..<200).map { i in
            let t = Double(i) / 25
            return .init(t: t, along: Double(i), a: [g(t), 0, 0])
        }
    }

    func testSteadyCornerScoresHigherThanJerkyOne() {
        let smooth = samples { t in 0.3 * sin(t / 16 * .pi) }                       // slow build and release
        let jerky = samples { t in Int(t * 4) % 2 == 0 ? 0.4 : -0.1 }                // stabbing inputs
        let s = SmoothnessScorer.score(jerk: SmoothnessScorer.rmsJerk(smooth)!)
        let j = SmoothnessScorer.score(jerk: SmoothnessScorer.rmsJerk(jerky)!)
        XCTAssertGreaterThan(s, 85)
        XCTAssertLessThan(j, 40)
    }

    func testFilterRemovesBuzz() {
        let buzz = (0..<100).map { i in [i % 2 == 0 ? 0.05 : -0.05, 0, 0] }
        let f = SmoothnessScorer.filter(buzz)
        XCTAssertLessThan(abs(f.last![0]), 0.05)
    }

    func testCornersGetScoresAndOverallWeighsTheWorst() {
        let cues = [RunCue(along: 30, kind: .corner(direction: .left, grade: 3, tightening: false, long: false), point: [37.1, -121.8]),
                    RunCue(along: 170, kind: .corner(direction: .right, grade: 2, tightening: false, long: false), point: [37.2, -121.8]),
                    RunCue(along: 400, kind: .corner(direction: .left, grade: 4, tightening: false, long: false), point: [37.3, -121.8])]
        let s = samples { t in t < 4 ? 0.2 * sin(t) : (Int(t * 4) % 2 == 0 ? 0.4 : -0.1) }
        let scores = SmoothnessScorer.corners(cues, samples: s)
        XCTAssertEqual(scores.map(\.index), [1, 2])     // corner 3 has no samples
        XCTAssertGreaterThan(scores[0].score, scores[1].score)
        let overall = SmoothnessScorer.overall(scores)!
        XCTAssertLessThan(overall, (scores[0].score + scores[1].score) / 2 + 1)
    }
}

final class BrakeMeterTests: XCTestCase {
    func testCountsEachHardStopOnceAndKeepsPeak() {
        var b = BrakeMeter()
        let t0 = Date(timeIntervalSince1970: 0)
        // 1 Hz: cruise 20 m/s, brake at ~0.5 g for 3 s, cruise, brake again.
        let speeds: [Double] = [20, 20, 20, 15, 10, 5, 5, 5, 10, 15, 20, 20, 15, 10, 10, 10]
        for (i, v) in speeds.enumerated() { b.add(speedMps: v, at: t0.addingTimeInterval(Double(i))) }
        XCTAssertEqual(b.hardStops, 2)
        XCTAssertEqual(b.peakG, 0.5, accuracy: 0.05)
    }

    func testIgnoresGentleSlowingAndGlitches() {
        var b = BrakeMeter()
        let t0 = Date(timeIntervalSince1970: 0)
        let speeds: [Double] = [20, 19, 18, 17, 16, 30, 0, 15]   // 0.1 g, then a GPS jump
        for (i, v) in speeds.enumerated() { b.add(speedMps: v, at: t0.addingTimeInterval(Double(i))) }
        XCTAssertEqual(b.hardStops, 0)
        XCTAssertLessThan(b.peakG, 0.35)
    }
}
