import XCTest
@testable import SpeedWatch

@MainActor
final class CultureTests: XCTestCase {
    private var la: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        c.locale = Locale(identifier: "en_US")
        return c
    }

    private func show(_ rule: ShowRule, start: String = "08:00", end: String = "11:00") -> CarShow {
        CarShow(id: "t", kind: .coffee, name: "Test", venue: "Lot", address: "1 Main St, San Jose, CA", lat: 37.3, lng: -121.9,
                rule: rule, start: start, end: end)
    }

    func testThirdSaturdayOnlyInSeason() {
        let s = show(.monthly(nth: 3, weekday: 7, months: Array(3...10)))
        let dec = la.date(from: DateComponents(year: 2026, month: 12, day: 1))!
        XCTAssertTrue(ShowSchedule.occurrences([s], from: dec, days: 60, calendar: la).isEmpty)
        let mar = la.date(from: DateComponents(year: 2027, month: 3, day: 1))!
        let occ = ShowSchedule.occurrences([s], from: mar, days: 31, calendar: la)
        XCTAssertEqual(occ.count, 1)
        let c = la.dateComponents([.day, .hour], from: occ[0].start)
        XCTAssertEqual(c.day, 20)
        XCTAssertEqual(c.hour, 8)
        XCTAssertEqual(s.rule.describe(calendar: la), "3rd Saturday monthly, Mar–Oct")
    }

    func testLastThursday() {
        let r = ShowRule.monthly(nth: -1, weekday: 5, months: nil)
        XCTAssertTrue(r.starts(on: la.date(from: DateComponents(year: 2026, month: 12, day: 31))!, calendar: la))
        XCTAssertFalse(r.starts(on: la.date(from: DateComponents(year: 2026, month: 12, day: 24))!, calendar: la))
    }

    func testMultiDayShow() {
        let s = show(.dates(first: "2027-03-20", last: "2027-03-21"), start: "08:00", end: "16:00")
        let from = la.date(from: DateComponents(year: 2027, month: 3, day: 1))!
        let occ = ShowSchedule.occurrences([s], from: from, days: 40, calendar: la)
        XCTAssertEqual(occ.count, 1)
        XCTAssertEqual(s.rule.days, 2)
        let end = la.dateComponents([.day, .hour], from: occ[0].end)
        XCTAssertEqual(end.day, 21)
        XCTAssertEqual(end.hour, 16)
        XCTAssertEqual(s.city, "San Jose")
    }

    func testBundledCalendarLoads() {
        let store = ShowStore()
        XCTAssertGreaterThanOrEqual(store.bundled.count, 30)
        XCTAssertTrue(store.bundled.contains { $0.kind == .track })
        XCTAssertTrue(store.bundled.allSatisfy { (32...42.1).contains($0.lat) && (-124.6 ... -114).contains($0.lng) })
    }

    func testSweepingNextWindow() {
        let r = SweepRule(weekday: 3, weeks: [1, 3], startMinutes: 8 * 60, endMinutes: 10 * 60)
        let now = la.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 9))!
        let w = try! XCTUnwrap(r.next(after: now, calendar: la))
        let c = la.dateComponents([.year, .month, .day, .hour], from: w.start)
        XCTAssertEqual([c.year, c.month, c.day, c.hour], [2027, 1, 5, 8])
        XCTAssertEqual(r.describe(calendar: la), "1st & 3rd Tuesday, 8 AM–10 AM")

        var car = ParkedCar(lat: 37.3, lng: -121.9, parkedAt: now)
        car.meterEnds = now.addingTimeInterval(30 * 60)
        car.sweep = r
        let rem = ParkingStore.reminders(for: car, now: now, calendar: la)
        XCTAssertEqual(rem.map(\.id), ["park.meter.10", "park.meter.0", "park.sweep.eve", "park.sweep.1h"])
        let eve = la.dateComponents([.day, .hour], from: rem[2].at)
        XCTAssertEqual(eve.day, 4)
        XCTAssertEqual(eve.hour, 20)
    }

    func testSpotScoreCountsFirstOfEachModel() {
        let cars = [SpottedCar(make: "Honda", model: "Civic", rarity: .common),
                    SpottedCar(make: "honda", model: "civic", rarity: .common),
                    SpottedCar(make: "Acura", model: "NSX", rarity: .rare)]
        let s = SpotStore.score(cars)
        XCTAssertEqual(s.models, 2)
        XCTAssertEqual(s.points, 12)
    }

    func testSpotGuessDecodesServerAnswer() throws {
        let json = #"{"is_vehicle":true,"make":"Nissan","model":"Skyline GT-R","trim":"V-Spec","years":"1999-2002","body":"coupe","confidence":0.82,"rarity":"epic","why_rare":"R34s are only just legal to import.","tells":"round tail lights"}"#
        let g = try JSONDecoder().decode(SpotGuess.self, from: Data(json.utf8))
        XCTAssertEqual(g.rarity, .epic)
        XCTAssertTrue(g.fromAI)
        XCTAssertEqual(g.model, "Skyline GT-R")
    }

    func testBuildSheetRoundTrip() throws {
        let b = BuildSheet.demo
        let data = try BuildStore.encoder.encode(b)
        let back = try Community.decoder.decode(BuildSheet.self, from: data)
        XCTAssertEqual(back.mods, b.mods)
        XCTAssertEqual(back.tune, b.tune)
        XCTAssertEqual(back.specs, b.specs)
        XCTAssertEqual(b.spent, 9560)
        XCTAssertEqual(b.gain, 127)
        XCTAssertEqual(b.byCategory.first?.category, .intake)
    }

    func testSharedBuildDecodesSlimFeedAndOldShape() throws {
        let slim = """
        [{"id":"cd15182a-b10a-46c7-b27b-a4320010db1e","author":"00000000-0000-0000-0000-000000000001","title":"Civic","whp":300,
          "scene":"jdm","photo_key":null,"status":"visible","updated_at":"2026-12-17T07:00:00.123+00:00","handle":"jp","car":null,
          "mod_count":7,"platform":"Hondata","like_count":3,"liked":true}]
        """
        let b = try XCTUnwrap(try Community.decoder.decode([SharedBuild].self, from: Data(slim.utf8)).first)
        XCTAssertNil(b.sheet)
        XCTAssertEqual(b.modCount, 7)
        XCTAssertEqual(b.tunePlatform, "Hondata")
        XCTAssertEqual(b.likes, 3)
        XCTAssertTrue(b.liked(by: "someone"))
        XCTAssertEqual(b.authorHandle, "jp")

        let sheet = String(decoding: try BuildStore.encoder.encode(BuildSheet.demo), as: UTF8.self)
        let old = """
        [{"id":"cd15182a-b10a-46c7-b27b-a4320010db1e","author":"00000000-0000-0000-0000-000000000001","title":"Civic","whp":null,
          "scene":null,"sheet":\(sheet),"photo_key":null,"status":"visible","updated_at":"2026-12-17T07:00:00+00:00",
          "profiles":{"handle":"jp","car":null},"build_likes":[{"user_id":"ABC"}]}]
        """
        let o = try XCTUnwrap(try Community.decoder.decode([SharedBuild].self, from: Data(old.utf8)).first)
        XCTAssertNotNil(o.sheet)
        XCTAssertEqual(o.likes, 1)
        XCTAssertTrue(o.liked(by: "abc"))
        XCTAssertEqual(o.authorHandle, "jp")
    }
}
