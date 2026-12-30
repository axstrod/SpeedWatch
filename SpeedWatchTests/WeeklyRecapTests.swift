import XCTest
@testable import SpeedWatch

/// Weekly recap: weeks, best drive, the tip, new roads and when the reminder goes out.
final class WeeklyRecapTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        c.firstWeekday = 1      // as on a US phone
        return c
    }()

    private func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12, _ min: Int = 0) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    private func drive(_ start: Date, miles: Double = 15, smooth: Double? = 80, turns: Int = 10, over: Int = 0, top: Double = 60,
                       kind: VehicleKind = .car, path: [[Double]] = [], detail: DriveDetail? = nil) -> TripRecord {
        TripRecord(start: start, end: start + 1800, miles: miles, startLat: 0, startLng: 0, endLat: 0, endLng: 0,
                   overLimitAlerts: over, maxSpeedMph: top, path: path, kindRaw: kind, movingSeconds: 1500, stoppedSeconds: 300,
                   smooth: smooth, smoothInputs: smooth == nil ? nil : 20, turns: turns, detail: detail)
    }

    private func detail(brakes: Int = 0, corners: Int = 0, missed: Int = 0, signs: Int = 0,
                        lost: (Double, Double, Double) = (100, 20, 30)) -> DriveDetail {
        var d = DriveDetail(lostBrake: lost.0, lostLaunch: lost.1, lostCorner: lost.2, stopSigns: signs)
        func add(_ k: DriveDetail.Kind, _ n: Int) { for i in 0..<n { d.events.append(.init(kind: k, t: Double(i), lat: 0, lng: 0, value: 0.4)) } }
        add(.brake, brakes); add(.corner, corners); add(.stopSign, missed)
        return d
    }

    private func recap(_ trips: [TripRecord], on day: Date) -> WeeklyRecap {
        WeeklyRecap(trips, week: WeeklyRecap.week(containing: day, calendar: cal), calendar: cal)
    }

    // MARK: Weeks

    func testWeekRunsMondayThroughSundayEvenOnAUSPhone() {
        let w = WeeklyRecap.week(containing: at(2026, 12, 30), calendar: cal)      // a Wednesday
        XCTAssertEqual(w.start, at(2026, 12, 28, 0))
        XCTAssertEqual(w.end, at(2027, 1, 4, 0))
        XCTAssertEqual(WeeklyRecap.week(containing: at(2027, 1, 3, 23, 59), calendar: cal), w)
        XCTAssertEqual(WeeklyRecap.key(w, calendar: cal), "2026-12-28")
        XCTAssertEqual(WeeklyRecap.week(key: "2026-12-28", calendar: cal), w)
        XCTAssertNil(WeeklyRecap.week(key: "soon", calendar: cal))
    }

    func testWeeksStepAcrossClockChanges() {
        for start in [at(2026, 3, 4), at(2026, 10, 28)] {
            let w = WeeklyRecap.week(containing: start, calendar: cal), next = WeeklyRecap.later(w, calendar: cal)
            XCTAssertEqual(next.start, w.end)
            XCTAssertEqual(WeeklyRecap.earlier(next, calendar: cal), w)
        }
    }

    func testOpensOnTheWeekThatIsDone() {
        XCTAssertEqual(WeeklyRecap.latest(now: at(2027, 1, 3), calendar: cal).start, at(2026, 12, 28, 0))      // Sunday
        XCTAssertEqual(WeeklyRecap.latest(now: at(2027, 1, 4), calendar: cal).start, at(2026, 12, 28, 0))      // Monday
        XCTAssertEqual(WeeklyRecap.latest(now: at(2027, 1, 2), calendar: cal).start, at(2026, 12, 21, 0))      // Saturday
    }

    // MARK: Smoothness and best drive

    func testTrendComparesThisWeekWithEarlierOnes() {
        let trips = [drive(at(2026, 12, 29), smooth: 84), drive(at(2026, 12, 22), smooth: 80), drive(at(2026, 12, 15), smooth: 76)]
        let r = recap(trips, on: at(2026, 12, 30))
        XCTAssertEqual(r.trend.map(\.smooth), [76, 80, 84])
        XCTAssertEqual(r.trendText, "6 points smoother than your earlier weeks.")
        XCTAssertNil(recap(Array(trips.dropFirst()), on: at(2026, 12, 30)).trendText, "a week without drives has no trend")
        XCTAssertEqual(recap(trips, on: at(2026, 12, 23)).trend.map(\.smooth), [76, 80], "an old recap doesn't see later weeks")
    }

    func testBestDriveIsTheSmoothestWithoutSpeeding() {
        let good = drive(at(2026, 12, 29), smooth: 82)
        let trips = [good, drive(at(2026, 12, 30), smooth: 95, over: 1), drive(at(2026, 12, 30, 15), smooth: 94, top: 97),
                     drive(at(2026, 12, 31), miles: 1.2, smooth: 97), drive(at(2026, 12, 31, 15), smooth: 99, kind: .bicycle)]
        let r = recap(trips, on: at(2026, 12, 30))
        XCTAssertEqual(r.best?.id, good.id)
        XCTAssertEqual(r.bestReason, .smoothest)
        XCTAssertEqual(r.summary.drives, 4, "the bicycle ride isn't driving")
    }

    func testLongestDriveStandsInWhenNothingScored() {
        let long = drive(at(2026, 12, 29), miles: 40, smooth: nil)
        let r = recap([drive(at(2026, 12, 28), smooth: nil), long, drive(at(2026, 12, 30), miles: 90, smooth: nil, top: 110)], on: at(2026, 12, 30))
        XCTAssertEqual(r.best?.id, long.id)
        XCTAssertEqual(r.bestReason, .longest)
        XCTAssertNil(recap([], on: at(2026, 12, 30)).best)
    }

    // MARK: Tip

    func testTipNamesWhatCostTheMostAndWhere() {
        let rough = drive(at(2026, 12, 29), detail: detail(brakes: 5)), other = drive(at(2026, 12, 30), detail: detail(brakes: 1))
        let t = recap([rough, other], on: at(2026, 12, 30)).tip
        XCTAssertEqual(t.kind, .braking)
        XCTAssertEqual(t.drive, rough.id)
        XCTAssertEqual(t.why, "6 hard brakes this week. Braking cost the most smoothness (67%).")
        XCTAssertEqual(recap([drive(at(2026, 12, 29), detail: detail(corners: 2, lost: (10, 10, 90)))], on: at(2026, 12, 30)).tip.kind, .cornering)
    }

    func testTipComparesRatesNotCounts() {
        let now = drive(at(2026, 12, 29), miles: 100, detail: detail(brakes: 5)), was = drive(at(2026, 12, 22), miles: 25, detail: detail(brakes: 4))
        let why = recap([now, was], on: at(2026, 12, 30)).tip.why
        XCTAssertTrue(why.hasSuffix("That's 5 per 100 miles, down from 16 last week."), why)
    }

    func testSafetyComesBeforeSmoothness() {
        let d = drive(at(2026, 12, 29), detail: detail(brakes: 9, missed: 3, signs: 6))
        XCTAssertEqual(recap([d], on: at(2026, 12, 30)).tip.kind, .stopSigns)
        XCTAssertEqual(recap([d, drive(at(2026, 12, 30), over: 2)], on: at(2026, 12, 30)).tip.kind, .overLimit)
        // One miss, or a few out of many, is as likely the map or GPS.
        XCTAssertEqual(recap([drive(at(2026, 12, 29), detail: detail(brakes: 1, missed: 1, signs: 2))], on: at(2026, 12, 30)).tip.kind, .braking)
        XCTAssertEqual(recap([drive(at(2026, 12, 29), detail: detail(brakes: 1, missed: 2, signs: 20))], on: at(2026, 12, 30)).tip.kind, .braking)
    }

    func testTipStaysQuietWithoutEnoughOrWhenAllIsWell() {
        XCTAssertEqual(recap([drive(at(2026, 12, 29), miles: 6, detail: detail(brakes: 3))], on: at(2026, 12, 30)).tip.kind, .notEnough)
        XCTAssertEqual(recap([drive(at(2026, 12, 29))], on: at(2026, 12, 30)).tip.kind, .notEnough, "older drives have no details")
        XCTAssertEqual(recap([drive(at(2026, 12, 29), smooth: 94, detail: detail())], on: at(2026, 12, 30)).tip.kind, .nothing)
    }

    // MARK: New roads

    /// `miles` along a line from a corner in San José, a point about every 40 m.
    private func road(_ dir: (Double, Double), miles: Double, from: (Double, Double) = (37.33, -121.89), aside: Double = 0) -> [[Double]] {
        let n = Int(miles * 1609.344 / 40)
        return (0...n).map { i in
            let m = Double(i) * 40
            return [from.0 + (dir.0 * m + dir.1 * aside) / 110_540, from.1 + (dir.1 * m + dir.0 * aside) / (111_320 * cos(37.33 * .pi / 180)), m / 15]
        }
    }

    func testOnlyRoadsNeverDrivenCount() {
        let old = drive(at(2026, 12, 20), path: road((1, 0), miles: 3))
        let again = drive(at(2026, 12, 29), path: road((1, 0), miles: 3, aside: 12))       // other side of the same road
        XCTAssertEqual(NewRoads.find(week: [again], earlier: [old]).miles, 0)
        let mixed = drive(at(2026, 12, 30), path: road((1, 0), miles: 3) + road((0, 1), miles: 2, from: (37.33 + 3 * 1609.344 / 110_540, -121.89)))
        let r = NewRoads.find(week: [again, mixed], earlier: [old])
        XCTAssertEqual(r.miles, 2, accuracy: 0.1)
        XCTAssertEqual(r.drives.map(\.id), [mixed.id])
        XCTAssertEqual(r.stretches.count, 1)
    }

    func testSameRoadTwiceInAWeekAndTheWayBackCountOnce() {
        let old = drive(at(2026, 12, 20), path: road((1, 0), miles: 1))
        let out = road((0, 1), miles: 2)
        let there = drive(at(2026, 12, 29), path: out + out.reversed()), repeated = drive(at(2026, 12, 30), path: out)
        let r = NewRoads.find(week: [repeated, there], earlier: [old])
        XCTAssertEqual(r.miles, 2, accuracy: 0.15)
        XCTAssertEqual(r.drives.map(\.id), [there.id])
    }

    func testLostGPSIsNotANewRoad() {
        let old = drive(at(2026, 12, 20), path: road((1, 0), miles: 1))
        let jump = drive(at(2026, 12, 29), path: [[37.40, -121.89, 0], [37.45, -121.80, 600]])
        XCTAssertEqual(NewRoads.find(week: [jump], earlier: [old]).miles, 0)
    }

    func testFirstWeekHasNoHistory() {
        let r = NewRoads.find(week: [drive(at(2026, 12, 29), path: road((1, 0), miles: 1))], earlier: [],
                              roads: [.init(name: "A Road", points: road((1, 0), miles: 1))])
        XCTAssertFalse(r.hasHistory)
        XCTAssertTrue(r.named.isEmpty)
    }

    func testNamesARoadOnceMostOfItIsDriven() {
        let lines = [NewRoads.Line(name: "North Road", points: road((1, 0), miles: 4)), .init(name: "East Road", points: road((0, 1), miles: 4)),
                     .init(name: "Long Road", points: road((0, 1), miles: 12))]
        let old = drive(at(2026, 12, 20), path: road((1, 0), miles: 4))
        let r = NewRoads.find(week: [drive(at(2026, 12, 29), path: road((1, 0), miles: 4)), drive(at(2026, 12, 30), path: road((0, 1), miles: 4))],
                              earlier: [old], roads: lines)
        XCTAssertEqual(r.named.map(\.name), ["East Road"], "North Road isn't new and only a third of Long Road was driven")
        XCTAssertEqual(r.named.first?.miles ?? 0, 4, accuracy: 0.1)
    }

    func testAYearOfDrivesIsQuick() {
        let commute = road((1, 0), miles: 15)
        let old = (0..<500).map { drive(at(2026, 1, 1) + Double($0) * 43_200, path: commute) }
        let start = Date()
        let r = NewRoads.find(week: [drive(at(2026, 12, 29), path: road((0, 1), miles: 15))], earlier: old)
        XCTAssertEqual(r.miles, 15, accuracy: 0.3)
        XCTAssertLessThan(Date().timeIntervalSince(start), 30)       // debug build on a slow Mac; well under a second on a phone
    }

    // MARK: Reminder

    private func plan(_ h: RecapReminder.Held?, _ now: Date) -> (notes: [RecapReminder.Note], held: RecapReminder.Held?) {
        RecapReminder.plan(h, now: now, calendar: cal)
    }

    func testReminderIsSundayAtSix() {
        let p = plan(nil, at(2026, 12, 30))
        XCTAssertEqual(p.notes.map(\.at), [at(2027, 1, 3, 18)])
        XCTAssertNil(p.held)
        XCTAssertTrue(plan(nil, at(2027, 1, 3, 19)).notes.isEmpty, "it went out at six")
    }

    func testReminderWaitsForTheEndOfADrive() {
        let held = RecapReminder.hold(nil, now: at(2027, 1, 3, 17, 30), calendar: cal)
        XCTAssertNotNil(held)
        XCTAssertEqual(plan(held, at(2027, 1, 3, 17, 50)).notes.map(\.at), [at(2027, 1, 3, 18)], "home before six: as usual")
        let late = plan(held, at(2027, 1, 3, 19))
        XCTAssertEqual(late.notes.map(\.at), [at(2027, 1, 3, 19, 5)])
        XCTAssertEqual(plan(late.held, at(2027, 1, 3, 19, 2)).notes, late.notes, "opening the app doesn't move it")
        XCTAssertNil(plan(late.held, at(2027, 1, 3, 19, 6)).held, "it went out")
        XCTAssertTrue(plan(late.held, at(2027, 1, 3, 19, 6)).notes.isEmpty)
        // Off again before it went out.
        let again = RecapReminder.hold(late.held, now: at(2027, 1, 3, 19, 3), calendar: cal)
        XCTAssertEqual(plan(again, at(2027, 1, 3, 20)).notes.map(\.at), [at(2027, 1, 3, 20, 5)])
        XCTAssertNil(RecapReminder.hold(late.held, now: at(2027, 1, 3, 19, 30), calendar: cal), "already sent: nothing to hold")
        XCTAssertNil(RecapReminder.hold(nil, now: at(2027, 1, 3, 19, 30), calendar: cal))
    }

    func testLateNightDriveGetsItsReminderInTheMorning() {
        let held = RecapReminder.hold(nil, now: at(2027, 1, 3, 17), calendar: cal)
        let p = plan(held, at(2027, 1, 4, 0, 30))
        XCTAssertEqual(p.notes.map(\.at), [at(2027, 1, 10, 18), at(2027, 1, 4, 9)])
        XCTAssertEqual(p.notes.last?.week.start, at(2026, 12, 28, 0))
        // The Monday morning commute pushes it back, but doesn't lose it.
        let commute = RecapReminder.hold(p.held, now: at(2027, 1, 4, 8, 45), calendar: cal)
        XCTAssertEqual(plan(commute, at(2027, 1, 4, 9, 20)).notes.map(\.at), [at(2027, 1, 10, 18), at(2027, 1, 4, 9, 25)])
        XCTAssertEqual(plan(held, at(2027, 1, 7)).notes.count, 1, "days later it's old news")
    }

    func testOpeningTheAppNeitherLosesNorRepeatsTheReminder() {
        let sunday = at(2027, 1, 3, 18), key = "2026-12-28"
        func step(_ now: Date, _ times: [String: Date]) -> RecapReminder.Step? {
            plan(nil, now).notes.first.map { RecapReminder.step($0, times: times, now: now, calendar: cal) }
        }
        XCTAssertEqual(step(at(2027, 1, 2), [key: sunday]), .schedule, "waiting: replaced with fresh numbers")
        XCTAssertEqual(step(sunday - 2, [key: sunday]), .leave, "about to go out: not touched")
        XCTAssertNil(step(sunday + 1, [key: sunday]), "showing: nothing new")
        // Went out at 6 PM in New York, opened in California where it's still afternoon.
        XCTAssertEqual(step(at(2027, 1, 3, 16), [key: at(2027, 1, 3, 15)]), .leave)
        XCTAssertEqual(step(at(2027, 1, 5), [key: sunday]), .schedule, "the next week gets its own")
    }

    func testNotificationTextHasNoPlacesOrSpeeds() {
        var t = drive(at(2026, 12, 29), smooth: 84)
        t.startAddress = "1 Home St"; t.endAddress = "2 Work Ave"; t.maxSpeedMph = 71
        let n = recap([t, drive(at(2026, 12, 22), smooth: 80)], on: at(2026, 12, 30)).notification
        XCTAssertEqual(n.body, "1 drive, 15 miles. Smoothness 84. 4 points smoother than your earlier weeks. Tap for your recap.")
    }

    func testOnlyRecapNotificationsOpenTheRecap() {
        XCTAssertEqual(RecapReminder.week(notificationID: "weekly-recap-2026-12-28"), "2026-12-28")
        XCTAssertNil(RecapReminder.week(notificationID: "weekly-recap-x"))
        XCTAssertNil(RecapReminder.week(notificationID: "drive-saved-\(UUID().uuidString)"))
    }
}
