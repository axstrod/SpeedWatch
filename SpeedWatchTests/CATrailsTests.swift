import CoreLocation
import XCTest
@testable import SpeedWatch

final class CATrailsTests: XCTestCase {
    private static let file = CATrailFile.load()
    private static let entries = file.trails.compactMap(CATrailStore.Entry.init)

    func testBundledTrailsAreSound() {
        let ts = Self.file.trails
        XCTAssertGreaterThan(ts.count, 2000)
        XCTAssertEqual(Self.entries.count, ts.count, "every trail has a line")
        XCTAssertEqual(Set(ts.map(\.id)).count, ts.count, "no duplicate ids")
        for t in ts {
            XCTAssertTrue(t.hasBikes || t.hasDirt, "\(t.id) is open to nobody")
            XCTAssertLessThanOrEqual(t.id.count, 80, "the server caps trail ids")
            XCTAssertFalse(t.name.isEmpty)
            if let b = t.bike { XCTAssertTrue(["open", "unknown"].contains(b), t.id) }
            if let x = t.tech { XCTAssertTrue((1...5).contains(x), t.id) }
        }
        XCTAssertTrue(Self.entries.allSatisfy { $0.south > 32 && $0.north < 42.2 && $0.west > -124.7 && $0.east < -113.9 })
        XCTAssertGreaterThan(Self.file.parks.count, 40)
    }

    func testClosedTrailsStayOut() {
        for t in Self.file.trails {
            XCTAssertFalse(t.name.localizedCaseInsensitiveContains("pacific crest"), t.id)
            XCTAssertFalse(t.name.localizedCaseInsensitiveContains("yahi"), "Yahi Trail is walkers only")
        }
    }

    func testColbyMountainIsOpenAndTagged() throws {
        let t = try XCTUnwrap(Self.file.trails.first { $0.name == "Humboldt Drop" })
        XCTAssertEqual(t.bike, "open")
        XCTAssertFalse(t.hasDirt, "no motors")
        XCTAssertTrue(t.has(.jumps, .mtb) && t.has(.flow, .mtb))
    }

    func testChicoLeads() {
        var q = TrailQuery()
        q.within = 15
        let names = Set(q.run(Self.entries).map(\.trail.name))
        for n in ["North Rim Trail", "Middle Trail", "B Trail", "Guardian Trail"] { XCTAssertTrue(names.contains(n), "\(n) missing near Chico") }
    }

    func testFilterAndSort() {
        func t(_ id: String, bike: String?, moto: Bool, hairpins: Int, steep: Double, styles: [TrailStyle]) -> CATrailStore.Entry {
            // Two points near Chico.
            .init(CATrail(id: id, name: id, town: "Chico", bike: bike, moto: moto, miles: 1, steep: steep, hairpins: hairpins, styles: styles, lines: ["_c`qF~po`V_pR_pR"], src: ["osm"]))!
        }
        let all = [t("a", bike: "open", moto: false, hairpins: 2, steep: 10, styles: [.easy]),
                   t("b", bike: "open", moto: true, hairpins: 9, steep: 31, styles: [.twisty, .hard]),
                   t("c", bike: nil, moto: true, hairpins: 5, steep: 20, styles: [.twisty])]
        var q = TrailQuery()
        q.within = nil
        q.sort = .name
        XCTAssertEqual(q.run(all).map(\.id), ["a", "b"])
        q.kind = .dirt; q.sort = .twistiest
        XCTAssertEqual(q.run(all).map(\.id), ["b", "c"])
        q.style = .hard
        XCTAssertEqual(q.run(all).map(\.id), ["b"])
        q.kind = .mtb
        XCTAssertTrue(q.run(all).isEmpty, "hard enduro is a dirt bike type")
        q.style = nil; q.text = "c"; q.kind = .dirt
        XCTAssertEqual(q.run(all).map(\.id), ["b", "c"], "matches the town too")
    }

    func testPolyline() {
        let p = Polyline5.decode("_p~iF~ps|U_ulLnnqC_mqNvxq`@")
        XCTAssertEqual(p.count, 3)
        XCTAssertEqual(p[0].latitude, 38.5, accuracy: 1e-6)
        XCTAssertEqual(p[0].longitude, -120.2, accuracy: 1e-6)
        XCTAssertEqual(p[2].latitude, 43.252, accuracy: 1e-6)
        XCTAssertEqual(p[2].longitude, -126.453, accuracy: 1e-6)
    }

    func testSeason() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        func day(_ m: Int, _ d: Int) -> Date { cal.date(from: DateComponents(year: 2026, month: m, day: d, hour: 12))! }
        XCTAssertTrue(TrailSeason.isOpen("05/01-11/15", on: day(7, 1), calendar: cal))
        XCTAssertFalse(TrailSeason.isOpen("05/01-11/15", on: day(12, 30), calendar: cal))
        XCTAssertTrue(TrailSeason.isOpen("11/16-04/30", on: day(1, 5), calendar: cal), "wraps past New Year")
        XCTAssertTrue(TrailSeason.isOpen(nil, on: day(1, 5), calendar: cal))
        XCTAssertEqual(TrailSeason.text("05/01-11/15"), "May 1 to Nov 15")
    }

    func testRideMatchesStatewideTrail() throws {
        let e = try XCTUnwrap(Self.entries.first { $0.trail.name == "North Rim Trail" && $0.miles(from: CATrailStore.chico) < 15 })
        let bt = e.trail.asBikeTrail
        let ride = bt.lines.flatMap { BikeRideMath.densify($0, every: 10) }
        XCTAssertEqual(BikeRideMath.matchTrails(ride, trails: [bt]), [bt.id])
        XCTAssertTrue(BikeRideMath.shareable(ride).isEmpty, "tracks outside UCSC never leave the phone")
    }
}
