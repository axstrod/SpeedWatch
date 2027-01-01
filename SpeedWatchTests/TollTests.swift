import CoreLocation
import XCTest
@testable import SpeedWatch

/// The FasTrak tolls layer on the Drive map.
@MainActor
final class TollTests: XCTestCase {
    private func map() throws -> TollMap { try XCTUnwrap(TollMap.load(), "tolls.california.json is missing or doesn't match the app") }
    private func facility(_ id: String) throws -> TollFacility { try XCTUnwrap(map().facilities.first { $0.id == id }, id) }

    func testEveryPlaceIsDrawnInCalifornia() throws {
        let m = try map()
        XCTAssertEqual(m.facilities.filter { $0.kind == .bridge }.count, 8)
        XCTAssertEqual(m.facilities.filter { $0.kind == .express }.count, 14)
        XCTAssertEqual(m.facilities.filter { $0.kind == .road }.count, 5)
        XCTAssertEqual(Set(m.facilities.map(\.id)).count, m.facilities.count)
        for f in m.facilities {
            XCTAssertFalse(f.badges.isEmpty, f.id)
            XCTAssertFalse(f.lines.isEmpty, f.id)
            XCTAssertEqual(f.source.scheme, "https", f.id)
            XCTAssertEqual(f.kind == .bridge, m.schedule(of: f) != nil, f.id)
            for p in f.paths.flatMap({ $0 }) + f.badgeSpots {
                XCTAssertTrue((32.5...39).contains(p.latitude) && (-123 ... -116.9).contains(p.longitude), "\(f.id) \(p)")
            }
            XCTAssertTrue(f.paths.allSatisfy { $0.count > 1 }, f.id)
        }
        XCTAssertLessThan(m.facilities.reduce(0) { $0 + $1.badges.count }, 80, "badges stay few")
    }

    func testBridgePriceChangesAtMidnightInCalifornia() throws {
        let m = try map(), bay = try facility("bay")
        XCTAssertEqual(m.badge(for: bay, on: "2026-12-31"), "$8.50")
        XCTAssertEqual(m.badge(for: bay, on: "2027-01-01"), "$9")
        let iso = ISO8601DateFormatter()
        XCTAssertEqual(TollMap.day(iso.date(from: "2027-01-01T07:59:00Z")!), "2026-12-31")
        XCTAssertEqual(TollMap.day(iso.date(from: "2027-01-01T08:00:00Z")!), "2027-01-01")
        let s = try XCTUnwrap(m.schedule(of: bay))
        XCTAssertEqual(s.price(on: "2027-06-01")?.invoice, 10)
        XCTAssertEqual(s.price(on: "2027-06-01")?.carpool, 4.5)
        XCTAssertEqual(s.next(after: "2026-12-31")?.from, "2027-01-01")
    }

    func testNoPriceOnceItIsUnknown() throws {
        let m = try map(), gate = try facility("goldengate")
        XCTAssertEqual(m.badge(for: gate, on: "2027-06-30"), "$10.25")
        XCTAssertEqual(m.badge(for: gate, on: "2027-07-01"), "$")
        XCTAssertEqual(m.badge(for: try facility("x880"), on: "2027-01-01"), "$", "traffic decides")
    }

    func testReadableText() {
        XCTAssertEqual(TollMap.dollars(10.25), "$10.25")
        XCTAssertEqual(TollMap.readable("2027-01-01"), "January 1, 2027")
    }
}
