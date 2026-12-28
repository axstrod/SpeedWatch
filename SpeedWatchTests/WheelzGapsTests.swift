import CoreLocation
import XCTest
@testable import SpeedWatch

/// Fixes for what Wheelz's 1-3 star reviews complain about.
@MainActor
final class WheelzGapsTests: XCTestCase {
    let lat0 = 37.30, lng0 = -121.90
    func east(_ m: Double) -> Double { lng0 + m / (111_320 * cos(lat0 * .pi / 180)) }
    let t0 = Date(timeIntervalSince1970: 1_780_000_000)

    // "keeps saying I went 140+ mph when I most certainly did not"
    func testSingleSpeedSpikeIsNotTopSpeed() throws {
        var r = TripRecorder()
        var x = 0.0, t = t0
        for i in 0..<200 {
            let spike = i == 100
            r.add(.init(lat: lat0, lng: east(x), speed: spike ? 63 : 15, time: t, speedAccuracy: 1))
            x += 15; t += 1
        }
        let trip = try XCTUnwrap(r.finish())
        XCTAssertEqual(trip.maxSpeedMph, 33.6, accuracy: 0.2)
    }

    func testInaccurateSpeedIsIgnored() throws {
        var r = TripRecorder()
        var x = 0.0, t = t0
        for _ in 0..<200 {
            r.add(.init(lat: lat0, lng: east(x), speed: 40, time: t, speedAccuracy: 8))   // GPS unsure
            x += 15; t += 1
        }
        XCTAssertEqual(try XCTUnwrap(r.finish()).maxSpeedMph, 0)
    }

    func testSpeedThatDisagreesWithDistanceIsIgnored() throws {
        var r = TripRecorder()
        var x = 0.0, t = t0
        for i in 0..<200 {
            // Parked at a light for 20 s with the GPS reporting 60 m/s twice.
            let parked = (100..<120).contains(i)
            r.add(.init(lat: lat0, lng: east(x), speed: parked && i < 102 ? 60 : (parked ? 0 : 15), time: t))
            if !parked { x += 15 }
            t += 1
        }
        let trip = try XCTUnwrap(r.finish())
        XCTAssertEqual(trip.maxSpeedMph, 33.6, accuracy: 0.2)
        XCTAssertEqual(try XCTUnwrap(trip.stoppedSeconds), 20, accuracy: 1.5)
        XCTAssertEqual(try XCTUnwrap(trip.movingSeconds), 179, accuracy: 1.5)
    }

    // "4 presses to set the destination"
    func testRecentDestinationsDedupeAndCap() {
        var list: [RecentDestination] = []
        for i in 0..<10 { list = RecentDestinations.adding(.init(name: "P\(i)", lat: 37 + Double(i) * 0.01, lng: -122), to: list) }
        XCTAssertEqual(list.count, RecentDestinations.limit)
        XCTAssertEqual(list.first?.name, "P9")
        list = RecentDestinations.adding(.init(name: "P5 again", lat: 37.05 + 0.0001, lng: -122), to: list)
        XCTAssertEqual(list.first?.name, "P5 again")
        XCTAssertEqual(list.filter { $0.name.hasPrefix("P5") }.count, 1)
    }

    // "asking me to rate it without using it"
    func testReviewPromptWaitsForRealUse() {
        let now = t0
        let old = now.addingTimeInterval(-10 * 86_400)
        XCTAssertFalse(ReviewPrompt.shouldAsk(savedDrives: 2, firstLaunch: old, lastAsked: nil, busy: false, now: now))
        XCTAssertFalse(ReviewPrompt.shouldAsk(savedDrives: 5, firstLaunch: now.addingTimeInterval(-3600), lastAsked: nil, busy: false, now: now))
        XCTAssertFalse(ReviewPrompt.shouldAsk(savedDrives: 5, firstLaunch: old, lastAsked: nil, busy: true, now: now))
        XCTAssertTrue(ReviewPrompt.shouldAsk(savedDrives: 5, firstLaunch: old, lastAsked: nil, busy: false, now: now))
        XCTAssertFalse(ReviewPrompt.shouldAsk(savedDrives: 5, firstLaunch: old, lastAsked: now.addingTimeInterval(-30 * 86_400), busy: false, now: now))
    }

    // "sometimes gets triggered by trains"
    func testCarLinkOnlyAllowsPairedStereoOrCarPlay() {
        let car = UUID()
        let pairs = [CarLink.Pairing(uid: "BT-1", name: "WRX Stereo", vehicleID: car)]
        XCTAssertFalse(CarLink.allowsAutoStart(outputs: [], pairings: pairs))
        XCTAssertFalse(CarLink.allowsAutoStart(outputs: [.init(uid: "AirPods", name: "AirPods", isCarPlay: false)], pairings: pairs))
        XCTAssertTrue(CarLink.allowsAutoStart(outputs: [.init(uid: "BT-1", name: "WRX Stereo", isCarPlay: false)], pairings: pairs))
        XCTAssertTrue(CarLink.allowsAutoStart(outputs: [.init(uid: "cp", name: "CarPlay", isCarPlay: true)], pairings: []))
        XCTAssertEqual(CarLink.match([.init(uid: "BT-1", name: "x", isCarPlay: false)], pairings: pairs)?.vehicleID, car)
    }

    @MainActor
    func testPairingIsRememberedPerCar() throws {
        let d = try XCTUnwrap(UserDefaults(suiteName: "carlink-test-\(UUID())"))
        let link = CarLink(defaults: d, observe: false)
        let a = UUID(), b = UUID()
        XCTAssertNil(link.pairCurrent(with: a, outputs: []))
        XCTAssertEqual(link.pairCurrent(with: a, outputs: [.init(uid: "S1", name: "Z4", isCarPlay: false)]), "Z4")
        link.pairCurrent(with: b, outputs: [.init(uid: "S1", name: "Z4", isCarPlay: false)])   // same stereo moves to b
        XCTAssertNil(link.pairing(for: a))
        XCTAssertEqual(link.pairing(for: b)?.name, "Z4")
        XCTAssertEqual(CarLink(defaults: d, observe: false).pairings.count, 1)
    }

    // "1st time tracking my ride and it's a straight line from start to finish"
    func testGapDetectionAndSplice() {
        let path: [[Double]] = [[37.30, -121.90, 0], [37.3003, -121.90, 10], [37.32, -121.90, 100], [37.3203, -121.90, 110]]
        XCTAssertEqual(RouteRepair.gaps(in: path), [1])
        // A road route about 50 m between points.
        let fill = (0...40).map { k in
            CLLocationCoordinate2D(latitude: 37.3003 + (37.32 - 37.3003) * Double(k) / 40, longitude: -121.90 + (k % 2 == 0 ? 0 : 0.0002))
        }
        let out = RouteRepair.splice(path, after: 1, fill: fill)
        XCTAssertEqual(out.count, path.count + 39)
        XCTAssertEqual(out[2][0], fill[1].latitude, accuracy: 1e-9)
        XCTAssertEqual(out[2][2], 10 + 90.0 / 40, accuracy: 0.01)
        XCTAssertEqual(out[40][2], 10 + 90.0 * 39 / 40, accuracy: 0.01)
        XCTAssertEqual(RouteRepair.gaps(in: out), [])
    }

    func testAutoRecordModeMigratesOldSwitch() throws {
        let d = try XCTUnwrap(UserDefaults(suiteName: "automode-\(UUID())"))
        XCTAssertEqual(AutoRecordMode.load(d), .never)
        d.set(true, forKey: "autoDetectDrives")
        XCTAssertEqual(AutoRecordMode.load(d), .always)
        d.set("whileOpen", forKey: AutoRecordMode.key)
        XCTAssertEqual(AutoRecordMode.load(d), .whileOpen)
    }

    func testHeatLevelsAndRuns() {
        XCTAssertEqual(DriveHeat.level(count: 1, peak: 50), 0)
        XCTAssertEqual(DriveHeat.level(count: 50, peak: 50), DriveHeat.levels - 1)
        XCTAssertGreaterThan(DriveHeat.level(count: 3, peak: 50), 0)
        func trip(_ lng: Double) -> TripRecord {
            TripRecord(start: t0, end: t0 + 600, miles: 1, startLat: 37.3, startLng: lng, endLat: 37.31, endLng: lng,
                       path: (0..<40).map { [37.3 + Double($0) * 0.0003, lng, Double($0)] })
        }
        // The same road three times plus a one-off road.
        let heat = DriveHeat.build([trip(-121.9), trip(-121.9), trip(-121.9), trip(-121.95)])
        XCTAssertEqual(heat.peak, 3)
        XCTAssertTrue(heat.runs.contains { $0.level == DriveHeat.levels - 1 })
        XCTAssertTrue(heat.runs.contains { $0.level == 0 })
        XCTAssertEqual(heat.runs.first?.level, 0)       // cool lines draw first
    }

    /// Hundreds of drives on one road draw it once; a road that only crosses it stays whole.
    func testHeatmapDrawsASharedRoadOnce() {
        func trip(_ path: [[Double]]) -> TripRecord {
            TripRecord(start: t0, end: t0 + 600, miles: 1, startLat: 37.3, startLng: -121.9, endLat: 37.4, endLng: -121.9, path: path)
        }
        let commute = trip((0..<500).map { [37.3 + Double($0) * 0.0002, -121.9, Double($0)] })
        let crossing = trip((0..<500).map { [37.35, -121.95 + Double($0) * 0.0002, Double($0)] })
        let heat = DriveHeat.build(Array(repeating: commute, count: 300) + [crossing])
        XCTAssertEqual(heat.peak, 301)
        XCTAssertLessThan(heat.runs.reduce(0) { $0 + $1.coords.count }, 1100)
        let west = heat.runs.flatMap(\.coords).map(\.longitude)
        XCTAssertEqual(west.min() ?? 0, -121.95, accuracy: 0.0005)
        XCTAssertEqual(west.max() ?? 0, -121.8502, accuracy: 0.0005)
        XCTAssertLessThanOrEqual(heat.runs.count, 6)
    }

    func testSpeedRating() throws {
        XCTAssertEqual(SpeedRating.make(averageMph: 0, topMph: 0).score, 0)
        XCTAssertEqual(SpeedRating.make(averageMph: 60, topMph: 186).score, 100)
        let city = SpeedRating.make(averageMph: 22, topMph: 40)
        XCTAssertEqual(city.label, "Easy")          // 22/60*60 + 40/186*40 = 30.6
        XCTAssertEqual(city.letter, "D")
        XCTAssertEqual(SpeedRating.letter(topMph: 65), "K")
        XCTAssertEqual(SpeedRating.letter(topMph: 140), "V")
        XCTAssertEqual(SpeedRating.letter(topMph: 186), "Y")
        XCTAssertEqual(SpeedRating.letter(topMph: 190), "(Y)")
        let t = TripRecord(start: t0, end: t0 + 1800, miles: 20, startLat: 0, startLng: 0, endLat: 0, endLng: 0,
                           maxSpeedMph: 70, movingSeconds: 1200, stoppedSeconds: 600)
        let r = try XCTUnwrap(SpeedRating.of(t))
        XCTAssertEqual(r.averageMph, 60, accuracy: 0.01)   // moving time, not stopped time
        XCTAssertEqual(r.score, 75)                  // 60 + 70/186*40 = 75.05
        XCTAssertEqual(r.letter, "L")
    }

    func testCrewWeekTotalsAndAlerts() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        // 2026-12-16 is a Wednesday; its week starts Monday 2026-12-14.
        let wed = cal.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 9))!
        XCTAssertEqual(CrewDrives.weekStart(wed, calendar: cal), "2026-12-14")
        let sun = cal.date(from: DateComponents(year: 2026, month: 12, day: 20, hour: 22))!
        XCTAssertEqual(CrewDrives.weekStart(sun, calendar: cal), "2026-12-14")
        let trips = [
            TripRecord(start: wed, end: wed + 900, miles: 10.04, startLat: 0, startLng: 0, endLat: 0, endLng: 0, movingSeconds: 800),
            TripRecord(start: sun, end: sun + 600, miles: 5, startLat: 0, startLng: 0, endLat: 0, endLng: 0),
            TripRecord(start: wed - 7 * 86_400, end: wed, miles: 99, startLat: 0, startLng: 0, endLat: 0, endLng: 0),
        ]
        let t = CrewDrives.totals(trips, week: "2026-12-14", calendar: cal)
        XCTAssertEqual(t.miles, 15.0, accuracy: 0.01)
        XCTAssertEqual(t.drives, 2)
        XCTAssertEqual(t.seconds, 1400)

        let a = UUID()
        let row = CrewDrives.DrivingNow(userID: a, handle: "z4shane", car: nil, startedAt: t0)
        XCTAssertEqual(CrewDrives.newStarts([row], seen: [:]).count, 1)
        XCTAssertEqual(CrewDrives.newStarts([row], seen: [a: t0]).count, 0)
        XCTAssertEqual(CrewDrives.newStarts([row], seen: [a: t0 - 3600]).count, 1)   // a new drive
    }

    func testClusterClock() {
        XCTAssertEqual(TripClusterStats.clock(42), "0:42")
        XCTAssertEqual(TripClusterStats.clock(3912), "1:05:12")
    }
}
