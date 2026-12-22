import XCTest
@testable import SpeedWatch

@MainActor
final class CommunityTests: XCTestCase {
    func testSessionFromTokenResponse() {
        let now = Date(timeIntervalSince1970: 1_000)
        let anon = AuthSession.from(json: ["access_token": "a", "refresh_token": "r", "expires_in": 3600,
                                           "user": ["id": "u1", "email": "", "is_anonymous": true]], now: now)
        XCTAssertEqual(anon?.userID, "u1")
        XCTAssertEqual(anon?.isAnonymous, true)
        XCTAssertNil(anon?.email)
        XCTAssertEqual(anon?.expiresAt, now.addingTimeInterval(3600))
        let mail = AuthSession.from(json: ["access_token": "a", "refresh_token": "r",
                                           "user": ["id": "u2", "email": "j@x.com", "is_anonymous": false]], now: now)
        XCTAssertEqual(mail?.isAnonymous, false)
        XCTAssertEqual(mail?.email, "j@x.com")
        XCTAssertNil(AuthSession.from(json: ["msg": "nope"]))
    }

    func testJWTSubject() {
        // header.payload.signature with payload {"sub":"abc-123","role":"authenticated"}
        let payload = Data(#"{"sub":"abc-123","role":"authenticated"}"#.utf8).base64EncodedString()
            .replacingOccurrences(of: "=", with: "").replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
        XCTAssertEqual(Supabase.subject(of: "eyJhbGciOiJIUzI1NiJ9.\(payload).sig"), "abc-123")
        XCTAssertNil(Supabase.subject(of: "nonsense"))
    }

    func testPlateHeuristic() {
        XCTAssertTrue(PhotoPrep.looksLikePlate("8ABC123"))
        XCTAssertTrue(PhotoPrep.looksLikePlate("7xyz 99"))
        XCTAssertFalse(PhotoPrep.looksLikePlate("HICKS"))       // no digits
        XCTAssertFalse(PhotoPrep.looksLikePlate("2024"))        // too short, no letters
        XCTAssertFalse(PhotoPrep.looksLikePlate("SPEEDWATCH2026"))
    }

    func testHandles() {
        XCTAssertTrue(Community.validHandle("john_s2000"))
        XCTAssertFalse(Community.validHandle("jo"))
        XCTAssertFalse(Community.validHandle("john smith"))
        XCTAssertFalse(Community.validHandle("SpeedWatch_Official"))
        XCTAssertFalse(Community.validHandle("Curve_Crew"))
        XCTAssertFalse(Community.validHandle("Admin"))
        XCTAssertTrue(Community.validHandle("teamredline"))
    }

    func testDecodePostFromAPI() throws {
        let json = """
        [{"id":"11111111-1111-1111-1111-111111111111","author":"00000000-0000-0000-0000-00000000000a",
          "spot_id":"hicks-Viewpoint","road_id":null,"caption":"sunset","photo_key":"a/x.jpg","status":"visible",
          "created_at":"2026-12-10T07:00:00.123456+00:00","profiles":{"handle":"alice","car":null},
          "reactions":[{"emoji":"🔥","user_id":"00000000-0000-0000-0000-00000000000B"},{"emoji":"🔥","user_id":"x"}],
          "comments":[{"count":3}]}]
        """.data(using: .utf8)!
        let p = try XCTUnwrap(Community.decoder.decode([Post].self, from: json).first)
        XCTAssertEqual(p.profiles?.handle, "alice")
        XCTAssertEqual(p.commentCount, 3)
        let fire = try XCTUnwrap(p.tally(me: "00000000-0000-0000-0000-00000000000b").first { $0.emoji == "🔥" })
        XCTAssertEqual(fire.count, 2)
        XCTAssertTrue(fire.mine)
    }
}
