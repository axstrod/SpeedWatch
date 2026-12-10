import XCTest
@testable import SpeedWatch

final class GoldenHourTests: XCTestCase {
    private var la: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return c
    }

    func testSanJoseDecemberWindows() {
        // 10 Dec 2026, noon in San Jose: sunset is about 4:51 PM PST.
        let noon = la.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 12))!
        let w = GoldenHour.windows(on: noon, lat: 37.3382, lng: -121.8863, calendar: la)
        let eve = try! XCTUnwrap(w.evening)
        let start = la.dateComponents([.hour, .minute], from: eve.start)
        let end = la.dateComponents([.hour, .minute], from: eve.end)
        // Sun at 6°: about 4:10 PM; at -4°: about 5:08 PM (NOAA equations).
        XCTAssertEqual(Double(start.hour! * 60 + start.minute!), 16 * 60 + 10, accuracy: 5)
        XCTAssertEqual(Double(end.hour! * 60 + end.minute!), 17 * 60 + 8, accuracy: 5)
        let morning = try! XCTUnwrap(w.morning)
        XCTAssertLessThan(morning.start, morning.end)
        XCTAssertEqual(la.component(.hour, from: morning.start), 6)
    }

    func testNextRollsToTomorrowMorning() {
        let night = la.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 21))!
        let n = try! XCTUnwrap(GoldenHour.next(after: night, lat: 37.3382, lng: -121.8863, calendar: la))
        XCTAssertEqual(la.component(.day, from: n.start), 11)
        XCTAssertLessThan(la.component(.hour, from: n.start), 9)
    }

    func testCompass() {
        XCTAssertEqual(GoldenHour.compass(0), "north")
        XCTAssertEqual(GoldenHour.compass(240), "southwest")
        XCTAssertEqual(GoldenHour.compass(350), "north")
        XCTAssertEqual(GoldenHour.compass(95), "east")
    }

    func testHighPoint() {
        let g = RoadGeometry(points: [[37, -122], [37.01, -122], [37.02, -122]], elevations: [100, 300, 200],
                             source: "t", derivedAt: Date())
        XCTAssertEqual(PhotoSpotStore.highPoint(g)?.metres, 300)
        let noElev = RoadGeometry(points: g.points, elevations: [], source: "t", derivedAt: Date())
        XCTAssertNil(PhotoSpotStore.highPoint(noElev))
        // Fewer elevation samples than points: spaced evenly along the line.
        let line = (0...20).map { [37.0 + Double($0) * 0.001, -122.0] }
        let sampled = RoadGeometry(points: line, elevations: [10, 50, 20], source: "t", derivedAt: Date())
        let top = try! XCTUnwrap(PhotoSpotStore.highPoint(sampled))
        XCTAssertEqual(top.metres, 50)
        XCTAssertEqual(top.point[0], 37.010, accuracy: 0.0005)   // middle of the line
    }
}
