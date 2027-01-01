import XCTest
@testable import SpeedWatch

@MainActor
final class PeopleTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_790_000_000)

    /// A drive straight north from `lat`, one point every 0.00027 degrees (30 m).
    private func trip(lat: Double = 37.0, lng: Double = -121.9, points: Int = 600, step: Double = 2, top: Double = 60, start: Date? = nil) -> TripRecord {
        let path = (0..<points).map { (i: Int) -> [Double] in [lat + Double(i) * 0.00027, lng, Double(i) * step] }
        return TripRecord(start: start ?? t0, end: t0.addingTimeInterval(Double(points) * step), miles: Double(points) * 30 / 1609.344,
                          startLat: lat, startLng: lng, endLat: path.last![0], endLng: lng, maxSpeedMph: top, path: path)
    }

    func testStartAndEndAreNeverPosted() throws {
        let t = trip()
        let c = try XCTUnwrap(DriveCut.cut(t, trips: [t]))
        let first = c.line.first!, last = c.line.last!
        XCTAssertGreaterThan(TripRecorder.metres(first[0], first[1], t.startLat, t.startLng), 850, "at least half a mile")
        XCTAssertGreaterThan(TripRecorder.metres(last[0], last[1], t.endLat, t.endLng), 850)
        XCTAssertLessThan(c.miles, t.miles - 1)
        XCTAssertEqual(c.speeds?.count, c.line.count)
        XCTAssertEqual(c.speeds![10], 33.6, accuracy: 1)      // 30 m in 2 s
        XCTAssertEqual(Double(try XCTUnwrap(c.seconds)), c.miles * 1609.344 / 15, accuracy: 5)
        XCTAssertTrue(c.line.allSatisfy { $0.count == 2 }, "no times in the line")
    }

    /// Passing your own street in the middle of a loop must not show it.
    func testPlacesYouOftenParkAreCutOutOfTheMiddle() throws {
        let t = trip(points: 1200)
        let home = (lat: 37.0 + 0.00027 * 500, lng: -121.9)
        let others = (0..<3).map { _ -> TripRecord in
            var o = trip(lat: 36.0); o.endLat = home.lat; o.endLng = home.lng; return o
        }
        XCTAssertEqual(DriveCut.oftenParked(others).count, 2, "home, and where those drives began")
        let c = try XCTUnwrap(DriveCut.cut(t, trips: others + [t]))
        for p in c.line { XCTAssertGreaterThan(TripRecorder.metres(p[0], p[1], home.lat, home.lng), 850) }
        XCTAssertGreaterThan(c.line[0][0], home.lat, "the longer side is kept")
        XCTAssertTrue(DriveCut.oftenParked(Array(others.prefix(2))).isEmpty)
    }

    /// The hidden circle doesn't move with the exact spot, so its edge doesn't give the spot away.
    func testHiddenCircleIsTheSameForNearbySpots() {
        XCTAssertEqual(DriveCut.centre(37.2312, -121.9041), DriveCut.centre(37.2388, -121.9099))
    }

    func testLongGapThroughAPrivatePlaceSplitsTheDrive() throws {
        var t = trip(points: 1200)
        let home = 37.0 + 0.00027 * 500
        t.path.removeAll { abs($0[0] - home) < 0.03 }
        let others = (0..<3).map { _ -> TripRecord in var o = trip(lat: 36.0); o.endLat = home; return o }
        let c = try XCTUnwrap(DriveCut.cut(t, trips: others + [t]))
        XCTAssertTrue(c.line.allSatisfy { $0[0] > home } || c.line.allSatisfy { $0[0] < home })
    }

    func testShortDrivesAndFlightsCantBePosted() {
        XCTAssertNil(DriveCut.cut(trip(points: 120), trips: []))
        var f = trip(); f.kindRaw = .aircraft
        XCTAssertNil(DriveCut.cut(f, trips: []))
    }

    func testOldDrivesWithoutTimesHaveNoSpeed() throws {
        var t = trip(); t.path = t.path.map { [$0[0], $0[1]] }
        let c = try XCTUnwrap(DriveCut.cut(t, trips: []))
        XCTAssertNil(c.speeds); XCTAssertNil(c.seconds)
    }

    func testLongDrivesFitTheLimit() throws {
        let p: [[Double]] = (0..<6000).map { (i: Int) -> [Double] in
            let x = Double(i)
            let lng: Double = -121.0 + sin(x / 15) * 0.002
            return [37.0 + x * 0.0002, lng]
        }
        let k = DriveCut.thin(p)
        XCTAssertLessThanOrEqual(k.count, DriveCut.maxPoints)
        XCTAssertEqual([k.first, k.last], [0, 5999])
        XCTAssertEqual(k, k.sorted())
    }

    /// "Post without speed" sends nothing the speed could be worked out from.
    func testWithoutSpeedNothingAboutSpeedIsSent() throws {
        let t = trip()
        let d = DriveStore.Draft(trip: t, cut: try XCTUnwrap(DriveCut.cut(t, trips: [])), title: "Hicks", road: nil, car: "Miata", audience: "friends")
        let off = DriveStore.body(d, speed: false), on = DriveStore.body(d, speed: true)
        XCTAssertTrue(Set(off.keys).isDisjoint(with: ["p_speeds", "p_top", "p_seconds"]), "\(off.keys)")
        XCTAssertEqual(on["p_top"] as? Int, 60)
        XCTAssertNotNil(on["p_speeds"]); XCTAssertNotNil(on["p_seconds"])
        XCTAssertEqual(off["p_audience"] as? String, "friends")
        XCTAssertTrue(JSONSerialization.isValidJSONObject(on))
    }

    func testTheNoticeSaysWhatIsShown() {
        let on = PostDriveView.disclosure(speed: true, top: 71, friendsOnly: false)
        for s in ["Everyone in CurveCrew", "top speed of 71 mph", "police", "save it"] { XCTAssertTrue(on.contains(s), s) }
        let off = PostDriveView.disclosure(speed: false, top: 71, friendsOnly: true)
        XCTAssertFalse(off.contains("71")); XCTAssertTrue(off.contains("Your friends"))
    }

    func testReadsTheServersRows() throws {
        let page = try Community.decoder.decode(PersonPage.self, from: Data("""
        {"id":"6b0e3c1e-3b8f-4a53-9d3c-0a4d3f6a1b22","handle":"ann","car":null,"state":"asked_you","bio":"hi","avatar":null,"can_ask":true,
         "friends":2,"photos":1,"roads":0,"meets":[{"id":"6b0e3c1e-3b8f-4a53-9d3c-0a4d3f6a1b33","title":"Coffee","place":"Lot","starts_at":"2027-01-02T10:00:00+00:00"}]}
        """.utf8))
        XCTAssertEqual(page.state, .askedYou); XCTAssertEqual(page.meets?.count, 1)
        XCTAssertEqual(try Community.decoder.decode(PersonPage.self, from: Data(#"{"id":"6b0e3c1e-3b8f-4a53-9d3c-0a4d3f6a1b22","handle":"ann","state":"blocked"}"#.utf8)).state, .blocked)
        let d = try Community.decoder.decode([SharedDrive].self, from: Data("""
        [{"id":"6b0e3c1e-3b8f-4a53-9d3c-0a4d3f6a1b22","local_id":null,"author":"6b0e3c1e-3b8f-4a53-9d3c-0a4d3f6a1b22","handle":"ann","avatar":null,"title":"Hicks",
          "road_id":null,"kind":"car","car":null,"miles":6.4,"driven_on":"2026-12-27","line":[[37,-121],[37.01,-121],[37.02,-121]],"speeds":[20,41.5,33],"top_mph":48,
          "seconds":700,"smooth":88.5,"audience":"everyone","status":"visible","created_at":"2026-12-30T10:00:00.123456+00:00","likes":1,"liked":false,"comments":0}]
        """.utf8))[0]
        XCTAssertEqual(d.when, "Dec 27, 2026")
        XCTAssertEqual(d.profile.last!.mile, 1.38, accuracy: 0.02)
        XCTAssertEqual(PostedDriveDetail.runs(d).reduce(0) { $0 + $1.line.count - 1 }, 2, "every stretch is drawn once")
        let me: FriendState = try JSONDecoder().decode([FriendState].self, from: Data(#"["friends"]"#.utf8))[0]
        XCTAssertEqual(me, .friends)
    }

    private func message(_ n: Int, _ body: String = "hi", author: UUID = UUID()) -> ChatMessage {
        ChatMessage(id: UUID(), author: author, handle: "ann", body: body, createdAt: t0.addingTimeInterval(Double(n)))
    }

    func testMessagesShowOnceInOrder() {
        let a = message(1), b = message(2), c = message(3)
        XCTAssertEqual(PeopleStore.merged([c, b], [b, a]).map(\.id), [a.id, b.id, c.id])
    }

    /// Only a real invite gets a Join button; a plain word must not.
    func testOnlyInvitesGetAJoinButton() {
        XCTAssertEqual(message(1, "Join my convoy: https://curvecrew.com/join#K7M2QXR4TB").convoyCode, "K7M2QXR4TB")
        XCTAssertNil(message(1, "tomorrow").convoyCode)
    }

    func testConvoyChatReadsOnlyNewMessagesFromOthers() {
        let me = UUID()
        let list = [message(5), message(4, author: me), message(1)]
        XCTAssertEqual(ConvoySession.unheard(list, after: t0.addingTimeInterval(2), me: me).map(\.id), [list[0].id])
        XCTAssertTrue(ConvoySession.unheard(list, after: nil, me: me).isEmpty)
    }

    func testNotificationsNeverQuoteAMessage() {
        XCTAssertEqual(PeopleStore.news(unread: 1, told: 0, requests: 0, toldRequests: 0), "You have a new message")
        XCTAssertNil(PeopleStore.news(unread: 2, told: 2, requests: 1, toldRequests: 1))
        XCTAssertEqual(PeopleStore.news(unread: 0, told: 0, requests: 1, toldRequests: 0), "Someone wants to be friends")
    }

    func testAgeRules() {
        XCTAssertEqual(RequestsFrom.choices(minor: true), [.known, .nobody])
        for f in ["send_message", "ask_friend", "share_drive", "say", "person_page"] {
            XCTAssertEqual(AgeNeed.of("rest/v1/rpc/\(f)", method: "POST").verdict(nil), .ask, f)
            XCTAssertEqual(AgeNeed.of("rest/v1/rpc/\(f)", method: "POST").verdict(.under13), .refuse(.under13), f)
            XCTAssertEqual(AgeNeed.of("rest/v1/rpc/\(f)", method: "POST").verdict(.teen13), .go, f)
        }
        for f in ["remove_friend", "delete_message", "delete_drive", "unsay"] {
            XCTAssertEqual(AgeNeed.of("rest/v1/rpc/\(f)", method: "POST").verdict(.under13), .go, f)
        }
        XCTAssertEqual(AgeNeed.of("rest/v1/rpc/people_waiting", method: "POST").verdict(nil), .go, "runs in the background")
    }

    func testFindsTheRoadADriveCovered() throws {
        let s = BayAreaRoads.shared
        let r = try XCTUnwrap(s.roads.filter { s.line($0).count > 60 }.max { $0.lengthMi < $1.lengthMi })
        // As posted: at most 600 points. The raw line has thousands.
        let all = s.line(r).map { [$0.latitude, $0.longitude] }
        let line = DriveCut.thin(all).map { all[$0] }
        XCTAssertEqual(DriveCut.road(line)?.line, r.line)
        XCTAssertNil(DriveCut.road(trip(lat: 40, lng: -100).path))
    }
}
