import CoreLocation
import XCTest
@testable import SpeedWatch

final class OffroadTests: XCTestCase {
    private var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "America/Los_Angeles")!; return c }
    private func day(_ m: Int, _ d: Int) -> Date { cal.date(from: DateComponents(year: 2026, month: m, day: d, hour: 12))! }

    private func route(_ attrs: [String: String], kind: OffroadRoute.Kind = .road, km: Double = 2) -> OffroadRoute {
        let n = 10
        let pts = (0...n).map { CLLocationCoordinate2D(latitude: 39 + Double($0) * km / 111 / Double(n), longitude: -122.6) }
        return OffroadRoute(id: UUID().uuidString, name: "Test", kind: kind, coordinates: pts, attributes: attrs, source: "test")
    }

    func testDateRanges() {
        XCTAssertTrue(OffroadTiering.isOpen("05/15-10/31", on: day(7, 4), calendar: cal))
        XCTAssertFalse(OffroadTiering.isOpen("05/15-10/31", on: day(12, 10), calendar: cal))
        XCTAssertTrue(OffroadTiering.isOpen("11/01-03/31", on: day(1, 10), calendar: cal), "wraps New Year")
        XCTAssertTrue(OffroadTiering.isOpen(nil, on: day(1, 1), calendar: cal))
        XCTAssertTrue(OffroadTiering.isOpen("01/01-04/30,06/01-12/31", on: day(8, 1), calendar: cal))
        XCTAssertEqual(OffroadTiering.daysToClose("05/15-10/31", on: day(10, 25), calendar: cal), 6)
        XCTAssertNil(OffroadTiering.daysToClose("01/01-12/31", on: day(10, 25), calendar: cal))
    }

    func testLegalityPerVehicle() {
        let single = route(["motorcycle": "open"], kind: .trail)
        XCTAssertNotNil(OffroadTiering.classify(single, vehicle: .dirtbike, on: day(7, 1), calendar: cal))
        XCTAssertNil(OffroadTiering.classify(single, vehicle: .stock4x4, on: day(7, 1), calendar: cal), "single-track never for a truck")
        XCTAssertNil(OffroadTiering.classify(single, vehicle: .fullsize, on: day(7, 1), calendar: cal))
        let closed = route(["highclearancevehicle": "closed", "operationalmaintlevel": "2 - HIGH CLEARANCE VEHICLES"])
        XCTAssertNil(OffroadTiering.classify(closed, vehicle: .stock4x4, on: day(7, 1), calendar: cal))
        let lvl1 = route(["passengervehicle": "open", "operationalmaintlevel": "1 - BASIC CUSTODIAL CARE (CLOSED)"])
        XCTAssertNil(OffroadTiering.classify(lvl1, vehicle: .car, on: day(7, 1), calendar: cal), "cars need level 3+")
    }

    func testTiers() {
        let good = route(["highclearancevehicle": "open", "operationalmaintlevel": "3 - SUITABLE FOR PASSENGER CARS"])
        XCTAssertEqual(OffroadTiering.classify(good, vehicle: .stock4x4, on: day(7, 1), calendar: cal)?.tier, .green)
        XCTAssertEqual(OffroadTiering.classify(good, vehicle: .stock4x4, on: day(7, 1), maxGradePct: 18, calendar: cal)?.tier, .yellow)
        XCTAssertEqual(OffroadTiering.classify(good, vehicle: .stock4x4, on: day(7, 1), maxGradePct: 27, calendar: cal)?.tier, .red)
        let seasonal = route(["highclearancevehicle": "open", "highclearancevehicle_datesopen": "05/15-10/31",
                              "operationalmaintlevel": "3 - SUITABLE FOR PASSENGER CARS"])
        let winter = OffroadTiering.classify(seasonal, vehicle: .stock4x4, on: day(12, 10), calendar: cal)
        XCTAssertEqual(winter?.tier, .yellow)
        XCTAssertEqual(winter?.openToday, false)
        let longRough = route(["highclearancevehicle": "open", "operationalmaintlevel": "2 - HIGH CLEARANCE VEHICLES"], km: 20)
        XCTAssertEqual(OffroadTiering.classify(longRough, vehicle: .stock4x4, on: day(7, 1), calendar: cal)?.tier, .red)
        let noTruckColumn = route(["highclearancevehicle": "open", "operationalmaintlevel": "3 - SUITABLE FOR PASSENGER CARS"])
        XCTAssertEqual(OffroadTiering.classify(noTruckColumn, vehicle: .fullsize, on: day(7, 1), calendar: cal)?.tier, .red)
    }

    func testPointInArea() {
        let ring = [CLLocationCoordinate2D(latitude: 35, longitude: -117), .init(latitude: 35, longitude: -116.9),
                    .init(latitude: 35.1, longitude: -116.9), .init(latitude: 35.1, longitude: -117)]
        XCTAssertTrue(OffroadModel.contains(ring, .init(latitude: 35.05, longitude: -116.95)))
        XCTAssertFalse(OffroadModel.contains(ring, .init(latitude: 35.2, longitude: -116.95)))
    }

    func testMaxGrade() {
        let c = (0..<3).map { CLLocationCoordinate2D(latitude: 39 + Double($0) * 0.001, longitude: -122) }   // ~111 m apart
        let g = OffroadTiering.maxGrade(c, elevations: [100, 111, 113])!
        XCTAssertEqual(g, 9.9, accuracy: 0.3)
    }

    func testParsesArcGISGeoJSON() {
        let json = """
        {"type":"FeatureCollection","features":[
         {"type":"Feature","geometry":{"type":"LineString","coordinates":[[-122.6,39.3],[-122.59,39.31]]},
          "properties":{"OBJECTID":7,"NAME":"BEAR CREEK","MOTORCYCLE":"open","SEASONAL":"yearlong","atv":null}},
         {"type":"Feature","geometry":{"type":"MultiLineString","coordinates":[[[-122.6,39.3],[-122.5,39.4]],[[-122.4,39.4],[-122.3,39.5]]]},
          "properties":{"OBJECTID":8,"NAME":"RIDGE RD"}}]}
        """.data(using: .utf8)!
        let r = OffroadGeoJSON.routes(from: json, kind: .trail, source: "USFS MVUM")
        XCTAssertEqual(r.count, 3)
        XCTAssertEqual(r[0].name, "Bear Creek")
        XCTAssertEqual(r[0].attributes["motorcycle"], "open")
        XCTAssertNil(r[0].attributes["atv"])
        XCTAssertEqual(r[0].coordinates[0].latitude, 39.3, accuracy: 1e-9)
        let areas = OffroadGeoJSON.areas(from: """
        {"features":[{"geometry":{"type":"Polygon","coordinates":[[[-117,35],[-116.9,35],[-116.9,35.1],[-117,35]]]},
          "properties":{"TMA_NAME":"Jawbone","OHV_DESIG":"Limited"}}]}
        """.data(using: .utf8)!)
        XCTAssertEqual(areas.first?.designation, "Limited")
        XCTAssertEqual(areas.first?.rings.first?.count, 4)
    }
}
