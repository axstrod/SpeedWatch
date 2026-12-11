import CoreLocation
import XCTest
@testable import SpeedWatch

@MainActor
final class TripTests: XCTestCase {
    private func c(_ lat: Double, _ lng: Double) -> CLLocationCoordinate2D { .init(latitude: lat, longitude: lng) }

    func testCatalogLoadsAndIsInCalifornia() {
        let all = ScenicCatalog.all
        XCTAssertGreaterThanOrEqual(all.count, 25)
        XCTAssertEqual(Set(all.map(\.id)).count, all.count, "ids are unique")
        for r in all {
            XCTAssertTrue(TripMath.inCalifornia(r.start.coordinate), r.id)
            XCTAssertTrue(TripMath.inCalifornia(r.end.coordinate), r.id)
            XCTAssertTrue(ScenicCatalog.regionOrder.contains(r.region), r.id)
            XCTAssertGreaterThan(r.miles, 0)
            // Straight line can't be longer than the road.
            XCTAssertLessThanOrEqual(TripMath.metres(r.start.coordinate, r.end.coordinate) / TripMath.metresPerMile, r.miles * 1.05, r.id)
        }
        // Covers the whole state, not just San Jose.
        XCTAssertLessThan(all.map(\.start.lat).min()!, 33.5)
        XCTAssertGreaterThan(all.map(\.start.lat).max()!, 40)
    }

    func testSamplesAlongLine() {
        // ~11.1 km north.
        let line = [c(37, -122), c(37.1, -122)]
        let s = TripMath.samples(line, every: 2000)
        XCTAssertEqual(s.count, 5)
        XCTAssertEqual(s[0].1, 2000, accuracy: 0.1)
        XCTAssertEqual(TripMath.metres(line[0], s[0].0), 2000, accuracy: 5)
        let f = TripMath.samples(line, every: 5000, first: 1000)
        XCTAssertEqual(f.map { Int($0.1) }, [1000, 6000, 11000])
    }

    func testGasPointsCarryMiles() {
        let line = [c(36, -120), c(38, -120)]       // ~138 mi
        XCTAssertEqual(TripMath.gasPoints(line: line, everyMi: 100).count, 1)
        // 80 mi already driven since gas: first stop around mile 20, next 120.
        let p = TripMath.gasPoints(line: line, everyMi: 100, carriedMi: 80)
        XCTAssertEqual(p.count, 2)
        XCTAssertEqual(p[0].1 / TripMath.metresPerMile, 25, accuracy: 0.5)   // never sooner than 25% of the interval
    }

    func testDetoursPickNearRoadsAndDirection() {
        let near = ScenicRoad(id: "near", name: "Near", highway: "X", region: "Sierra Nevada",
                              start: .init(lat: 37.5, lng: -120.05, label: "s"), end: .init(lat: 37.2, lng: -120.05, label: "e"),
                              miles: 25, character: "tight", seasonal: false, note: "")
        let far = ScenicRoad(id: "far", name: "Far", highway: "Y", region: "Sierra Nevada",
                             start: .init(lat: 37.5, lng: -118, label: "s"), end: .init(lat: 37.6, lng: -118, label: "e"),
                             miles: 10, character: "tight", seasonal: false, note: "")
        let leg = [c(37, -120), c(38, -120)]           // heading north
        let stops = [TripStop(name: "a", lat: 37, lng: -120), TripStop(name: "b", lat: 38, lng: -120)]
        let d = TripMath.detours(roads: [near, far], legs: [leg], stops: stops, radius: 10 * TripMath.metresPerMile)
        XCTAssertEqual(d.map(\.road.id), ["near"])
        XCTAssertTrue(d[0].reversed, "enter at the south end when heading north")
        // Already on the trip: not suggested again.
        let with = TripMath.insert(TripMath.scenicStops(near, reversed: true), intoLeg: 0, of: stops)
        XCTAssertTrue(TripMath.detours(roads: [near], legs: [leg], stops: with, radius: 16_000).isEmpty)
    }

    func testInsertAndRemoveScenicPair() {
        let r = ScenicCatalog.all[0]
        let stops = [TripStop.here(), TripStop(name: "end", lat: 34, lng: -118)]
        let s = TripMath.insert(TripMath.scenicStops(r, reversed: false), intoLeg: 0, of: stops)
        XCTAssertEqual(s.map(\.kind), [.here, .scenicStart, .scenicEnd, .place])
        let rev = TripMath.scenicStops(r, reversed: true)
        XCTAssertEqual(rev[0].lat, r.end.lat)
        XCTAssertEqual(rev[0].kind, .scenicStart)
        // Removing either end removes the road.
        XCTAssertEqual(TripMath.remove(s[2].id, from: s).map(\.kind), [.here, .place])
        XCTAssertEqual(TripMath.remove(s[3].id, from: s).count, 3)
    }

    func testTripStorePersists() {
        let name = "trips-test-\(UUID()).json"
        let a = TripStore(filename: name)
        let p = a.create(road: ScenicCatalog.all[0])
        XCTAssertEqual(p.stops.count, 3)
        XCTAssertTrue(p.name.hasPrefix("Drive "))
        let b = TripStore(filename: name)
        XCTAssertEqual(b.plan(p.id)?.stops.count, 3)
        b.delete(id: p.id)
        XCTAssertNil(TripStore(filename: name).plan(p.id))
    }

    func testLikelyClosed() {
        XCTAssertTrue(TripMath.likelyClosed(routedMi: 208, roadMi: 50))     // Sonora Pass in winter
        XCTAssertFalse(TripMath.likelyClosed(routedMi: 61.5, roadMi: 55))
        XCTAssertFalse(TripMath.likelyClosed(routedMi: 11, roadMi: 6))       // short road, small absolute gap
    }

    func testDuration() {
        XCTAssertEqual(TripMath.duration(45 * 60), "45 min")
        XCTAssertEqual(TripMath.duration(4 * 3600 + 20 * 60), "4 h 20 min")
    }
}
