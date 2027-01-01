import XCTest
@testable import SpeedWatch

final class FeedTests: XCTestCase {
    private let row = """
    {"id":"6b0e3c1e-3b8f-4a53-9d3c-0a4d3f6a1b11","author":"6b0e3c1e-3b8f-4a53-9d3c-0a4d3f6a1b22","handle":"ann","car":"Miata","scene":"jdm",
     "spot_id":null,"road_id":"r1","road_name":"Skyline","caption":null,"photo_key":"a/1.jpg","thumb_key":"a/1-s.jpg","status":"STATUS",
     "blocked":false,"created_at":"2026-12-30T10:00:00.123456+00:00","likes":3,"liked":false,"comments":2}
    """

    private func post(_ status: String = "visible") throws -> FeedPost {
        try Community.decoder.decode([FeedPost].self, from: Data("[\(row.replacingOccurrences(of: "STATUS", with: status))]".utf8))[0]
    }

    func testReadsTheServersRowAndFlipsLikes() throws {
        var p = try post()
        XCTAssertEqual(p.roadName, "Skyline")
        XCTAssertNil(p.waitingText)
        p.toggleLike(); XCTAssertEqual([p.likes, p.liked ? 1 : 0], [4, 1])
        p.toggleLike(); XCTAssertEqual([p.likes, p.liked ? 1 : 0], [3, 0])
    }

    func testPosterIsToldWhyOthersCantSeeIt() throws {
        XCTAssertTrue(try post("pending").waitingText!.contains("checked"))
        XCTAssertTrue(try post("hidden").waitingText!.contains("report"))
        var p = try post("hidden"); p.blocked = true
        XCTAssertTrue(p.waitingText!.contains("rules"))
    }

    /// The next page starts just after the last photo, so none is skipped when
    /// two were posted in the same millisecond; the repeat is dropped.
    func testNextPageOverlapsAndMerges() throws {
        let p = try post()
        let q = FeedStore.query(before: p.createdAt, scene: .jdm, author: nil)
        XCTAssertEqual(q["p_before"] as? String, "2026-12-30T10:00:00.124Z")
        XCTAssertEqual(q["p_scene"] as? String, "jdm")
        XCTAssertNil(q["p_author"])
        XCTAssertEqual(FeedStore.merged([p], [p]).count, 1)
    }

    /// Hidden in 1.3: a phone that remembers the feed gets Meets instead.
    @MainActor func testHiddenFeedOpensMeets() {
        XCTAssertFalse(FeedSwitch.on)
        XCTAssertEqual(SocialScreen.shown(.feed, feedOn: false), .meets)
        XCTAssertEqual(SocialScreen.shown(.roads, feedOn: false), .roads)
        XCTAssertEqual(SocialScreen.shown(.feed, feedOn: true), .feed)
    }

    /// Reading needs an age; reporting, John's reviews and the photo check never wait for one.
    func testFeedCallsFollowTheAgeRules() {
        XCTAssertEqual(AgeNeed.of("rest/v1/rpc/feed", method: "POST").verdict(nil), .ask)
        XCTAssertEqual(AgeNeed.of("rest/v1/rpc/feed", method: "POST").verdict(.under13), .refuse(.under13))
        XCTAssertEqual(AgeNeed.of("rest/v1/rpc/feed", method: "POST").verdict(.teen13), .go)
        for open in ["rest/v1/reports", "rest/v1/blocks", "rest/v1/rpc/review_decide", "functions/v1/photo-check"] {
            XCTAssertEqual(AgeNeed.of(open, method: "POST").verdict(nil), .go, open)
        }
    }

    func testReviewPutsTheUrgentOnesFirst() {
        func item(_ h: String, _ reasons: [String], _ hours: Double, illegal: Bool = false) -> ReviewItem {
            ReviewItem(type: "post", target: UUID(), handle: h, reasons: reasons, reporters: 1, since: Date(timeIntervalSince1970: -hours * 3600), illegal: illegal)
        }
        let o = ReviewItem.ordered([item("old", ["spam"], 20), item("new", ["nudity"], 1), item("law", [], 0, illegal: true)])
        XCTAssertEqual(o.map(\.handle), ["law", "new", "old"])
        XCTAssertEqual(o[2].hoursLeft(now: Date(timeIntervalSince1970: 0)), 4)
    }

    /// The feed copy carries no GPS or camera data and is small enough to be cheap.
    func testPhotoIsShrunkAndCleaned() async throws {
        let f = UIGraphicsImageRendererFormat(); f.scale = 1
        let big = UIGraphicsImageRenderer(size: CGSize(width: 4000, height: 3000), format: f).image { c in
            UIColor.systemTeal.setFill(); c.fill(CGRect(x: 0, y: 0, width: 4000, height: 3000))
        }
        // A camera file with a location in it, the way the picker hands it over.
        let tagged = NSMutableData()
        let dest = CGImageDestinationCreateWithData(tagged, "public.jpeg" as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, big.cgImage!, [kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 37.3, kCGImagePropertyGPSLatitudeRef: "N"]] as CFDictionary)
        CGImageDestinationFinalize(dest)
        func gps(_ d: Data) -> Any? {
            let s = CGImageSourceCreateWithData(d as CFData, nil)!
            return (CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any])?[kCGImagePropertyGPSDictionary]
        }
        XCTAssertNotNil(gps(tagged as Data), "the test file should have a location")
        let made = await PhotoPrep.forFeed(UIImage(data: tagged as Data)!)
        let out = try XCTUnwrap(made)
        XCTAssertEqual(UIImage(data: out.full)!.size, CGSize(width: 1440, height: 1080))
        XCTAssertEqual(UIImage(data: out.thumb)!.size, CGSize(width: 480, height: 360))
        XCTAssertNil(gps(out.full)); XCTAssertNil(gps(out.thumb))
        XCTAssertEqual(out.plates, 0)
    }

    func testDiskCacheDropsTheOldest() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let c = FeedPhotos(folder: dir, limit: 1000)
        for i in 0..<4 {
            let u = c.file("me/\(i).jpg")
            try Data(count: 300).write(to: u)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: Double(i))], ofItemAtPath: u.path)
        }
        c.trim()
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted(), ["me_2.jpg", "me_3.jpg"])
    }
}
