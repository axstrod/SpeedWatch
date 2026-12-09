import XCTest
@testable import SpeedWatch

final class DriveHistoryTests: XCTestCase {
    let lat0 = 37.30, lng0 = -121.90
    func east(_ m: Double) -> Double { lng0 + m / (111_320 * cos(lat0 * .pi / 180)) }
    let t0 = Date(timeIntervalSince1970: 1_780_000_000)   // 2026

    func drive(_ r: inout TripRecorder, metres: Double, step: Double = 15, speed: Double = 15) {
        var x = 0.0, t = t0
        while x <= metres {
            r.add(.init(lat: lat0, lng: east(x), speed: speed, time: t))
            x += step; t += step / speed
        }
    }

    func testMilesAndPath() throws {
        var r = TripRecorder()
        drive(&r, metres: 3218.7)            // 2 miles
        let trip = try XCTUnwrap(r.finish())
        XCTAssertEqual(trip.miles, 2, accuracy: 0.02)
        XCTAssertEqual(trip.maxSpeedMph, 33.6, accuracy: 0.1)
        XCTAssertEqual(trip.duration, 214.5, accuracy: 1)
        XCTAssertGreaterThan(trip.path.count, 60)
        XCTAssertLessThan(trip.path.count, 115)   // one point per 30–45 m at 15 m fix spacing
    }

    func testShortTripIsDiscarded() {
        var r = TripRecorder()
        drive(&r, metres: 100)
        XCTAssertNil(r.finish())
        XCTAssertNil(TripRecorder().finish())
    }

    func testGPSJumpIsIgnored() throws {
        var r = TripRecorder()
        drive(&r, metres: 1000)
        let before = r.miles
        let last = try XCTUnwrap(r.last)
        // 5 km away one second later: impossible, so dropped.
        r.add(.init(lat: lat0 + 0.045, lng: last.lng, speed: 15, time: last.time + 1))
        XCTAssertEqual(r.miles, before, accuracy: 0.0001)
        XCTAssertEqual(r.last?.lat, last.lat)
    }

    func testCSVHasLogFieldsTotalsAndEscaping() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let trips = [
            TripRecord(start: t0, end: t0 + 1200, miles: 10, startLat: 0, startLng: 0, endLat: 0, endLng: 0,
                       startAddress: "1 Main St, San Jose", endAddress: "Office", isBusiness: true,
                       purpose: "Client \"Acme\" meeting"),
            TripRecord(start: t0 + 3600, end: t0 + 4000, miles: 3, startLat: 0, startLng: 0, endLat: 0, endLng: 0,
                       startAddress: "=HYPERLINK(1)", endAddress: "Home"),
        ]
        let odo = [OdometerReading(date: t0, miles: 42000, note: "start of year")]
        let all = MileageLog.csv(trips: trips, odometer: odo, year: 2026, businessOnly: false, calendar: cal)
        let lines = all.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        XCTAssertEqual(lines[0], "Date,Start time,End time,From,To,Vehicle,Miles,Business,Purpose,Deduction (USD)")
        XCTAssertTrue(lines[1].contains("\"1 Main St, San Jose\",Office,Car,10.0,Yes,\"Client \"\"Acme\"\" meeting\",7.25"), lines[1])
        XCTAssertTrue(lines[2].contains(",'=HYPERLINK(1),Home,Car,3.0,No,,"), lines[2])
        XCTAssertTrue(all.contains("Total business miles (car),10.0"))
        XCTAssertTrue(all.contains("Estimated deduction (USD),7.25"))
        XCTAssertTrue(all.contains("42000,start of year"))

        let business = MileageLog.csv(trips: trips, odometer: [], year: 2026, businessOnly: true, calendar: cal)
        XCTAssertFalse(business.contains("Home"))
        XCTAssertEqual(MileageLog.csv(trips: trips, odometer: [], year: 2025, businessOnly: false, calendar: cal)
            .split(separator: "\n").count, 4)   // header + 3 total lines, no trips
    }

    func testOnlyCarsGetTheStandardRate() {
        var moto = TripRecord(start: t0, end: t0 + 600, miles: 20, startLat: 0, startLng: 0, endLat: 0, endLng: 0,
                              isBusiness: true, kindRaw: .motorcycle)
        XCTAssertFalse(moto.isDeductible)
        let csv = MileageLog.csv(trips: [moto], odometer: [], year: 2026, businessOnly: true)
        XCTAssertTrue(csv.contains("Motorcycle,20.0,Yes,,\n"), csv)
        XCTAssertTrue(csv.contains("Estimated deduction (USD),0.00"))
        moto.kindRaw = nil
        XCTAssertTrue(moto.isDeductible)
    }

    func testAircraftSpeedsAreNotTreatedAsJumps() throws {
        var r = TripRecorder(kind: .aircraft)
        drive(&r, metres: 20_000, step: 200, speed: 200)    // 200 m/s ≈ 447 mph
        let trip = try XCTUnwrap(r.finish())
        XCTAssertEqual(trip.miles, 12.4, accuracy: 0.1)
        XCTAssertEqual(trip.kind, .aircraft)
        var car = TripRecorder(kind: .car)
        drive(&car, metres: 20_000, step: 200, speed: 200)
        XCTAssertLessThan(car.miles, 0.2)                 // a car can't do that: all jumps
    }

    func testMileageRate() {
        XCTAssertEqual(MileageRate.rate(for: 2026), 0.725)
        XCTAssertEqual(MileageRate.rate(for: 2025), 0.70)
        XCTAssertEqual(MileageRate.rate(for: 2030), 0.725)   // newest known until updated
    }

    @MainActor
    func testStoreTotalsAndEdits() {
        let store = HistoryStore(url: nil)
        let cal = Calendar.current
        let year = cal.component(.year, from: .now)
        var t = TripRecord(start: .now, end: .now, miles: 12, startLat: 0, startLng: 0, endLat: 0, endLng: 0,
                           startAddress: "A", endAddress: "B")
        store.add(t)
        XCTAssertEqual(store.totals(year: year).business, 0)
        t.isBusiness = true
        store.update(t)
        XCTAssertEqual(store.totals(year: year).business, 12)
        XCTAssertEqual(store.totals(year: year).count, 1)
        store.delete([t.id])
        XCTAssertTrue(store.trips.isEmpty)
    }
}
