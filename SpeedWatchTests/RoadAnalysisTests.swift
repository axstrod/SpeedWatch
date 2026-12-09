import CoreLocation
import XCTest
@testable import SpeedWatch

final class RoadAnalysisTests: XCTestCase {
    private let origin = CLLocationCoordinate2D(latitude: 37.25, longitude: -122.0)

    /// Metres (east, north) from the origin to a coordinate.
    private func at(_ x: Double, _ y: Double) -> CLLocationCoordinate2D {
        .init(latitude: origin.latitude + y / 110_540,
              longitude: origin.longitude + x / (111_320 * cos(origin.latitude * .pi / 180)))
    }

    /// Straight north, a left arc of `radius` turning `deg`, then straight on.
    private func road(radius: Double, deg: Double, left: Bool = true) -> [CLLocationCoordinate2D] {
        var pts = stride(from: 0.0, through: 300, by: 10).map { at(0, $0) }
        let cx = left ? -radius : radius, cy = 300.0
        let steps = Int(deg / 3)
        var last = (0.0, 300.0), heading = 90.0
        for k in 1...steps {
            let a = Double(k) * 3 * .pi / 180
            let x = left ? cx + radius * cos(a) : cx - radius * cos(a)
            let y = cy + radius * sin(a)
            pts.append(at(x, y)); last = (x, y)
        }
        heading = left ? 90 + deg : 90 - deg
        let h = heading * .pi / 180
        for d in stride(from: 10.0, through: 300, by: 10) {
            pts.append(at(last.0 + d * cos(h), last.1 + d * sin(h)))
        }
        return pts
    }

    func testStraightRoadHasNoCorners() {
        let pts = stride(from: 0.0, through: 2000, by: 25).map { at(0, $0) }
        XCTAssertTrue(CornerFinder.corners(in: pts).isEmpty)
    }

    func testNinetyDegreeLeftAt40mIsLeft3() {
        let c = CornerFinder.corners(in: road(radius: 40, deg: 90))
        XCTAssertEqual(c.count, 1, "\(c.map(\.callout))")
        XCTAssertEqual(c.first?.direction, .left)
        XCTAssertEqual(c.first?.grade, 3)
        XCTAssertEqual(c.first?.headingChangeDeg ?? 0, 90, accuracy: 15)
        XCTAssertEqual(c.first?.minRadiusM ?? 0, 40, accuracy: 8)
    }

    func testHairpinRight() {
        let c = CornerFinder.corners(in: road(radius: 11, deg: 170, left: false))
        XCTAssertEqual(c.count, 1, "\(c.map(\.callout))")
        XCTAssertEqual(c.first?.direction, .right)
        XCTAssertLessThanOrEqual(c.first?.grade ?? 9, 2)
        XCTAssertGreaterThan(c.first?.headingChangeDeg ?? 0, 140)
    }

    func testMetricsCountsPerMile() {
        let pts = road(radius: 40, deg: 90)
        let corners = CornerFinder.corners(in: pts)
        let m = RoadMetrics(coordinates: pts, elevations: [100, 150, 130], corners: corners)
        XCTAssertEqual(m.cornerCount, 1)
        XCTAssertGreaterThan(m.lengthM, 600)
        XCTAssertEqual(m.elevationGainM ?? 0, 50, accuracy: 0.1)
        XCTAssertEqual(m.elevationLossM ?? 0, 20, accuracy: 0.1)
    }

    func testSimplifyKeepsEndsAndShape() {
        let pts = road(radius: 40, deg: 90)
        let s = LineSimplifier.simplify(pts, toleranceM: 2)
        XCTAssertLessThan(s.count, pts.count)
        XCTAssertEqual(s.first?.latitude, pts.first?.latitude)
        XCTAssertEqual(s.last?.longitude, pts.last?.longitude)
        XCTAssertEqual(CornerFinder.corners(in: s).count, 1)
        XCTAssertEqual(LineSimplifier.sample(pts, count: 10).count, 10)
    }

    // MARK: Seed and scoring

    @MainActor
    func testSeedLoadsAllRoads() {
        let store = RoadStore(cacheName: nil)
        XCTAssertEqual(store.roads.count, 22)
        let nine = store.road(id: "rd-h9")
        XCTAssertEqual(nine?.seed.bailOut.majorRoad, "Saratoga")
        XCTAssertEqual(nine?.seed.difficultyTechnical, 4)
        XCTAssertEqual(nine?.seed.aliases?.first, "Nine")
    }

    @MainActor
    func testPunishmentOrdersRoughOverSmooth() {
        let store = RoadStore(cacheName: nil)
        let china = RoadScoring.punishment(seed: store.road(id: "rd-chinagrade")!.seed)
        let skyline = RoadScoring.punishment(seed: store.road(id: "rd-35")!.seed)
        XCTAssertEqual(china, 5)
        XCTAssertLessThanOrEqual(skyline, 2)
    }

    @MainActor
    func testBestTimeAvoidsWeekendMorningsOnNine() {
        let seed = RoadStore(cacheName: nil).road(id: "rd-h9")!.seed
        let best = RoadScoring.bestTimes(seed: seed)
        XCTAssertEqual(best.count, 3)
        for b in best {
            XCTAssertFalse((b.hasPrefix("Sat") || b.hasPrefix("Sun")) && b.contains("AM"), "best time \(b) is a weekend morning")
        }
        XCTAssertTrue(RoadScoring.worstTime(seed: seed).hasPrefix("Sat") || RoadScoring.worstTime(seed: seed).hasPrefix("Sun"))
        XCTAssertLessThan(RoadScoring.cyclistPressure(seed: seed, weekday: 3, hour: 14),
                          RoadScoring.cyclistPressure(seed: seed, weekday: 6, hour: 9))
    }

    func testCleanRunPenalisesEnforcementAndBikes() {
        func seed(_ cyc: String, _ enf: String) -> RoadSeed {
            RoadSeed(id: "x", name: "X", aliases: nil, ref: nil, lengthMi: 5, surface: "paved", cornerCount: nil,
                     difficultyTechnical: 3, carPunishment: 2, clearanceRisk: "low",
                     bailOut: .init(gasMi: 3, majorRoad: "Y", signalMi: 2, tow: nil),
                     hazards: [], cyclistDensity: cyc, enforcement: enf, fog: "low", cell: "none", notes: "")
        }
        XCTAssertGreaterThan(RoadScoring.cleanRun(seed: seed("low", "low")), RoadScoring.cleanRun(seed: seed("very high", "high")))
    }
}
