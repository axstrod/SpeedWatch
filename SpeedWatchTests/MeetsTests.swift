import CoreLocation
import XCTest
@testable import SpeedWatch

@MainActor
final class MeetsTests: XCTestCase {
    func testStatusDecodeAndSummary() throws {
        let json = """
        [{"meet_id":"santana-row","latest_status":"cops","latest_at":"2026-12-10T19:00:00.123456+00:00",
          "on_count":2,"dead_count":0,"moved_count":0,"cancelled_count":0,"cops_count":1},
         {"meet_id":"alices","latest_status":null,"latest_at":null,
          "on_count":0,"dead_count":0,"moved_count":0,"cancelled_count":0,"cops_count":0}]
        """.data(using: .utf8)!
        let s = try Community.decoder.decode([MeetStatus].self, from: json)
        XCTAssertEqual(s[0].latest, .cops)
        XCTAssertEqual(s[0].total, 3)
        let now = s[0].latest_at!.addingTimeInterval(4 * 60 + 10)
        XCTAssertEqual(s[0].summary(now: now), "Police · 4 min ago · 3 reports")
        XCTAssertNil(s[1].latest)
        XCTAssertNil(s[1].summary())
    }

    func testAgo() {
        let t = Date()
        XCTAssertEqual(MeetStatus.ago(t, now: t.addingTimeInterval(20)), "just now")
        XCTAssertEqual(MeetStatus.ago(t, now: t.addingTimeInterval(59 * 60)), "59 min ago")
        XCTAssertEqual(MeetStatus.ago(t, now: t.addingTimeInterval(95 * 60)), "1 hr ago")
    }

    func testGate() {
        let m = Meet.bundled[0]   // Santana Row, 500 m
        XCTAssertNotNil(MeetsModel.gate(m, from: nil))
        XCTAssertNil(MeetsModel.gate(m, from: CLLocation(latitude: m.lat + 0.002, longitude: m.lng)))   // ~220 m
        let far = MeetsModel.gate(m, from: CLLocation(latitude: m.lat + 0.05, longitude: m.lng))!       // ~3.5 mi
        XCTAssertTrue(far.contains(" mi away"), far)
    }

    func testUnits() {
        XCTAssertEqual(Units.distance(100), "330 ft")
        XCTAssertEqual(Units.distance(1609.344 * 2.24), "2.2 mi")
        XCTAssertEqual(Units.distance(1609.344 * 25), "25 mi")
    }

    func testSceneOrdering() {
        let mine: [CarScene] = [.bikes, .canyon]
        let order = MeetsModel.ordered(Meet.bundled, for: mine).map(\.id)
        XCTAssertEqual(order.first, "alices")
        XCTAssertEqual(MeetsModel.ordered(Meet.bundled, for: []).map(\.id), Meet.bundled.map(\.id))
        XCTAssertEqual(MyScenes.parse("jdm,nope,euro"), [.jdm, .euro])
        XCTAssertEqual(MyScenes.join([.euro, .jdm]), "jdm,euro")
    }

    func testDriveOrderForScene() {
        let o = MyScenes.driveOrder([.trucks])
        XCTAssertEqual(Array(o.prefix(2)), [.climb, .cruise])
        XCTAssertEqual(Set(o), Set(DriveType.allCases))
        XCTAssertEqual(MyScenes.driveOrder([]), DriveType.allCases)
    }

    func testFriendlyErrors() {
        XCTAssertEqual(MeetsModel.friendly(SupabaseError.http(404, "Could not find the function public.meet_status")), "Live status isn't switched on yet.")
        XCTAssertEqual(MeetsModel.friendly(SupabaseError.http(400, "too far from the meet (4346 m)")), "The server says you're too far from the meet.")
    }
}
