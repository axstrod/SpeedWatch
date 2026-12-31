import CoreLocation
import XCTest
@testable import SpeedWatch

@MainActor
final class AgeCheckTests: XCTestCase {
    private let day = ISO8601DateFormatter().date(from: "2027-01-15T12:00:00Z")!

    func testGroups() {
        XCTAssertEqual([12, 13, 15, 16, 17, 18, 60].map { AgeBracket(age: $0) },
                       [.under13, .teen13, .teen13, .teen16, .teen16, .adult, .adult])
        XCTAssertEqual(AgeBracket(lower: nil, upper: 12), .under13)
        XCTAssertEqual(AgeBracket(lower: 13, upper: 15), .teen13)
        XCTAssertEqual(AgeBracket(lower: 16, upper: 17), .teen16)
        XCTAssertEqual(AgeBracket(lower: 18, upper: nil), .adult)
        XCTAssertNil(AgeBracket(lower: nil, upper: nil))
    }

    func testBirthYearCountsOnlyAgesSurelyReached() {
        func own(_ y: Int) -> AgeBracket? { AgeCheck.combine(signal: nil, birthYear: y, now: day) }
        XCTAssertEqual(own(2014), .under13)   // may still be 12
        XCTAssertEqual(own(2013), .teen13)
        XCTAssertEqual(own(2009), .teen16)    // may still be 17
        XCTAssertEqual(own(2008), .adult)
        XCTAssertNil(AgeCheck.combine(signal: nil, birthYear: nil, now: day))
    }

    func testAppleLeadsUnlessTheBirthYearIsYounger() {
        XCTAssertEqual(AgeCheck.combine(signal: .teen13, birthYear: 1990, now: day), .teen13)
        XCTAssertEqual(AgeCheck.combine(signal: .adult, birthYear: 2016, now: day), .under13)
        XCTAssertEqual(AgeCheck.combine(signal: .adult, birthYear: nil, now: day), .adult)
    }

    private func verdict(_ path: String, _ age: AgeBracket?, _ method: String = "POST") -> AgeNeed.Verdict {
        AgeNeed.of(path, method: method).verdict(age)
    }

    func testUnder13HasNoCommunityButCanDelete() {
        for path in ["auth/v1/signup", "rest/v1/posts", "rest/v1/comments", "rest/v1/profiles", "rest/v1/rpc/meet_status",
                     "rest/v1/rpc/report_hazard", "rest/v1/rpc/road_squares", "rest/v1/rpc/start_convoy", "rest/v1/rpc/feed",
                     "functions/v1/spot-car", "functions/v1/road-finder", "storage/v1/object/photos/a.jpg"] {
            XCTAssertEqual(verdict(path, .under13), .refuse(.under13), path)
        }
        XCTAssertEqual(verdict("rest/v1/posts?select=id&limit=50", .under13, "GET"), .refuse(.under13))
        for age in [AgeBracket?.none, .under13] {
            for (path, method) in [("rest/v1/rpc/delete_my_account", "POST"), ("storage/v1/object/photos", "DELETE"),
                                   ("storage/v1/object/list/photos", "POST"), ("auth/v1/token?grant_type=refresh_token", "POST"),
                                   ("rest/v1/profiles?select=id,handle,car&id=eq.x", "GET"),
                                   ("rest/v1/posts?select=photo_key&author=eq.x", "GET"), ("rest/v1/posts?id=eq.x", "DELETE"),
                                   ("rest/v1/reports", "POST"), ("rest/v1/blocks", "POST"), ("rest/v1/rpc/leave_convoy", "POST"),
                                   ("functions/v1/sos", "POST")] {
                XCTAssertEqual(verdict(path, age, method), .go, path)
            }
        }
    }

    func testTeensPostAndUseConvoysButDontAnnounceDrivesOrMeets() {
        for age in [AgeBracket.teen13, .teen16] {
            for path in ["rest/v1/posts", "rest/v1/comments", "rest/v1/rpc/check_in", "rest/v1/rpc/join_club", "rest/v1/rpc/feed",
                         "rest/v1/rpc/start_convoy", "rest/v1/rpc/join_convoy", "rest/v1/rpc/enter_convoy",
                         "rest/v1/rpc/update_convoy_position", "rest/v1/meet_rsvps?on_conflict=event_id,user_id"] {
                XCTAssertEqual(verdict(path, age), .go, path)
            }
            for path in ["rest/v1/rpc/drive_started", "rest/v1/meet_events", "rest/v1/rpc/public_convoys"] {
                XCTAssertEqual(verdict(path, age), .refuse(.under18), path)
            }
        }
    }

    func testUnknownAgeAsksOnlyWhenSomeonePostsOrJoins() {
        for path in ["rest/v1/posts", "rest/v1/profiles", "rest/v1/rpc/join_convoy", "rest/v1/rpc/create_club", "auth/v1/otp?redirect_to=x",
                     "storage/v1/object/photos/a.jpg", "rest/v1/meet_events"] {
            XCTAssertEqual(verdict(path, nil), .ask, path)
        }
        // Things the app does by itself, maybe during a drive, never bring up a question.
        for path in ["auth/v1/signup", "rest/v1/rpc/live_hazards", "rest/v1/rpc/report_hazard", "rest/v1/rpc/crew_driving_now",
                     "rest/v1/rpc/update_convoy_position", "rest/v1/rpc/drive_started", "rest/v1/drive_weeks?on_conflict=user_id,week_start",
                     "rest/v1/rpc/submit_run_score", "rest/v1/rpc/road_squares"] {
            XCTAssertEqual(verdict(path, nil), .go, path)
        }
    }

    func testAdultsAreNotAffected() {
        for path in ["rest/v1/posts", "rest/v1/rpc/start_convoy", "rest/v1/meet_events", "functions/v1/road-finder"] {
            XCTAssertEqual(verdict(path, .adult), .go, path)
        }
    }

    func testCalifornia() {
        func at(_ lat: Double, _ lng: Double) -> Bool {
            AgeCheck.inCalifornia(.init(latitude: lat, longitude: lng), timeZone: TimeZone(identifier: "America/New_York")!)
        }
        for (name, lat, lng) in [("San José", 37.338, -121.886), ("Crescent City", 41.756, -124.201), ("San Diego", 32.716, -117.161),
                                 ("Needles", 34.848, -114.614), ("Truckee", 39.328, -120.183), ("Yosemite", 37.746, -119.593),
                                 ("Avalon", 33.343, -118.328), ("Blythe", 33.610, -114.596), ("Point Arena", 38.909, -123.693)] {
            XCTAssertTrue(at(lat, lng), name)
        }
        for (name, lat, lng) in [("Reno", 39.529, -119.814), ("Las Vegas", 36.170, -115.140), ("Portland", 45.515, -122.679),
                                 ("Phoenix", 33.448, -112.074), ("Ashland", 42.195, -122.709), ("Austin", 30.267, -97.743)] {
            XCTAssertFalse(at(lat, lng), name)
        }
        XCTAssertTrue(AgeCheck.inCalifornia(nil, timeZone: TimeZone(identifier: "America/Los_Angeles")!))
        XCTAssertFalse(AgeCheck.inCalifornia(nil, timeZone: TimeZone(identifier: "America/Chicago")!))
    }

    func testAnswersAreKeptAndAskedAgainInTime() throws {
        let name = "AgeCheckTests-\(UUID().uuidString)"
        let store = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { store.removePersistentDomain(forName: name) }
        let a = AgeCheck(store: store)
        XCTAssertNil(a.bracket)
        a.save(signal: .init(bracket: .teen16, at: day))
        XCTAssertEqual(AgeCheck(store: store).bracket, .teen16)
        XCTAssertTrue(a.isMinor)

        XCTAssertTrue(AgeCheck.isDue(nil, now: day))
        XCTAssertFalse(AgeCheck.isDue(a.signal, now: day.addingTimeInterval(29 * 86_400)))
        XCTAssertTrue(AgeCheck.isDue(a.signal, now: day.addingTimeInterval(31 * 86_400)))
        XCTAssertFalse(AgeCheck.isDue(.init(bracket: nil, at: day), now: day.addingTimeInterval(31 * 86_400)))
    }
}
