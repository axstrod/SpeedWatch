import CoreImage
import XCTest
@testable import SpeedWatch

/// Convoy invite links: what opens, what doesn't, and what the server sends.
final class ConvoyInviteTests: XCTestCase {
    private func code(_ s: String) -> String? { URL(string: s).flatMap(ConvoyLink.code(from:)) }

    func testLinksThatOpenAConvoy() {
        XCTAssertEqual(ConvoyLink.url(code: "K7M2QXR4TB").absoluteString, "https://curvecrew.com/join#K7M2QXR4TB")
        XCTAssertEqual(ConvoyLink.code(from: ConvoyLink.url(code: "K7M2QXR4TB")), "K7M2QXR4TB")
        XCTAssertEqual(code("https://www.curvecrew.com/join#k7m2qxr4tb"), "K7M2QXR4TB")
        XCTAssertEqual(code("speedwatch://join#K7M2QXR4TB"), "K7M2QXR4TB")
    }

    func testOtherLinksAreLeftAlone() {
        XCTAssertNil(code("speedwatch://auth-callback#access_token=abc&refresh_token=def"))
        XCTAssertNil(code("https://curvecrew.com/privacy#K7M2QXR4TB"))
        XCTAssertNil(code("https://example.com/join#K7M2QXR4TB"))
        XCTAssertNil(code("https://curvecrew.com/join"))
        XCTAssertNil(code("https://curvecrew.com/join#K7M2/../QX"))
    }

    func testPastedText() {
        XCTAssertEqual(ConvoyLink.code(fromText: " k7m2qxr4tb\n"), "K7M2QXR4TB")
        XCTAssertEqual(ConvoyLink.code(fromText: "Join Sunday run on CurveCrew https://curvecrew.com/join#K7M2QXR4TB"), "K7M2QXR4TB")
        XCTAssertNil(ConvoyLink.code(fromText: "K7M"))
        XCTAssertNil(ConvoyLink.code(fromText: "hello there everyone"))
    }

    func testServerRows() throws {
        let invite = try Community.decoder.decode(ConvoyInvite.self, from: Data("""
        {"area": null, "name": "Sunday run", "leader": "maya", "drivers": 3, "ask_first": true, "expires_at": "2026-12-31T06:40:00.123456+00:00"}
        """.utf8))
        XCTAssertTrue(invite.askFirst)
        let joined = try Community.decoder.decode(ConvoyEntry.self, from: Data("""
        {"status": "joined", "convoy": {"id": "6F9619FF-8B86-D011-B42D-00CF4FC964FF", "name": "x", "leader": "6F9619FF-8B86-D011-B42D-00CF4FC964FF",
         "club_id": null, "code": "K7M2QXR4TB", "started_at": "2026-12-30T22:00:00+00:00", "ended_at": null, "invite_expires_at": "2026-12-30T23:00:00+00:00",
         "is_public": true, "ask_first": false, "area": "Los Gatos", "hidden": false}}
        """.utf8))
        XCTAssertEqual(joined.status, .joined)
        XCTAssertEqual(joined.convoy?.isPublic, true)
        let waiting = try Community.decoder.decode(ConvoyEntry.self, from: Data("""
        {"status": "waiting", "id": "6F9619FF-8B86-D011-B42D-00CF4FC964FF", "name": "x"}
        """.utf8))
        XCTAssertNil(waiting.convoy)
        XCTAssertNotNil(waiting.id)
    }

    func testLinkStopsWhenItsTimeIsUp() {
        var v = Convoy(id: UUID(), name: "x", leader: UUID(), code: "K7M2QXR4TB", startedAt: Date())
        XCTAssertTrue(v.linkWorks)   // a server without the update: 12 hours from the start
        v.startedAt = Date().addingTimeInterval(-13 * 3600)
        XCTAssertFalse(v.linkWorks)
        v.inviteExpiresAt = Date().addingTimeInterval(60)
        XCTAssertTrue(v.linkWorks)
        v.inviteExpiresAt = Date()
        XCTAssertFalse(v.linkWorks)
    }

    func testQRCodeHoldsTheLink() throws {
        let image = try XCTUnwrap(ConvoyLink.qr(code: "K7M2QXR4TB")?.cgImage)
        let detector = try XCTUnwrap(CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: nil))
        // The quiet zone the invite page draws around it.
        let padded = CIImage(cgImage: image).composited(over: CIImage(color: .white).cropped(to: CGRect(x: -60, y: -60, width: image.width + 120, height: image.height + 120)))
        let found = detector.features(in: padded).compactMap { ($0 as? CIQRCodeFeature)?.messageString }
        XCTAssertEqual(found, ["https://curvecrew.com/join#K7M2QXR4TB"])
    }
}
