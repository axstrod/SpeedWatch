import XCTest
@testable import SpeedWatch

private func drive(_ path: [[Double]], start: Date = Date(timeIntervalSince1970: 1_790_000_000), seconds: Double? = nil, top: Double = 60) -> TripRecord {
    TripRecord(start: start, end: start + (seconds ?? path.last?.last ?? 0), miles: 1, startLat: 37.3312, startLng: -121.8907,
               endLat: 37.4, endLng: -121.9, maxSpeedMph: top, path: path)
}

final class DriveReplayTests: XCTestCase {
    private func north(_ m: Double) -> Double { 37.33 + m / 111_195 }

    /// 15 m/s for 40 s, a 60 s wait, then 15 m/s again.
    private func stopAndGo() throws -> (ReplayTimeline, FlyoverPath) {
        var p: [[Double]] = []
        for i in 0...20 { let k = Double(i); p.append([north(k * 30), -121.89, k * 2]) }
        for i in 1...20 { let k = Double(i); p.append([north(600 + k * 30), -121.89, 100 + k * 2]) }
        let path = FlyoverPath(points: p.map { Array($0.prefix(2)) })
        return (try XCTUnwrap(ReplayTimeline(drive(p), path: path)), path)
    }

    func testFollowsTheRecordedTimes() throws {
        let (t, path) = try stopAndGo()
        XCTAssertEqual(t.duration, 140, accuracy: 0.01)
        XCTAssertEqual(t.along(at: 20), 300, accuracy: 3)
        XCTAssertEqual(t.along(at: 70), 600, accuracy: 3)          // waiting, not creeping
        XCTAssertEqual(t.along(at: 120), 900, accuracy: 5)
        XCTAssertEqual(t.along(at: 999), path.total, accuracy: 0.01)
        XCTAssertEqual(t.mph(at: 20), 33.6, accuracy: 1)
        XCTAssertEqual(t.mph(at: 70), 0)
        XCTAssertEqual(t.stops.count, 1)
        var last = -1.0
        for s in stride(from: 0.0, through: 140, by: 0.5) { XCTAssertGreaterThanOrEqual(t.along(at: s), last); last = t.along(at: s) }
    }

    func testWaitsPlayFasterAndEndOnTime() throws {
        let (t, _) = try stopAndGo()
        let stop = try XCTUnwrap(t.stops.first)
        XCTAssertEqual(t.advance(10, by: 0.1, speed: 2), 10.2, accuracy: 0.001)
        XCTAssertEqual(t.advance(stop.lowerBound + 1, by: 100, speed: 1), stop.upperBound)
        XCTAssertGreaterThan(t.advance(stop.lowerBound, by: 3.1, speed: 1), stop.upperBound - 0.01)
        XCTAssertNil(t.stop(at: stop.upperBound))                  // or it would never leave
        XCTAssertEqual(t.advance(139.9, by: 5, speed: 60), 140)
    }

    func testDrivesWithoutTimesHaveNoReplay() {
        let old = drive([[37.33, -121.89], [37.34, -121.89]], seconds: 90)
        XCTAssertFalse(ReplayTimeline.possible(old))
        XCTAssertNil(ReplayTimeline(old, path: FlyoverPath(points: old.path)))
        XCTAssertFalse(ReplayTimeline.possible(drive([])))
    }

    @MainActor func testPlayerSeeksByTime() throws {
        var p: [[Double]] = []
        for i in 0...20 {
            let k = Double(i), t = i < 11 ? k * 2 : 20 + (k - 10) * 8
            p.append([north(k * 30), -121.89, t])
        }
        let player = try XCTUnwrap(FlyoverPlayer.replay(drive(p)))
        player.seek(toFraction: 0.2)
        XCTAssertEqual(player.along, 300, accuracy: 3)             // half the way in a fifth of the time
        XCTAssertEqual(player.shownProgress, 0.2, accuracy: 0.001)
        player.seek(toFraction: 1)
        XCTAssertTrue(player.finished)
    }

    func testFastSpeedsUseAViewThatKeepsUp() {
        XCTAssertEqual(ReplayView.chase.keeping(up: 4), .chase)
        XCTAssertEqual(ReplayView.driver.keeping(up: 15), .bird)
        XCTAssertEqual(ReplayView.chase.keeping(up: 60), .route)
        XCTAssertEqual(ReplayView.route.keeping(up: 60), .route)
    }
}

final class DriveWeatherTests: XCTestCase {
    private let noon = ISO8601DateFormatter().date(from: "2026-12-29T20:00:00Z")!   // noon in San José

    private func feed(_ rows: [(String, String)]) -> Data {
        Data(("{\"features\":[" + rows.map { "{\"properties\":{\"timestamp\":\"\($0.0)\",\"station\":\"https://api.weather.gov/stations/KSJC\",\($0.1)}}" }
            .joined(separator: ",") + "]}").utf8)
    }
    private let full = """
        "textDescription":"Light Rain","temperature":{"unitCode":"wmoUnit:degC","value":15},\
        "windSpeed":{"unitCode":"wmoUnit:km_h-1","value":16.0934},"windGust":{"unitCode":"wmoUnit:m_s-1","value":10},\
        "visibility":{"unitCode":"wmoUnit:m","value":3218.688},"relativeHumidity":{"unitCode":"wmoUnit:percent","value":88.2}
        """

    func testReadsTheClosestReadingInUSUnits() throws {
        let d = feed([("2026-12-29T18:53:00+00:00", "\"temperature\":{\"unitCode\":\"wmoUnit:degC\",\"value\":2}"),
                      ("2026-12-29T19:53:00+00:00", full),
                      ("2026-12-29T19:59:00+00:00", "\"textDescription\":\"\",\"temperature\":{\"unitCode\":\"wmoUnit:degC\",\"value\":null}")])
        let s = try XCTUnwrap(DriveWeather.reading(d, near: noon, t: 60, lat: 37.35, lng: -121.9))
        XCTAssertEqual(s.tempF, 59, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(s.windMph), 10, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(s.gustMph), 22.37, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(s.visibilityMiles), 2, accuracy: 0.01)
        XCTAssertEqual(s.station, "KSJC")
        XCTAssertFalse(s.night)
        XCTAssertEqual(DriveWeather.icon(s), "cloud.rain.fill")
        XCTAssertEqual(DriveWeather(samples: [s], final: true).short, "59°F, Light Rain")
        var later = s
        later.text = "Clear"; later.tempF = 66; later.t = 900
        XCTAssertEqual(DriveWeather(samples: [later, s], final: true).brief, "59 to 66°F, Light Rain")
    }

    func testPrefersAReadingThatSaysTheSky() throws {
        let bare = "\"textDescription\":\"\",\"temperature\":{\"unitCode\":\"wmoUnit:degC\",\"value\":10}"
        let both = feed([("2026-12-29T19:58:00+00:00", bare), ("2026-12-29T19:50:00+00:00", full)])
        XCTAssertEqual(DriveWeather.reading(both, near: noon, t: 0, lat: 37.35, lng: -121.9)?.text, "Light Rain")
        let only = try XCTUnwrap(DriveWeather.reading(feed([("2026-12-29T19:58:00+00:00", bare)]), near: noon, t: 0, lat: 37.35, lng: -121.9))
        XCTAssertEqual(DriveWeather.icon(only), "thermometer.medium")   // never a sun it doesn't know about
        XCTAssertEqual(DriveWeather(samples: [only], final: true).short, "50°F")
    }

    func testAReadingFromAnotherTimeIsNotUsed() {
        XCTAssertNil(DriveWeather.reading(feed([("2026-12-29T17:00:00+00:00", full)]), near: noon, t: 0, lat: 37.35, lng: -121.9))
        XCTAssertNil(DriveWeather.reading(Data("<html>".utf8), near: noon, t: 0, lat: 37.35, lng: -121.9))
    }

    func testPlacesAreRounded() {
        let short = DriveWeather.asks(for: drive([[37.3312, -121.8907, 0], [37.3412, -121.8907, 600]]))
        XCTAssertEqual(short.count, 1)
        XCTAssertEqual(DriveWeather.asks(for: drive([[37.3312, -121.8907, 0], [37.8, -121.8907, 3600]])).map(\.t), [0, 1800, 3600])
        for a in short { XCTAssertEqual(a.lat, 37.35, accuracy: 1e-9); XCTAssertEqual(a.lng, -121.9, accuracy: 1e-9) }
    }

    @MainActor func testLooksUpSavesAndAsksOnlyForWhatItNeeds() async throws {
        let history = HistoryStore(url: nil)
        let t = drive([[37.3312, -121.8907, 0], [37.3412, -121.8907, 600]], start: noon.addingTimeInterval(-300))
        let old = drive([[37.3312, -121.8907, 0], [37.3412, -121.8907, 600]], start: noon.addingTimeInterval(-9 * 86_400))
        history.setDemo([t, old])
        var asked: [String] = []
        let readings = feed([("2026-12-29T19:53:00+00:00", full)])
        let service = DriveWeatherService { url in
            asked.append(url.absoluteString)
            if url.path.hasPrefix("/points/") { return Data(#"{"properties":{"observationStations":"https://api.weather.gov/gridpoints/MTR/99,82/stations"}}"#.utf8) }
            if url.path.hasPrefix("/gridpoints/") { return Data(#"{"features":[{"properties":{"stationIdentifier":"KSJC"}}]}"#.utf8) }
            return readings
        }
        await service.update(t.id, in: history, now: noon.addingTimeInterval(1200))
        await service.update(old.id, in: history, now: noon.addingTimeInterval(1200))
        let w = try XCTUnwrap(history.trip(id: t.id)?.weather)
        XCTAssertEqual(w.short, "59°F, Light Rain")
        XCTAssertTrue(w.final)
        XCTAssertNil(history.trip(id: old.id)?.weather)            // the service only keeps a week
        XCTAssertEqual(asked.count, 3)
        XCTAssertEqual(asked.first, "https://api.weather.gov/points/37.35,-121.90")
        XCTAssertFalse(asked.joined().contains("37.33"))
    }

    func testOlderDrivesStillOpenAndWeatherIsSaved() throws {
        var t = drive([[37.33, -121.89, 0], [37.34, -121.89, 90]])
        let plain = try JSONEncoder().encode(t)
        XCTAssertNil(try JSONDecoder().decode(TripRecord.self, from: plain).weather)
        t.weather = DriveWeather(samples: [.init(t: 45, tempF: 61, text: "Clear", measured: t.start)], final: true)
        XCTAssertEqual(try JSONDecoder().decode(TripRecord.self, from: JSONEncoder().encode(t)).weather, t.weather)
    }
}
