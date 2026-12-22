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

    /// The server's word filter (migration 0017) answers with a sentence for the user.
    func testWordFilterMessageIsShownAsIs() {
        let line = "That includes words we don't allow here. Please change it and try again."
        let body = Data(#"{"code":"P0001","details":null,"hint":"content_filter","message":"\#(line)"}"#.utf8)
        let error = SupabaseError.http(400, SupabaseError.message(from: body))
        XCTAssertEqual(error.localizedDescription, line)
        XCTAssertEqual(MeetsModel.friendly(error), line)
    }

    func testEmailTakenIsRecognised() {
        let body = Data(#"{"code":422,"error_code":"email_exists","msg":"A user with this email address has already been registered"}"#.utf8)
        XCTAssertTrue(SupabaseError.http(422, SupabaseError.message(from: body)).isEmailTaken)
        XCTAssertFalse(SupabaseError.http(422, "Unable to validate email address: invalid format").isEmailTaken)
        XCTAssertFalse(SupabaseError.http(429, "email rate limit exceeded").isEmailTaken)
        XCTAssertFalse(SupabaseError.notSignedIn.isEmailTaken)
    }

    /// Reinstall case: a temporary account is signed in and the email already
    /// has its own account. The code must be sent and checked as a sign-in.
    func testSigningInToAnExistingAccountFromATemporaryOne() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [AuthStub.self]
        AuthStub.calls = []
        let api = Supabase(http: URLSession(configuration: config))
        defer { api.signOut() }
        try await api.signInAnonymously()
        do {
            try await api.sendEmailCode("j@x.com")
            XCTFail("expected emailTaken")
        } catch SupabaseError.emailTaken {}
        XCTAssertEqual(api.session?.userID, "temp")
        try await api.sendEmailCode("j@x.com", toExistingAccount: true)
        XCTAssertEqual(api.session?.userID, "temp", "the temporary session stays until the code is checked")
        try await api.verifyEmailCode("j@x.com", code: "12345678")
        XCTAssertEqual(api.session?.userID, "mine")
        XCTAssertEqual(api.session?.isAnonymous, false)
        XCTAssertEqual(AuthStub.calls.suffix(2), ["POST otp", "POST verify email"])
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

/// A pretend auth server where j@x.com already belongs to the account "mine".
private final class AuthStub: URLProtocol {
    nonisolated(unsafe) static var calls: [String] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let path = request.url!.lastPathComponent
        let body = Self.body(of: request)
        let type = body["type"] as? String
        Self.calls.append([request.httpMethod ?? "", path, type].compactMap { $0 }.joined(separator: " "))
        func tokens(_ id: String, anonymous: Bool) -> String {
            #"{"access_token":"a","refresh_token":"r","expires_in":3600,"user":{"id":"\#(id)","email":"\#(anonymous ? "" : "j@x.com")","is_anonymous":\#(anonymous)}}"#
        }
        var status = 200
        var json = "{}"
        switch (request.httpMethod, path) {
        case ("POST", "signup"): json = tokens("temp", anonymous: true)
        case ("GET", "user"): json = #"{"id":"temp","email":"","is_anonymous":true}"#
        case ("PUT", "user"):
            status = 422
            json = #"{"code":422,"error_code":"email_exists","msg":"A user with this email address has already been registered"}"#
        case ("POST", "verify"):
            if type == "email" { json = tokens("mine", anonymous: false) } else { status = 403; json = #"{"msg":"Token has expired or is invalid"}"# }
        default: break
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    /// URLSession hands a protocol the body as a stream.
    private static func body(of request: URLRequest) -> [String: Any] {
        var data = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 4096)
            while case let n = stream.read(&buffer, maxLength: buffer.count), n > 0 { data.append(buffer, count: n) }
        }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }
}
