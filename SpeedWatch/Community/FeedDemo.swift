#if DEBUG
import UIKit

/// Made-up feed for screenshots and UI tests (-SWFeedDemo YES). Drawn
/// pictures, no server.
extension FeedStore {
    private static func ago(_ minutes: Double) -> Date { Date().addingTimeInterval(-minutes * 60) }
    private static func id(_ n: Int) -> UUID { UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))! }

    static var demo: [FeedPost] {
        [FeedPost(id: id(1), author: id(101), handle: "e30_andre", car: "1991 BMW 318is", scene: "euro",
                  caption: "New coilovers settled in. Road was empty until 7.", photoKey: "demo-e30",
                  status: "visible", blocked: false, createdAt: ago(125), likes: 48, liked: true, comments: 4, avatar: "demo-e30"),
         FeedPost(id: id(2), author: id(102), handle: "z06_dana", car: "2008 Chevrolet Corvette Z06", scene: "muscle",
                  roadName: "Tioga Pass Road", caption: "Worth every mile of the drive up.", photoKey: "demo-corvette",
                  status: "visible", blocked: false, createdAt: ago(300), likes: 112, liked: false, comments: 9, avatar: "demo-corvette"),
         FeedPost(id: id(3), author: id(103), handle: "mk4_marcus", car: "1994 Toyota Supra", scene: "jdm",
                  caption: "Finally on the new wheels.", photoKey: "demo-supra",
                  status: "visible", blocked: false, createdAt: ago(900), likes: 86, liked: false, comments: 7, avatar: "demo-supra"),
         FeedPost(id: id(4), author: id(104), handle: "hatch_wrx", car: "2011 Subaru WRX", scene: "jdm",
                  caption: "Dusty, but the light was right.", photoKey: "demo-wrx",
                  status: "visible", blocked: false, createdAt: ago(1500), likes: 31, liked: false, comments: 2, avatar: "demo-wrx"),
         FeedPost(id: id(5), author: id(105), handle: "miata_mel", car: "2002 Mazda Miata", scene: "jdm",
                  caption: "Shot on film.", photoKey: "demo-miata",
                  status: "visible", blocked: false, createdAt: ago(2900), likes: 54, liked: false, comments: 3, avatar: "demo-miata")]
    }

    static var demoComments: [Comment] {
        [("miata_mel", "2002 Mazda Miata", "What spring rates? Mine bottoms out by the second bridge.", 70.0),
         ("e30_andre", "1991 BMW 318is", "8k front, 10k rear. Two clicks softer in the back for that road.", 58),
         ("sunday_944", "1986 Porsche 944", "That light though 🔥", 44),
         ("drew_wrx", "2021 Subaru WRX STI", "Was the gravel cleaned up near the top?", 31)].enumerated().map { n, c in
            Comment(id: id(200 + n), author: id(300 + n), body: c.2, createdAt: ago(c.3), profiles: Post.Author(handle: c.0, car: c.1))
        }
    }

    /// Real photos from the UI tests' folder (SWFeedPhotos), so none ship in the app.
    static func demoImage(_ key: String) -> UIImage? {
        ProcessInfo.processInfo.environment["SWFeedPhotos"].flatMap { UIImage(contentsOfFile: "\($0)/\(key).jpg") }
    }
}

extension ReviewStore {
    static var demo: [ReviewItem] {
        ReviewItem.ordered([
            ReviewItem(type: "post", target: UUID(), author: UUID(), handle: "lowered_lou", body: "Sunday morning", photoKey: "demo-wrx", status: "pending",
                       reasons: [], reporters: 0, note: "The poster asked for a person to check it", since: Date().addingTimeInterval(-6 * 3600), illegal: false),
            ReviewItem(type: "post", target: UUID(), author: UUID(), handle: "throwaway_88", photoKey: "demo-supra", status: "hidden",
                       reasons: ["nudity"], reporters: 1, since: Date().addingTimeInterval(-3 * 3600), illegal: false)])
    }
}
#endif
