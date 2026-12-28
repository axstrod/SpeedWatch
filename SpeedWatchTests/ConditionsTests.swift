import CoreLocation
import XCTest
@testable import SpeedWatch

final class ConditionsTests: XCTestCase {
    let sj = (lat: 37.3382, lng: -121.8863)
    func date(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }

    func testSunsetInSanJoseInDecember() {
        // Published sunset for San Jose on 2026-12-09 is about 4:51 PM PST (00:51Z).
        let s = SunCalc.nextSunset(after: date("2026-12-09T20:00:00Z"), lat: sj.lat, lng: sj.lng)!
        XCTAssertEqual(s.timeIntervalSince(date("2026-12-10T00:51:00Z")), 0, accuracy: 8 * 60)
    }

    func testNoonSunIsSouthAndLowInWinter() {
        let p = SunCalc.position(at: date("2026-12-09T20:00:00Z"), lat: sj.lat, lng: sj.lng)   // ~noon PST
        XCTAssertEqual(p.azimuth, 180, accuracy: 10)
        XCTAssertEqual(p.elevation, 29.5, accuracy: 2)
    }

    private let eastWest = (0..<20).map { CLLocationCoordinate2D(latitude: 37.3, longitude: -121.9 + Double($0) * 0.001) }

    func testRainMeansWait() {
        let now = date("2026-12-09T20:00:00Z")
        var i = ConditionsInput()
        i.hours = [.init(start: now, tempF: 52, rainChance: 70, windMph: 8, forecast: "Rain Showers")]
        let v = RoadVerdict.make(input: i, line: eastWest, now: now)
        XCTAssertEqual(v.call, .wait)
        XCTAssertTrue(v.summary.lowercased().contains("wet"))
    }

    func testClearMiddayIsGo() {
        let now = date("2026-12-09T19:00:00Z")
        var i = ConditionsInput()
        i.hours = [.init(start: now, tempF: 58, rainChance: 0, windMph: 5, forecast: "Sunny")]
        XCTAssertEqual(RoadVerdict.make(input: i, line: eastWest, now: now).call, .go)
    }

    func testClosureAndColdAndDark() {
        let night = date("2026-12-10T06:00:00Z")
        var i = ConditionsInput()
        i.hours = [.init(start: night, tempF: 34, rainChance: 0, windMph: 3, forecast: "Clear")]
        i.closures = ["Full closure (paving)"]
        let v = RoadVerdict.make(input: i, line: eastWest, now: night)
        XCTAssertEqual(v.call, .wait)
        XCTAssertTrue(v.reasons.contains { $0.icon == "snowflake" })
        XCTAssertTrue(v.reasons.contains { $0.icon == "moon.fill" })
    }

    func testLowWesternSunGivesWestboundGlare() {
        let sun = SunCalc.Position(azimuth: 245, elevation: 8)
        XCTAssertEqual(RoadVerdict.glare(line: eastWest, sun: sun), "southwest")
        XCTAssertNil(RoadVerdict.glare(line: eastWest, sun: .init(azimuth: 245, elevation: 40)))
    }

    func testParsesNWSHourly() throws {
        let json = """
        {"properties":{"periods":[{"startTime":"2026-12-09T16:00:00-08:00","temperature":49,"windSpeed":"5 to 10 mph",
        "shortForecast":"Patchy Fog","probabilityOfPrecipitation":{"unitCode":"wmoUnit:percent","value":20}}]}}
        """
        let h = try ConditionsService.parseHourly(Data(json.utf8))
        XCTAssertEqual(h.count, 1)
        XCTAssertEqual(h[0].windMph, 10)
        XCTAssertEqual(h[0].rainChance, 20)
        XCTAssertEqual(h[0].forecast, "Patchy Fog")
    }

    func testParsesCaltransClosuresAndMatchesRoad() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let json = """
        {"data":[{"lcs":{"location":{"begin":{"beginLatitude":"37.3000","beginLongitude":"-121.8950"},
        "end":{"endLatitude":"37.3000","endLongitude":"-121.8900"}},"closure":{"closureTimestamp":
        {"closureStartEpoch":"1799990000","closureEndEpoch":"1800090000"},"typeOfClosure":"Lane","lanesClosed":"1","typeOfWork":"Paving"}}},
        {"lcs":{"location":{"begin":{"beginLatitude":"38.0","beginLongitude":"-122.5"}},"closure":{"closureTimestamp":
        {"closureStartEpoch":"1799990000","closureEndEpoch":"1800090000"},"typeOfClosure":"Full"}}},
        {"lcs":{"location":{"begin":{"beginLatitude":"37.3","beginLongitude":"-121.89"}},"closure":{"closureTimestamp":
        {"closureStartEpoch":"1700000000","closureEndEpoch":"1700090000"},"typeOfClosure":"Old"}}}]}
        """
        let feed = ConditionsService.parseClosures(Data(json.utf8), now: now)
        XCTAssertEqual(feed.count, 2)          // the finished one is dropped
        let hits = ConditionsService.matching(feed, line: eastWest)
        XCTAssertEqual(hits, ["Lane, 1 lane(s) (paving)"])
        XCTAssertTrue(ConditionsService.isFeed(Data(json.utf8)))
        XCTAssertFalse(ConditionsService.isFeed(Data("<html>Error 500</html>".utf8)))
    }
}
