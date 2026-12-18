import XCTest
@testable import SpeedWatch

@MainActor
final class CarSpecsTests: XCTestCase {
    private var catalog: BayAreaRoads { BayAreaRoads.shared }

    func testTireSizeParsing() {
        let z = TireSize.parse("245/40R18 97W")
        XCTAssertEqual(z?.widthMM, 245)
        XCTAssertEqual(z?.aspect, 40)
        XCTAssertEqual(z?.rimIn, 18)
        XCTAssertEqual(z?.sidewallIn ?? 0, 3.86, accuracy: 0.01)
        XCTAssertEqual(TireSize.parse("P225/45ZR17")?.rimIn, 17)
        XCTAssertEqual(TireSize.parse("lt265/70r17")?.widthMM, 265)
        XCTAssertNil(TireSize.parse("big ones"))
        XCTAssertEqual(TireSize.speedRating(in: "245/40R18 97W"), .W)
        XCTAssertEqual(TireSize.speedRating(in: "265/30ZR19 (93Y)"), .Y)
        XCTAssertEqual(TireSize.speedRating(in: "255/35ZR19"), .Z)
        XCTAssertNil(TireSize.speedRating(in: "225/45R17"))
    }

    func testOldVehiclesDecodeWithoutSpecs() throws {
        var v = Vehicle(name: "Daily")
        v.specs = nil
        let data = try JSONEncoder().encode(v)
        let back = try JSONDecoder().decode(Vehicle.self, from: data)
        XCTAssertNil(back.specs)
        let tuned = Vehicle.demoTuned
        let again = try JSONDecoder().decode(Vehicle.self, from: JSONEncoder().encode(tuned))
        XCTAssertEqual(again.specs, tuned.specs)
    }

    func testLowCarOnStickyTiresAvoidsRoughRoads() {
        let specs = Vehicle.demoTuned.specs!
        let ranked = CarRoadMatch.rank(catalog, specs: specs, month: 7)
        XCTAssertGreaterThan(ranked.count, 100)
        let top = ranked.prefix(15)
        for item in top {
            let t = CarRoadMatch.Traits(item.road)
            XCTAssertFalse(t.rough, "\(item.road.id) is rough but ranked top for a 3.8 in car")
        }
        XCTAssertGreaterThan(top.map { Double($0.road.twisty) }.reduce(0, +) / Double(top.count), 3.3, "sticky tires lean twisty")
        if let eureka = ranked.first(where: { $0.road.id == "eureka" }) {
            XCTAssertTrue(eureka.fit.cons.contains { $0.contains("scrape") })
        }
    }

    func testLiftedTruckOnAllTerrainsLikesGravel() {
        let truck = CarSpecs(tireSize: "LT285/70R17", tireType: .allTerrain, speedRating: .S, suspension: .lifted, drivetrain: .fourWD, hp: 300, weightLb: 5200)
        let lowCar = Vehicle.demoTuned.specs!
        guard let road = catalog.road("black") ?? catalog.roads.first(where: { CarRoadMatch.Traits($0).gravel }) else { return XCTFail("no gravel road") }
        let a = CarRoadMatch.fit(road, shape: catalog.shapes[road.id], specs: truck, month: 7)
        let b = CarRoadMatch.fit(road, shape: catalog.shapes[road.id], specs: lowCar, month: 7)
        XCTAssertGreaterThan(a.score, b.score)
        XCTAssertFalse(a.pros.isEmpty)
    }

    func testSummerTiresLoseOutOnColdRoadsInWinter() {
        let summer = CarSpecs(tireType: .summer)
        guard let foggy = catalog.roads.first(where: { CarRoadMatch.Traits($0).coldDamp }) else { return XCTFail("no foggy road") }
        let jul = CarRoadMatch.fit(foggy, shape: nil, specs: summer, month: 7)
        let jan = CarRoadMatch.fit(foggy, shape: nil, specs: summer, month: 1)
        XCTAssertLessThan(jan.score, jul.score)
        XCTAssertTrue(jan.cons.contains { $0.contains("45°F") })
    }

    func testEmptySpecsScoreEveryRoadTheSame() {
        let ranked = CarRoadMatch.rank(catalog, specs: CarSpecs())
        XCTAssertEqual(Set(ranked.map { $0.fit.score }).count, 1)
    }
}
