import XCTest
@testable import SpeedWatch

/// Private driving stats: hard moments, stop signs, traffic lights, totals.
final class DrivingStatsTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_790_000_000)
    private let lat0 = 37.33, lng0 = -121.89
    private func north(_ m: Double) -> Double { lat0 + m / 111_195 }
    private func east(_ m: Double) -> Double { lng0 + m / (111_195 * cos(lat0 * .pi / 180)) }

    private func defaults() -> UserDefaults {
        let name = "stops-\(UUID().uuidString)"
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: name) }
        return UserDefaults(suiteName: name)!
    }

    /// Drives north past a sign 200 m up the road; `speed` gives m/s at each distance.
    private func pass(sign heading: Double = 0, aside: Double = 3, course: Double = 0, accuracy: Double = 5,
                      noise: Double = 0, lights: SignalMap? = nil, offset: Double = 0, speed: (Double) -> Double) -> [StopWatcher.Pass] {
        let map = StopSignMap([StopSign(lat: north(200), lng: lng0, heading: heading)], defaults: defaults())
        var w = StopWatcher(map: map, lights: lights), out: [StopWatcher.Pass] = []
        var x = offset, t = 0.0, n = 0
        while x < 330, t < 400 {
            let v = speed(x)
            let jitter = noise * (n % 2 == 0 ? 1 : -1)
            out += w.add(lat: north(x + jitter), lng: east(aside - jitter), mps: v, course: v < 0.5 ? -1 : course,
                         at: t0 + t, accuracy: accuracy, speedAccuracy: 0.5)
            for _ in 0..<10 { x += speed(x) * 0.1 }      // the car keeps moving between readings
            x += 0.02
            t += 1; n += 1
        }
        return out
    }

    /// Brakes at 0.25 g to `low` at the line, then pulls away.
    private func slowing(to low: Double, from cruise: Double = 13, at stop: Double = 198) -> (Double) -> Double {
        { x in min(cruise, max(low, sqrt(low * low + 2 * 2.45 * abs(x - stop)))) }
    }

    func testDrivingStraightThroughIsMissed() throws {
        let p = try XCTUnwrap(pass { _ in 13 }.first)
        XCTAssertTrue(p.missed)
        XCTAssertEqual(p.slowestMph, 29, accuracy: 0.5)
    }

    func testARealStopIsNeverMissedWhereverTheReadingsFall() {
        for offset in stride(from: 0.0, to: 13, by: 1) {
            for noise in [0.0, 4] {
                let p = pass(noise: noise, offset: offset, speed: slowing(to: 0.3))
                XCTAssertEqual(p.count, 1, "offset \(offset)")
                XCTAssertFalse(p.contains(where: \.missed), "offset \(offset) noise \(noise)")
            }
        }
        // Stopping well before the line, or a little past it.
        XCTAssertFalse(pass(speed: slowing(to: 0.3, at: 172)).contains(where: \.missed))
        XCTAssertFalse(pass(speed: slowing(to: 0.3, at: 208)).contains(where: \.missed))
    }

    func testASlowRollIsNotCounted() {
        XCTAssertEqual(pass(speed: slowing(to: 2.5)).map(\.missed), [false])
    }

    func testCrossTrafficAndTheOtherDirectionAreNotBlamed() {
        XCTAssertTrue(pass(sign: 90) { _ in 13 }.isEmpty)
        XCTAssertTrue(pass(sign: 180) { _ in 13 }.isEmpty)
        XCTAssertTrue(pass(aside: 22) { _ in 13 }.isEmpty)          // a road alongside
        XCTAssertTrue(pass { _ in 29 }.isEmpty)                     // freeway speed: not this road
    }

    func testPoorGPSIsNotJudged() {
        XCTAssertTrue(pass(accuracy: 40) { _ in 13 }.isEmpty)
        XCTAssertTrue(pass(accuracy: -1) { _ in 13 }.isEmpty)
    }

    func testSignsAtAWorkingLightAreSkipped() {
        let lights = SignalMap([StopSignMap([StopSign(lat: north(210), lng: lng0, heading: 0)], defaults: defaults())])
        XCTAssertTrue(pass(lights: lights) { _ in 13 }.isEmpty)
    }

    func testMapRoundTripsAndRemembersRemovedSigns() throws {
        let d = defaults()
        let map = StopSignMap([StopSign(lat: 37.5, lng: -122, heading: 270), StopSign(lat: 37.3, lng: -121.9, heading: 90)], defaults: d)
        XCTAssertEqual(map.count, 2)
        let s = try XCTUnwrap(map.near(lat: 37.3, lng: -121.9).first)
        XCTAssertEqual(s.heading, 90, accuracy: 1)
        XCTAssertNil(map.signs(lat: 37...38, lng: -123 ... -121, limit: 1))
        map.markNotThere(s)
        XCTAssertTrue(map.near(lat: 37.3, lng: -121.9).isEmpty)
        XCTAssertEqual(StopSignMap(data: Data([1, 2, 3])).count, 0)
    }

    func testBundledMapsLoad() throws {
        XCTAssertGreaterThan(StopSignMap.shared.count, 700_000)
        let sj = try XCTUnwrap(StopSignMap.shared.signs(lat: 37.25...37.38, lng: -121.95 ... -121.82))
        XCTAssertGreaterThan(sj.count, 3000)
        XCTAssertFalse(SignalMap.shared.near(lat: 37.337655, lng: -121.891675, metres: 30).isEmpty)   // First & St John
        let start = Date()
        for i in 0..<1000 { _ = StopSignMap.shared.near(lat: 37.3 + Double(i) * 1e-5, lng: -121.9) }
        XCTAssertLessThan(Date().timeIntervalSince(start), 5)       // once a second while driving
    }

    // MARK: Traffic lights

    private func lightPass(wait: Int, at stop: Double = 170) -> [LightWatcher.Pass] {
        // San José's list and OpenStreetMap both have this one.
        let maps = [5.0, -8].map { StopSignMap([StopSign(lat: north(200 + $0), lng: lng0, heading: 0)], defaults: defaults()) }
        var w = LightWatcher(map: SignalMap(maps)), out: [LightWatcher.Pass] = []
        var x = 0.0, t = 0.0, held = 0
        while x < 400 {
            let hold = x >= stop && held < wait
            if let p = w.add(lat: north(x), lng: east(4), mps: hold ? 0 : 10, at: t0 + t, accuracy: 5) { out.append(p) }
            if hold { held += 1 } else { x += 10 }
            t += 1
        }
        return out
    }

    func testLightsCountOnceWithTheWait() {
        XCTAssertEqual(lightPass(wait: 0).map(\.wait), [0])
        let p = lightPass(wait: 40)
        XCTAssertEqual(p.count, 1)
        XCTAssertEqual(p[0].wait, 40, accuracy: 2)
        XCTAssertEqual(lightPass(wait: 30, at: 100).first?.wait ?? 0, 30, accuracy: 2)   // back in the queue
        XCTAssertEqual(lightPass(wait: 30, at: 10).map(\.wait), [0])                      // a stop somewhere else
    }

    // MARK: Hard moments

    private func record(brakeG: Double, launchG: Double = 0.1) throws -> TripRecord {
        var r = TripRecorder(), t = 0.0, x = 0.0, v = 3.0
        func tick() { r.add(.init(lat: north(x), lng: lng0, speed: v, time: t0 + t, speedAccuracy: 0.5, course: 0, accuracy: 5)); x += v; t += 1 }
        for _ in 0..<6 {
            while v < 20 { v = min(20, v + launchG * 9.80665); tick() }
            for _ in 0..<8 { tick() }
            while v > 3 { v = max(3, v - brakeG * 9.80665); tick() }
            for _ in 0..<3 { tick() }
        }
        return try XCTUnwrap(r.finish(at: t0 + t))
    }

    func testHardBrakesAreCountedWithPlaceAndTime() throws {
        let hard = try XCTUnwrap(record(brakeG: 0.45).detail)
        XCTAssertEqual(hard.count(.brake), 6)
        XCTAssertEqual(hard.count(.launch), 0)
        XCTAssertEqual(hard.peakBrake, 0.43, accuracy: 0.03)
        XCTAssertEqual(hard.worst?.kind, .brake)
        let e = try XCTUnwrap(hard.events.first)
        XCTAssertGreaterThan(e.t, 0); XCTAssertLessThan(e.t, 60)
        XCTAssertGreaterThan(e.lat, lat0)
        let gentle = try XCTUnwrap(record(brakeG: 0.2).detail)
        XCTAssertEqual(gentle.events, [])
        XCTAssertEqual(gentle.peakBrake, 0.2, accuracy: 0.03)
        XCTAssertEqual(try XCTUnwrap(record(brakeG: 0.2, launchG: 0.4).detail).count(.launch), 6)
    }

    func testBikesAndPlanesHaveNoDetail() {
        var r = TripRecorder(kind: .aircraft)
        for i in 0..<60 { r.add(.init(lat: north(Double(i) * 60), lng: lng0, speed: 60, time: t0 + Double(i))) }
        XCTAssertNotNil(r.finish())
        XCTAssertNil(r.finish()?.detail)
    }

    func testOldDrivesStillOpenAndNewOnesRoundTrip() throws {
        let t = try record(brakeG: 0.45)
        let data = try JSONEncoder.history.encode(t)
        XCTAssertEqual(try JSONDecoder.history.decode(TripRecord.self, from: data).detail, t.detail)
        var old = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        old["detail"] = nil
        XCTAssertNil(try JSONDecoder.history.decode(TripRecord.self, from: JSONSerialization.data(withJSONObject: old)).detail)
    }

    func testJoinedDrivesKeepBothHalves() throws {
        let a = try record(brakeG: 0.45)
        var b = a
        b.id = UUID(); b.start = a.end + 60; b.end = b.start + a.duration
        b.startLat = a.endLat; b.startLng = a.endLng
        let j = try XCTUnwrap(TripStitch.merge(a, b)?.detail)
        XCTAssertEqual(j.count(.brake), 12)
        let first = try XCTUnwrap(a.detail?.events.first)
        XCTAssertEqual(j.events[6].t, first.t + a.duration + 60, accuracy: 0.01)
    }

    // MARK: Totals

    func testSummaryAndTrend() throws {
        let cal = Calendar.current, now = Date()
        func trip(_ weeksAgo: Int, smooth: Double, kind: VehicleKind = .car, detail: DriveDetail? = nil) -> TripRecord {
            let s = cal.date(byAdding: .day, value: -7 * weeksAgo, to: now)!
            return TripRecord(start: s, end: s + 1800, miles: 20, startLat: 0, startLng: 0, endLat: 0, endLng: 0, maxSpeedMph: 60,
                              kindRaw: kind, movingSeconds: 1200, stoppedSeconds: 600, smooth: smooth, smoothInputs: 10, detail: detail)
        }
        var d = DriveDetail(); d.stopSigns = 3; d.lights = [.init(t: 1, lat: 0, lng: 0, wait: 30), .init(t: 2, lat: 0, lng: 0, wait: 0)]
        let trips = [trip(0, smooth: 90, detail: d), trip(1, smooth: 80), trip(2, smooth: 70), trip(0, smooth: 10, kind: .aircraft)]
        let s = DrivingSummary(trips)
        XCTAssertEqual(s.drives, 3); XCTAssertEqual(s.miles, 60); XCTAssertEqual(s.topMph, 60)
        XCTAssertEqual(try XCTUnwrap(s.averageMph), 60, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(s.smooth), 80, accuracy: 0.01)
        XCTAssertEqual(s.detailed, 1); XCTAssertEqual(s.detail.stopSigns, 3)
        XCTAssertEqual(s.detail.lightsStopped, 1); XCTAssertEqual(s.detail.lightWait, 30)
        let w = DrivingSummary.trend(trips, now: now)
        XCTAssertEqual(w.map(\.smooth), [70, 80, 90])
        XCTAssertEqual(DrivingSummary.trendText(w), "15 points smoother than your earlier weeks.")
    }

    func testSpeedTraceIsBounded() throws {
        let t = try record(brakeG: 0.3)
        let p = SpeedTrace.points(t, limit: 20)
        XCTAssertEqual(p.count, 20)
        XCTAssertLessThanOrEqual(p.map(\.mph).max() ?? 999, t.maxSpeedMph + 0.01)
        XCTAssertEqual(p.map(\.t), p.map(\.t).sorted())
    }

    @MainActor
    func testRemovingAWrongMomentKeepsTheScore() throws {
        let h = HistoryStore(url: nil)
        let t = try record(brakeG: 0.45)
        h.setDemo([t])
        h.removeEvent(try XCTUnwrap(t.detail?.events.first?.id), from: t.id)
        XCTAssertEqual(h.trip(id: t.id)?.detail?.count(.brake), 5)
        XCTAssertEqual(h.trip(id: t.id)?.smooth, t.smooth)
    }

    /// The private numbers must not change what the leaderboard sends.
    func testNothingPrivateIsSent() throws {
        var t = try record(brakeG: 0.45); t.miles = 5
        var bare = t; bare.detail = nil
        let week = CrewDrives.weekStart(t.start, calendar: .current)
        XCTAssertEqual(DriverBoard.week([t], week), DriverBoard.week([bare], week))
    }
}
