import XCTest
@testable import SpeedWatch

final class ExtraAlertTests: XCTestCase {
    let lat0 = 37.30, lng0 = -121.90
    func east(_ m: Double) -> Double { lng0 + m / (111_320 * cos(lat0 * .pi / 180)) }
    var cal: Calendar = {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "America/Los_Angeles")!; return c
    }()
    /// Wednesday 2026-12-09 08:00 Pacific.
    var schoolMorning: Date { cal.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 8))! }
    var saturday: Date { cal.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: 10))! }

    lazy var light = RedLightCamera(id: "r1", type: "Red Light", name: "Bascom Ave & Camden Ave",
                                    lat: lat0, lng: east(1000))
    lazy var school = School(name: "Test Elementary", lat: lat0 + 100 / 111_320.0, lng: east(2000))

    func run(from a: Double, to b: Double, step: Double = 10, start: Date,
             state: inout ExtraAlertEngine.State) -> [ExtraAlertEngine.Event] {
        var out: [ExtraAlertEngine.Event] = []
        var x = a, t = start
        let dir: Double = b >= a ? 1 : -1
        while dir > 0 ? x <= b : x >= b {
            if let e = ExtraAlertEngine.evaluate(lat: lat0, lng: east(x), now: t, redLights: [light],
                                                 schools: [school], state: &state, calendar: cal) { out.append(e) }
            x += step * dir; t += 1
        }
        return out
    }

    func testRedLightOncePerApproachAndSchoolDuringHours() {
        var st = ExtraAlertEngine.State()
        let events = run(from: 0, to: 2500, start: schoolMorning, state: &st)
        XCTAssertEqual(events, [.redLight(light), .schoolZone(school)])
        XCTAssertEqual(ExtraAlertEngine.text(for: events[0]), "Red light camera ahead at Bascom Avenue and Camden Avenue")
        XCTAssertEqual(ExtraAlertEngine.text(for: events[1]), "School zone. 25 when children are present")
    }

    func testNoSchoolAlertOnWeekend() {
        var st = ExtraAlertEngine.State()
        XCTAssertEqual(run(from: 0, to: 2500, start: saturday, state: &st), [.redLight(light)])
    }

    func testLeavingTheIntersectionIsQuiet() {
        // Start right at the camera and drive away: no red-light alert.
        var st = ExtraAlertEngine.State()
        XCTAssertEqual(run(from: 1000, to: 1400, start: saturday, state: &st), [])
    }

    func testRearmsAfterLeaving() {
        var st = ExtraAlertEngine.State()
        _ = run(from: 0, to: 1600, start: saturday, state: &st)
        let back = run(from: 1600, to: 1100, start: saturday + 3600, state: &st)
        XCTAssertEqual(back, [.redLight(light)])
    }

    func testSchoolHours() {
        XCTAssertTrue(ExtraAlertEngine.isSchoolHours(schoolMorning, calendar: cal))
        XCTAssertFalse(ExtraAlertEngine.isSchoolHours(saturday, calendar: cal))
        XCTAssertFalse(ExtraAlertEngine.isSchoolHours(cal.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 18))!, calendar: cal))
    }
}
