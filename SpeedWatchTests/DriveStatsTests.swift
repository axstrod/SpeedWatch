import XCTest
@testable import SpeedWatch

final class DriveStatsTests: XCTestCase {
    var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        c.firstWeekday = 1
        return c
    }()
    func day(_ d: Int, _ h: Int = 9, month: Int = 12) -> Date {
        cal.date(from: DateComponents(year: 2026, month: month, day: d, hour: h))!
    }
    func trip(_ start: Date, miles: Double, mins: Double = 30, end: (Double, Double) = (37.3, -121.9)) -> TripRecord {
        TripRecord(start: start, end: start + mins * 60, miles: miles, startLat: 0, startLng: 0,
                   endLat: end.0, endLng: end.1)
    }

    lazy var trips = [
        trip(day(1), miles: 10),                          // Tue, previous week
        trip(day(7), miles: 5, end: (37.31, -121.9)),     // Mon
        trip(day(8), miles: 7),                           // Tue
        trip(day(8, 18), miles: 3, end: (37.4, -121.8)),  // Tue evening
        trip(day(9), miles: 2, mins: 60),                 // Wed (today)
        trip(day(15, month: 11), miles: 40),              // November
    ]
    var now: Date { day(9, 20) }

    func testTotals() {
        let t = DriveStats.totals(trips)
        XCTAssertEqual(t.miles, 67)
        XCTAssertEqual(t.drives, 6)
        XCTAssertEqual(t.hours, 3.5, accuracy: 0.001)
        XCTAssertEqual(t.places, 3)
    }

    func testWeekRecapAndChange() {
        let week = DriveStats.trips(trips, in: DriveStats.interval(.week, now: now, calendar: cal))
        let prev = DriveStats.trips(trips, in: DriveStats.previous(.week, now: now, calendar: cal))
        XCTAssertEqual(DriveStats.totals(week).miles, 17)
        XCTAssertEqual(DriveStats.totals(prev).miles, 10)
        XCTAssertEqual(DriveStats.change(17, vs: 10), 70)
        XCTAssertNil(DriveStats.change(5, vs: 0))
    }

    func testBars() {
        let w = DriveStats.bars(trips, period: .week, now: now, calendar: cal)
        XCTAssertEqual(w.count, 7)
        XCTAssertEqual(w.map(\.miles), [0, 5, 10, 2, 0, 0, 0])   // Sun..Sat
        let y = DriveStats.bars(trips, period: .year, now: now, calendar: cal)
        XCTAssertEqual(y.count, 12)
        XCTAssertEqual(y[10].miles, 40)
        XCTAssertEqual(y[11].miles, 27)
        let all = DriveStats.bars(trips, period: .all, now: now, calendar: cal)
        XCTAssertEqual(all.count, 2)                             // Nov, Dec
    }

    func testRecords() {
        let r = DriveStats.records(trips, calendar: cal)
        XCTAssertEqual(r.longestDrive?.miles, 40)
        XCTAssertEqual(r.longestDay?.miles, 40)
        XCTAssertEqual(r.bestWeek?.miles, 40)
        XCTAssertEqual(r.longestStreakDays, 3)                   // Dec 7, 8, 9
        XCTAssertEqual(DriveStats.records([], calendar: cal).longestStreakDays, 0)
    }
}
