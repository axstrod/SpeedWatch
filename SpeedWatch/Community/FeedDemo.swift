#if DEBUG
import UIKit

/// Made-up feed for screenshots and UI tests (-SWFeedDemo YES). Drawn
/// pictures, no server.
extension FeedStore {
    private static func ago(_ minutes: Double) -> Date { Date().addingTimeInterval(-minutes * 60) }
    private static func id(_ n: Int) -> UUID { UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))! }

    static var demo: [FeedPost] {
        [FeedPost(id: id(1), author: id(101), handle: "k20_kev", car: "2019 Honda Civic Type R", scene: "jdm", roadID: "hamilton",
                  roadName: "Mount Hamilton Road", caption: "New coilovers settled in. Ridge was empty until 7.", photoKey: "demo-0",
                  status: "visible", blocked: false, createdAt: ago(125), likes: 48, liked: true, comments: 4),
         FeedPost(id: id(2), author: id(102), handle: "oldschool240", car: "1972 Datsun 240Z", scene: "classics",
                  caption: "Finally out of primer.", photoKey: "demo-1",
                  status: "visible", blocked: false, createdAt: ago(300), likes: 112, liked: false, comments: 9),
         FeedPost(id: id(3), author: id(103), handle: "miata_mel", car: "1995 Mazda Miata", scene: "canyon",
                  roadName: "Skyline Boulevard", caption: "Fog burned off right as we got to the top.", photoKey: "demo-2",
                  status: "visible", blocked: false, createdAt: ago(1500), likes: 31, liked: false, comments: 2)]
    }

    static var demoComments: [Comment] {
        [("miata_mel", "1995 Mazda Miata", "What spring rates? Mine bottoms out by the second bridge.", 70.0),
         ("k20_kev", "2019 Honda Civic Type R", "10k front, 12k rear. Two clicks softer in the back for that road.", 58),
         ("sunday_944", "1986 Porsche 944", "That light though 🔥", 44),
         ("drew_wrx", "2021 Subaru WRX STI", "Was the gravel cleaned up near the top?", 31)].enumerated().map { n, c in
            Comment(id: id(200 + n), author: id(300 + n), body: c.2, createdAt: ago(c.3), profiles: Post.Author(handle: c.0, car: c.1))
        }
    }

    static func demoImage(_ key: String) -> UIImage {
        let n = Int(key.suffix(1)) ?? 0
        let skies: [(UIColor, UIColor)] = [(.systemIndigo, .systemOrange), (.black, .systemBlue), (.systemTeal, .systemGray5)]
        let size = CGSize(width: 800, height: 1000)
        let f = UIGraphicsImageRendererFormat(); f.scale = 1
        return UIGraphicsImageRenderer(size: size, format: f).image { c in
            let s = skies[n % skies.count]
            let g = CGGradient(colorsSpace: nil, colors: [s.0.cgColor, s.1.cgColor] as CFArray, locations: [0, 1])!
            c.cgContext.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: 700), options: .drawsAfterEndLocation)
            UIColor(white: 0.14, alpha: 1).setFill()
            c.fill(CGRect(x: 0, y: 760, width: 800, height: 240))
            UIImage(systemName: "car.side.fill")?.withTintColor(.white, renderingMode: .alwaysOriginal)
                .draw(in: CGRect(x: 150, y: 590, width: 500, height: 230))
        }
    }
}

extension ReviewStore {
    static var demo: [ReviewItem] {
        ReviewItem.ordered([
            ReviewItem(type: "post", target: UUID(), author: UUID(), handle: "lowered_lou", body: "Saturday night", photoKey: "demo-1", status: "pending",
                       reasons: [], reporters: 0, note: "Possible street takeover", since: Date().addingTimeInterval(-6 * 3600), illegal: false),
            ReviewItem(type: "post", target: UUID(), author: UUID(), handle: "throwaway_88", photoKey: "demo-0", status: "hidden",
                       reasons: ["nudity"], reporters: 1, since: Date().addingTimeInterval(-3 * 3600), illegal: false)])
    }
}
#endif
