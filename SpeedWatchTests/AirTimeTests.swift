import XCTest
@testable import SpeedWatch

final class AirTimeTests: XCTestCase {
    /// 50 Hz samples: 1 g, then `air` seconds near 0 g, then a landing spike.
    private func run(air: Double, speed: Double = 8, fallG: Double = 0.1) -> Double? {
        var d = AirTimeDetector()
        var found: Double?
        var t = 0.0
        func feed(_ g: Double, _ secs: Double) {
            let n = Int((secs * 50).rounded())
            for _ in 0..<n { if let a = d.add(t: t, g: g, speed: speed) { found = a }; t += 0.02 }
        }
        feed(1.0, 1); feed(fallG, air); feed(2.5, 0.1); feed(1.0, 1)
        return found
    }

    func testDetectsJump() {
        XCTAssertEqual(run(air: 0.6) ?? 0, 0.6, accuracy: 0.03)
    }

    func testIgnoresBumpsDropsAndParked() {
        XCTAssertNil(run(air: 0.06), "a bump is not air")
        XCTAssertNil(run(air: 4), "a dropped phone is not a truck")
        XCTAssertNil(run(air: 0.6, speed: 0), "parked: phone fell off the dash")
        XCTAssertNil(run(air: 0.6, fallG: 0.6), "a dip is not free fall")
    }

    func testHopHeight() {
        let j = AirTimeDetector.Jump(date: Date(), seconds: 1.0)
        XCTAssertEqual(j.feet, 4.02, accuracy: 0.05)   // 1 s hang ≈ 1.23 m
    }
}

final class DirtCatalogTests: XCTestCase {
    func testCatalogLoadsAndFilters() {
        let all = DirtCatalog.all
        XCTAssertGreaterThanOrEqual(all.count, 10)
        XCTAssertEqual(Set(all.map(\.id)).count, all.count)
        for s in all { XCTAssertTrue(TripMath.inCalifornia(s.coordinate), s.id) }
        let trucks = DirtCatalog.filter(all, vehicle: "truck", feature: nil, near: nil)
        XCTAssertFalse(trucks.contains { $0.id == "metcalf" }, "no 4x4s at Metcalf")
        let mxNearSJ = DirtCatalog.filter(all, vehicle: "dirtbike", feature: "mx", near: .init(latitude: 37.3382, longitude: -121.8863))
        XCTAssertEqual(mxNearSJ.first?.id, "metcalf")
    }
}
