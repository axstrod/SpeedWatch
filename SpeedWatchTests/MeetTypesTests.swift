import CoreLocation
import XCTest
@testable import SpeedWatch

@MainActor
final class MeetTypesTests: XCTestCase {
    private var la: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "America/Los_Angeles")!; return c }

    private func date(_ s: String) -> Date {
        let f = DateFormatter(); f.calendar = la; f.timeZone = la.timeZone; f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.date(from: s)!
    }

    func testBundledVenuesLoadWithKinds() {
        let m = Meet.bundled
        XCTAssertGreaterThanOrEqual(m.count, 20)
        XCTAssertEqual(m.first?.id, "santana-row")
        XCTAssertEqual(Set(m.map(\.id)).count, m.count, "duplicate ids")
        for k in MeetKind.allCases { XCTAssertTrue(m.contains { $0.types.contains(k) }, "no venue for \(k)") }
        let sonoma = m.first { $0.id == "sonoma-raceway" }!
        XCTAssertEqual(Set(sonoma.types), [.track, .drift, .drags, .autocross])
        // Every venue is in Northern California.
        for v in m { XCTAssertTrue((36.4...39.7).contains(v.lat) && (-122.7 ... -121.0).contains(v.lng), v.id) }
    }

    func testOldServerRowsDecodeAndMerge() throws {
        let json = """
        [{"id":"santana-row","name":"Santana Row","place":"San José","schedule":"Sat","note":null,
          "lat":37.32,"lng":-121.94,"radius_m":500,"scenes":["jdm"],"created_at":"2026-12-10T00:00:00Z"}]
        """.data(using: .utf8)!
        let rows = try Community.decoder.decode([Meet].self, from: json)
        XCTAssertEqual(rows[0].types, [.meet])
        let merged = Meet.merged(server: rows)
        XCTAssertEqual(merged.count, Meet.bundled.count)
        XCTAssertFalse(merged[0].when.isEmpty, "times filled from the bundled copy")
        XCTAssertEqual(Meet.merged(server: []).count, Meet.bundled.count)
    }

    func testServerTimesColumn() throws {
        let json = """
        [{"id":"x","name":"X","place":"P","schedule":"S","lat":37,"lng":-122,"radius_m":300,"scenes":[],
          "kinds":["autocross"],"times":[{"weekday":1,"nth":2,"start":"08:00","end":"16:00"}]}]
        """.data(using: .utf8)!
        let m = try Community.decoder.decode([Meet].self, from: json)[0]
        XCTAssertEqual(m.types, [.autocross])
        XCTAssertEqual(m.when.first?.nth, 2)
    }

    func testMeetTimeRules() {
        let firstFri = MeetTime(weekday: 6, nth: 1, start: "08:30", end: "10:00")
        XCTAssertTrue(firstFri.isOn(at: date("2027-01-01 09:00"), calendar: la))   // Fri Jan 1 2027
        XCTAssertFalse(firstFri.isOn(at: date("2027-01-01 10:30"), calendar: la))
        XCTAssertFalse(firstFri.isOn(at: date("2027-01-08 09:00"), calendar: la))  // 2nd Friday
        let summer = MeetTime(weekday: 6, start: "18:00", end: "22:00", months: [5, 6, 7, 8, 9])
        XCTAssertFalse(summer.isOn(at: date("2027-01-08 19:00"), calendar: la))
        XCTAssertTrue(summer.isOn(at: date("2027-06-04 19:00"), calendar: la))
    }

    func testLiveStatePriority() {
        let m = Meet.bundled.first { $0.id == "capitola-cc" }!
        let sat = date("2027-01-02 08:00")   // Saturday, its usual time
        XCTAssertEqual(MeetsModel.live(m, status: nil, events: [], now: sat), m.scheduledNow(sat) ? .usual : nil)
        let on = MeetStatus(meet_id: m.id, latest_status: "on", latest_at: sat, on_count: 4, dead_count: 0, moved_count: 0, cancelled_count: 0, cops_count: 0)
        XCTAssertEqual(MeetsModel.live(m, status: on, events: [], now: sat), .reportedOn(4))
        let dead = MeetStatus(meet_id: m.id, latest_status: "dead", latest_at: sat, on_count: 1, dead_count: 2, moved_count: 0, cancelled_count: 0, cops_count: 0)
        XCTAssertEqual(MeetsModel.live(m, status: dead, events: [], now: sat), .reported(.dead))
        XCTAssertFalse(MeetLive.reported(.dead).isHappening)
    }

    func testCalendarEventAtVenue() {
        let sonoma = Meet.bundled.first { $0.id == "sonoma-raceway" }!
        let show = CarShow(id: "t", kind: .drift, name: "Drift day", venue: "Sonoma Raceway", address: nil,
                           lat: 38.1611, lng: -122.4547, rule: .dates(first: "2027-01-23", last: "2027-01-23"),
                           start: "08:00", end: "17:00", organizer: nil, url: nil, cost: nil, note: nil)
        let occ = ShowSchedule.occurrences([show], from: date("2027-01-23 07:00"), days: 1, calendar: la)
        XCTAssertEqual(MeetsModel.live(sonoma, status: nil, events: occ), .event("Drift day"))
        XCTAssertEqual(MeetKind(ShowKind.drift), .drift)
        XCTAssertEqual(MeetKind(ShowKind.cruise), .meet)
    }

    func testNoStreetTakeoverListings() {
        let banned = ["sideshow", "takeover", "street race", "street racing", "highway race"]
        for m in Meet.bundled {
            let text = "\(m.name) \(m.schedule)".lowercased()
            for b in banned { XCTAssertFalse(text.contains(b), "\(m.id) mentions \(b)") }
        }
    }
}

final class HazardAlertTests: XCTestCase {
    private func hazard(_ kind: String, _ lat: Double, _ lng: Double) -> RoadHazard {
        RoadHazard(id: UUID(), road_id: "drive", kind: kind, lat: lat, lng: lng, note: nil,
                   created_at: Date(), expires_at: Date().addingTimeInterval(1800), still: 0, mine: false)
    }

    func testWarnsOnceOnApproachAhead() {
        let h = hazard("police", 37.3400, -121.9000)
        var st = HazardAlertEngine.State()
        // Driving north toward it.
        XCTAssertNil(HazardAlertEngine.evaluate(lat: 37.3320, lng: -121.9000, course: 0, hazards: [h], state: &st))  // 890 m: too far
        let hit = HazardAlertEngine.evaluate(lat: 37.3350, lng: -121.9000, course: 0, hazards: [h], state: &st)    // 556 m, closing
        XCTAssertEqual(hit?.0.id, h.id)
        XCTAssertTrue(HazardAlertEngine.text(for: h, distance: hit!.1).hasPrefix("Police reported ahead"))
        XCTAssertNil(HazardAlertEngine.evaluate(lat: 37.3370, lng: -121.9000, course: 0, hazards: [h], state: &st), "only once")
    }

    func testIgnoresBehindAndUnspokenKinds() {
        let h = hazard("cyclists", 37.3400, -121.9000)
        var st = HazardAlertEngine.State()
        _ = HazardAlertEngine.evaluate(lat: 37.3340, lng: -121.9000, course: 180, hazards: [h], state: &st)
        XCTAssertNil(HazardAlertEngine.evaluate(lat: 37.3350, lng: -121.9000, course: 180, hazards: [h], state: &st), "heading away")
        let g = hazard("gravel", 37.3400, -121.9000)
        var st2 = HazardAlertEngine.State()
        _ = HazardAlertEngine.evaluate(lat: 37.3340, lng: -121.9000, course: 0, hazards: [g], state: &st2)
        XCTAssertNil(HazardAlertEngine.evaluate(lat: 37.3350, lng: -121.9000, course: 0, hazards: [g], state: &st2))
    }

    func testChainControlParse() {
        let json = """
        {"data":[{"cc":{"location":{"latitude":"38.78","longitude":"-119.93","route":"SR-89","locationName":"Luther Pass"},
          "inService":"true","statusData":{"status":"R-2","statusDescription":"Chains required"}}},
         {"cc":{"location":{"latitude":"38.70","longitude":"-120.00","route":"US-50","locationName":"Meyers"},
          "inService":"true","statusData":{"status":"R-0","statusDescription":"No chain controls"}}}]}
        """.data(using: .utf8)!
        let c = ConditionsService.parseChainControls(json)
        XCTAssertEqual(c.count, 1)
        XCTAssertEqual(c[0].text, "Chain control R-2 on SR-89 at Luther Pass")
    }

    func testThin() {
        let line = (0..<1000).map { CLLocationCoordinate2D(latitude: Double($0) * 0.001, longitude: 0) }
        let t = RoadWatch.thin(line, to: 150)
        XCTAssertEqual(t.count, 150)
        XCTAssertEqual(t.first?.latitude, 0)
        XCTAssertEqual(t.last?.latitude ?? 0, 0.999, accuracy: 1e-9)
    }

    func testNightDarkness() {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let noon = c.date(from: DateComponents(year: 2027, month: 6, day: 1, hour: 12))!
        let midnight = c.date(from: DateComponents(year: 2027, month: 6, day: 2, hour: 0))!
        let sj = CLLocationCoordinate2D(latitude: 37.34, longitude: -121.89)
        XCTAssertFalse(NightDrive.isDark(at: noon, near: sj))
        XCTAssertTrue(NightDrive.isDark(at: midnight, near: sj))
    }
}
