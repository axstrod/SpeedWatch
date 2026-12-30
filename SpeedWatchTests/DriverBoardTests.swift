import XCTest
@testable import SpeedWatch

/// The free Leaderboard: whole-drive smoothness, what counts, weekly totals.
final class DriverBoardTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_790_000_000)

    /// Drives a course of stops and right-angle turns, changing speed at `g`,
    /// with a GPS reading every second.
    private func drive(g: Double, cruise: Double = 14, blocks: Int = 8, turnSeconds: Double) -> DriveSmoothness {
        var s = DriveSmoothness()
        var t = 0.0, v = 1.0, course = 0.0
        func tick() { s.add(mps: v, course: course, at: t0 + t, speedAccuracy: 0.5); t += 1 }
        for _ in 0..<blocks {
            while v < cruise { v = min(cruise, v + g * 9.80665); tick() }
            for _ in 0..<10 { tick() }
            while v > 6 { v = max(6, v - g * 9.80665); tick() }
            let step = 90 / turnSeconds
            for _ in 0..<Int(turnSeconds) { course = (course + step).truncatingRemainder(dividingBy: 360); tick() }
            tick(); tick()
        }
        return s
    }

    func testGentleDrivingBeatsHardDriving() throws {
        let gentle = try XCTUnwrap(drive(g: 0.12, turnSeconds: 8).result())
        let hard = try XCTUnwrap(drive(g: 0.45, turnSeconds: 3).result())
        XCTAssertGreaterThan(gentle.score, 85)
        XCTAssertLessThan(hard.score, 60)
        XCTAssertEqual(gentle.turns, 8)
        XCTAssertEqual(hard.turns, 8)
    }

    func testGoingFasterNeverHelps() throws {
        // The same roads and the same turns taken faster: more g, lower score.
        func lap(_ v: Double) -> Double {
            var s = DriveSmoothness(), course = 0.0, t = 0.0
            for i in 0..<400 {
                // 60 m bends, one after the other, with a straight between.
                if Int(Double(i) * v / 120) % 2 == 0 { course += v / 60 * 180 / .pi }
                s.add(mps: v, course: course.truncatingRemainder(dividingBy: 360), at: t0 + t, speedAccuracy: 0.5)
                t += 1
            }
            return s.result()?.score ?? 0
        }
        XCTAssertGreaterThan(lap(10), lap(14))
        XCTAssertGreaterThan(lap(14), lap(18))
    }

    func testFreewayCruisingAddsNothing() {
        var s = DriveSmoothness()
        for i in 0..<3600 { s.add(mps: 29 + 0.3 * sin(Double(i)), course: 90, at: t0 + Double(i), speedAccuracy: 0.5) }
        XCTAssertNil(s.result())
    }

    func testBadGPSIsIgnored() {
        var s = DriveSmoothness()
        for i in 0..<200 {   // speeds jumping about, but marked as inaccurate
            s.add(mps: i % 2 == 0 ? 5 : 25, course: Double(i * 40 % 360), at: t0 + Double(i), speedAccuracy: 8)
        }
        XCTAssertNil(s.result())
        for i in 0..<200 {   // long gaps: nothing to compare
            s.add(mps: i % 2 == 0 ? 5 : 25, course: 0, at: t0 + 1000 + Double(i) * 20, speedAccuracy: 0.5)
        }
        XCTAssertNil(s.result())
    }

    func testRecorderSavesTheScore() throws {
        var r = TripRecorder()
        var lat = 37.3, v = 5.0
        for i in 0..<400 {
            v = 14 + 8 * sin(Double(i) / 6)
            lat += v / 111_195
            r.add(.init(lat: lat, lng: -121.9, speed: v, time: t0 + Double(i), speedAccuracy: 0.5, course: 0))
        }
        let trip = try XCTUnwrap(r.finish(at: t0 + 400))
        XCTAssertNotNil(trip.smooth)
        XCTAssertGreaterThan(trip.smoothInputs ?? 0, 10)
        XCTAssertEqual(trip.turns, 0)
        let back = try JSONDecoder().decode(TripRecord.self, from: JSONEncoder().encode(trip))
        XCTAssertEqual(back.smooth, trip.smooth)
    }

    // MARK: What counts

    private func trip(_ start: Date, miles: Double = 10, smooth: Double? = 90, inputs: Int = 20, turns: Int = 8,
                      mph: Double = 60, alerts: Int = 0, kind: VehicleKind = .car) -> TripRecord {
        TripRecord(start: start, end: start + 1200, miles: miles, startLat: 0, startLng: 0, endLat: 0, endLng: 0,
                   overLimitAlerts: alerts, maxSpeedMph: mph, kindRaw: kind, movingSeconds: 1000,
                   smooth: smooth, smoothInputs: inputs, turns: turns)
    }

    func testWhichDrivesCount() {
        XCTAssertEqual(DriverBoard.counts(trip(t0)), .yes)
        XCTAssertEqual(DriverBoard.counts(trip(t0, kind: .motorcycle)), .yes)
        XCTAssertEqual(DriverBoard.counts(trip(t0, kind: .bicycle)), .wrongVehicle)
        XCTAssertEqual(DriverBoard.counts(trip(t0, kind: .aircraft)), .wrongVehicle)
        XCTAssertEqual(DriverBoard.counts(trip(t0, smooth: nil)), .noScore)
        XCTAssertEqual(DriverBoard.counts(trip(t0, alerts: 1)), .speeding)
        XCTAssertEqual(DriverBoard.counts(trip(t0, mph: 104)), .speeding)
        XCTAssertEqual(DriverBoard.counts(trip(t0, miles: 1.2)), .tooShort)
        XCTAssertEqual(DriverBoard.counts(trip(t0, turns: 0)), .tooSimple)   // a train
    }

    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return c
    }

    func testWeekTotals() {
        let wed = cal.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 12))!
        let trips = [trip(wed, miles: 10, smooth: 90, inputs: 30), trip(wed + 7200, miles: 12, smooth: 80, inputs: 10),
                     trip(wed + 9000, miles: 40, smooth: 99, inputs: 50, alerts: 2),       // miles only
                     trip(wed + 9900, miles: 100, kind: .aircraft), trip(wed - 7 * 86_400, miles: 500)]
        var w = DriverBoard.week(trips, "2026-12-14", calendar: cal)
        XCTAssertEqual(w, DriverBoard.Week(miles: 62, seconds: 3000, drives: 3, smooth: 87.5, smoothDrives: 2, smoothMiles: 22))
        XCTAssertFalse(w.qualifies)            // two drives
        w.smoothDrives = 3
        XCTAssertTrue(w.qualifies)
        XCTAssertEqual(DriverBoard.week([], "2026-12-14", calendar: cal), DriverBoard.Week())
        XCTAssertEqual(DriverBoard.recentWeeks(now: wed, calendar: cal), ["2026-12-14", "2026-12-07"])
    }

    /// Nothing about speed, place or time of day may ever be sent.
    func testOnlyTotalsAreSent() throws {
        let body = DriverBoard.body(DriverBoard.Week(miles: 5, seconds: 600, drives: 1), week: "2026-12-14")
        XCTAssertEqual(Set(body.keys), ["p_week", "p_miles", "p_seconds", "p_drives", "p_smooth", "p_smooth_drives", "p_smooth_miles"])
        XCTAssertTrue(JSONSerialization.isValidJSONObject(body))
        XCTAssertTrue(body["p_smooth"] is NSNull)
    }

    func testJoiningEarlierDrivesTogetherAveragesTheirScores() throws {
        let a = trip(t0, smooth: 90, inputs: 30, turns: 3)
        let b = trip(t0 + 1300, smooth: 70, inputs: 10, turns: 2)
        let j = try XCTUnwrap(TripStitch.merge(a, b))
        XCTAssertEqual(try XCTUnwrap(j.smooth), 85, accuracy: 0.001)
        XCTAssertEqual(j.smoothInputs, 40)
        XCTAssertEqual(j.turns, 5)
    }

    func testTopDrives() {
        let trips = [trip(t0, miles: 5, smooth: 95, mph: 40), trip(t0 + 1, miles: 50, smooth: 80, mph: 65),
                     trip(t0 + 2, miles: 1, smooth: 99, mph: 30), trip(t0 + 3, miles: 200, mph: 150, kind: .aircraft)]
        XCTAssertEqual(TopDrives.top(trips, by: .smoothest).map(\.miles), [5, 50])
        XCTAssertEqual(TopDrives.top(trips, by: .longest).map(\.miles), [50, 5, 1])
        XCTAssertEqual(TopDrives.top(trips, by: .topSpeed).map(\.maxSpeedMph), [65, 40, 30])
    }

    @MainActor
    func testRankCardRendersAtStorySize() throws {
        let row = DriverBoard.Row(place: 3, people: 48, handle: "sidewinder", car: nil, score: 91.2, miles: 142, drives: 8, isMe: true)
        let img = try XCTUnwrap(RankCard(row: row, board: .smooth, period: .thisWeek).image)
        XCTAssertEqual(img.size.width * img.scale, 1080, accuracy: 1)
        XCTAssertEqual(img.size.height * img.scale, 1920, accuracy: 1)
        XCTAssertEqual(RankCard.title(.miles, .allTime), "Most miles, all time")
    }

    func testReportAndBlockLookUpTheExactHandle() {
        XCTAssertEqual(Community.userPath(handle: "slow_in"), "profiles?select=id&handle=eq.slow%5Fin")
        XCTAssertFalse(Community.userPath(handle: "a&id=eq.b").contains("&id="))
    }

    func testServerRowsDecode() throws {
        let json = #"[{"place":3,"people":48,"handle":"sidewinder","car":null,"score":91.2,"miles":142.3,"drives":8,"is_me":true}]"#
        let r = try Community.decoder.decode([DriverBoard.Row].self, from: Data(json.utf8))
        XCTAssertEqual(r.first?.place, 3)
        XCTAssertEqual(DriverBoardRow.value(r[0].score, .smooth), "91.2")
    }
}
