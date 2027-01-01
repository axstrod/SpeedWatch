import Foundation
import Observation
import UIKit
import UserNotifications

/// One photo in the feed (migration 0024, `feed`).
struct FeedPost: Codable, Identifiable, Hashable {
    var id: UUID
    var author: UUID
    var handle: String
    var car: String?
    var scene: String?
    var spotID: String?
    var roadID: String?
    var roadName: String?
    var caption: String?
    var photoKey: String
    var thumbKey: String?
    var status: String
    /// The photo check turned it down. Only its poster ever gets such a row.
    var blocked: Bool
    var createdAt: Date
    var likes: Int
    var liked: Bool
    var comments: Int
    // From migration 0025.
    /// The meet it was posted from, as in MeetTalkSection.
    var meetRef: String?
    var meetName: String?
    var avatar: String?

    enum CodingKeys: String, CodingKey {
        case id, author, handle, car, scene, caption, status, blocked, likes, liked, comments, avatar
        case meetRef = "meet_ref", meetName = "meet_name"
        case spotID = "spot_id", roadID = "road_id", roadName = "road_name"
        case photoKey = "photo_key", thumbKey = "thumb_key", createdAt = "created_at"
    }

    /// What the poster is told while others can't see it. nil when it's live.
    var waitingText: String? {
        if blocked { return "Not posted: this photo breaks the community rules" }
        switch status {
        case "visible": return nil
        case "hidden": return "Hidden after a report, until we've looked at it"
        default: return "Being checked. Only you can see it for now"
        }
    }

    /// Flips the like at once; the server follows.
    mutating func toggleLike() {
        liked.toggle()
        likes = max(0, likes + (liked ? 1 : -1))
    }
}

/// How new photos are checked, the poster's choice (App Review 5.1.2(i): ask
/// before sending anything to a third-party AI).
enum PhotoCheckChoice: String {
    case ai, person
    static let key = "photoCheckBy"          // missing = not asked yet
    static let explanation = "Every photo is checked before anyone else sees it. The quick way sends the photo (location removed, readable license plates blurred) and your caption to Claude, an AI made by Anthropic. Or a person at CurveCrew can check it, which can take a day."
}

@MainActor
@Observable
final class FeedStore {
    static let shared = FeedStore()

    private(set) var posts: [FeedPost] = []
    private(set) var loading = false
    private(set) var ended = false
    private(set) var problem: String?
    var scene: CarScene?
    /// Set for one person's page; nil for everyone.
    let author: UUID?
    /// Set for the photos of one meet.
    let meet: String?
    private let community: Community
    private var generation = 0
    static let pageSize = 10

    init(author: UUID? = nil, meet: String? = nil, community: Community = .shared) {
        self.author = author
        self.meet = meet
        self.community = community
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "SWFeedDemo") {
            posts = Self.demo.filter { author == nil || $0.author == author }
            ended = true
        }
        #endif
    }

    private var isDemo: Bool {
        #if DEBUG
        return UserDefaults.standard.bool(forKey: "SWFeedDemo")
        #else
        return false
        #endif
    }

    func isMine(_ p: FeedPost) -> Bool { p.author.uuidString.lowercased() == community.api.session?.userID.lowercased() }

    func reload() async {
        guard !isDemo else { return }
        generation += 1
        await load(before: nil)
    }

    func loadMore(after p: FeedPost) async {
        guard !isDemo, !loading, !ended, p.id == posts.last?.id else { return }
        await load(before: p.createdAt)
    }

    private func load(before: Date?) async {
        let mine = generation
        loading = true
        defer { if mine == generation { loading = false } }
        do {
            try await community.ensureSignedIn()
            let data = try await community.api.rest("rpc/feed", method: "POST", json: Self.query(before: before, scene: scene, author: author, meet: meet))
            let page = try Community.decoder.decode([FeedPost].self, from: data)
            guard mine == generation else { return }     // a newer filter or refresh took over
            posts = before == nil ? page : Self.merged(posts, page)
            ended = page.count < Self.pageSize
            problem = nil
            retryMyChecks(page)
        } catch SupabaseError.http(let code, let msg) {
            guard mine == generation else { return }
            problem = code == 404 ? "The feed isn't open yet." : msg
        } catch is CancellationError {
        } catch let e as URLError where e.code == .cancelled {
        } catch {
            guard mine == generation else { return }
            problem = "Couldn't load the feed. Check your connection and pull down to try again."
        }
    }

    nonisolated static func query(before: Date?, scene: CarScene?, author: UUID?, meet: String? = nil) -> [String: Any] {
        var q: [String: Any] = [:]
        if let before {
            // One millisecond later than shown: dates here keep milliseconds, the
            // server keeps microseconds. merged() drops the repeat this can bring.
            let f = ISO8601DateFormatter()
            f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            q["p_before"] = f.string(from: before.addingTimeInterval(0.001))
        }
        if let scene { q["p_scene"] = scene.rawValue }
        if let author { q["p_author"] = author.uuidString.lowercased() }
        if let meet { q["p_meet"] = meet }
        return q
    }

    nonisolated static func merged(_ old: [FeedPost], _ new: [FeedPost]) -> [FeedPost] {
        let have = Set(old.map(\.id))
        return old + new.filter { !have.contains($0.id) }
    }

    /// A check that never finished (lost signal right after posting) is asked for again.
    private func retryMyChecks(_ page: [FeedPost]) {
        guard UserDefaults.standard.string(forKey: PhotoCheckChoice.key) == PhotoCheckChoice.ai.rawValue else { return }
        for p in page where isMine(p) && p.status == "pending" && Date().timeIntervalSince(p.createdAt) > 60 {
            Task { _ = try? await community.api.function("photo-check", json: ["post": p.id.uuidString.lowercased()]) }
        }
    }

    // MARK: Changes

    func toggleLike(_ p: FeedPost) async throws {
        guard let i = posts.firstIndex(where: { $0.id == p.id }) else { return }
        posts[i].toggleLike()
        let on = posts[i].liked
        guard !isDemo else { return }
        do {
            guard let me = community.api.session?.userID else { throw SupabaseError.notSignedIn }
            if on {
                _ = try await community.api.rest("reactions", method: "POST", json: ["post_id": p.id.uuidString, "emoji": "🔥"],
                                                 prefer: "resolution=ignore-duplicates")
            } else {
                _ = try await community.api.rest("reactions?post_id=eq.\(p.id)&user_id=eq.\(me)", method: "DELETE")
            }
        } catch {
            if let i = posts.firstIndex(where: { $0.id == p.id }), posts[i].liked == on { posts[i].toggleLike() }
            throw error
        }
    }

    func delete(_ p: FeedPost) async throws {
        _ = try await community.api.rest("posts?id=eq.\(p.id)", method: "DELETE")
        try? await community.api.deletePhotos([p.photoKey, p.thumbKey].compactMap { $0 })
        posts.removeAll { $0.id == p.id }
    }

    func report(_ p: FeedPost, reason: String) async throws {
        try await community.report(type: "post", id: p.id, reason: reason)
        posts.removeAll { $0.id == p.id }
    }

    func block(_ p: FeedPost) async throws {
        try await community.block(p.author)
        posts.removeAll { $0.author == p.author }
    }

    func commentsChanged(_ id: UUID, count: Int) {
        if let i = posts.firstIndex(where: { $0.id == id }) { posts[i].comments = count }
    }

    enum PostResult: String { case live, refused, waiting }

    /// Uploads both sizes, creates the post, then has it checked. The post stays
    /// invisible to others until the check passes, whatever happens here.
    func post(_ photo: PhotoPrep.FeedPhoto, caption: String, car: String?, scene: CarScene?, spotID: String?,
              road: (id: String, name: String)?, meetName: String? = nil, checkBy: PhotoCheckChoice) async throws -> PostResult {
        let api = community.api
        guard let uid = api.session?.userID.lowercased() else { throw SupabaseError.notSignedIn }
        let id = UUID().uuidString.lowercased()
        let key = "\(uid)/\(id).jpg", thumb = "\(uid)/\(id)-s.jpg"
        do {
            try await api.uploadPhoto(photo.full, key: key)
            try await api.uploadPhoto(photo.thumb, key: thumb)
            var row: [String: Any] = ["id": id, "photo_key": key, "thumb_key": thumb, "check_by": checkBy.rawValue]
            let text = caption.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { row["caption"] = String(text.prefix(500)) }
            if let car, !car.isEmpty { row["car"] = String(car.prefix(60)) }
            if let scene { row["scene"] = scene.rawValue }
            if let spotID { row["spot_id"] = spotID }
            if let road { row["road_id"] = road.id; row["road_name"] = String(road.name.prefix(80)) }
            if let meet { row["meet_ref"] = meet; if let meetName { row["meet_name"] = String(meetName.prefix(80)) } }
            _ = try await api.rest("posts", method: "POST", json: row)
        } catch {
            // The word filter, a limit or no signal: don't leave the photos behind.
            // (If the post did arrive, this only removes a post nobody else can see.)
            _ = try? await api.rest("posts?id=eq.\(id)", method: "DELETE")
            try? await api.deletePhotos([key, thumb])
            throw error
        }
        var result = PostResult.waiting
        if checkBy == .ai {
            struct Answer: Decodable { var verdict: String }
            if let d = try? await api.function("photo-check", json: ["post": id]),
               let a = try? JSONDecoder().decode(Answer.self, from: d) { result = PostResult(rawValue: a.verdict) ?? .waiting }
        }
        print("SpeedWatch FEED posted \(result.rawValue)"); fflush(stdout)
        await reload()
        return result
    }
}

/// Feed photos: a small memory cache that iOS can empty, and a disk cache so
/// each photo is downloaded once (downloads are what the server charges for).
final class FeedPhotos: @unchecked Sendable {
    static let shared = FeedPhotos()
    private let memory = NSCache<NSString, UIImage>()
    private let folder: URL
    private let limit: Int

    init(folder: URL? = nil, limit: Int = 150_000_000) {
        self.folder = folder ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("feed", isDirectory: true)
        self.limit = limit
        memory.totalCostLimit = 60_000_000
        try? FileManager.default.createDirectory(at: self.folder, withIntermediateDirectories: true)
    }

    func file(_ key: String) -> URL { folder.appendingPathComponent(key.replacingOccurrences(of: "/", with: "_")) }

    func image(_ key: String, api: Supabase) async -> UIImage? {
        if let hit = memory.object(forKey: key as NSString) { return hit }
        let url = file(key)
        var data = await Task.detached { try? Data(contentsOf: url) }.value
        if data == nil {
            data = try? await api.downloadPhoto(key)
            if let data { await Task.detached { [self] in store(data, at: url) }.value }
        }
        guard let data else { return nil }
        let image = await Task.detached { UIImage(data: data)?.preparingForDisplay() }.value
        if let image { memory.setObject(image, forKey: key as NSString, cost: Int(image.size.width * image.size.height * image.scale * image.scale) * 4) }
        return image
    }

    func store(_ data: Data, at url: URL) {
        try? data.write(to: url, options: .atomic)
        trim()
    }

    /// Oldest files go first once the folder is over its limit.
    func trim() {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys)) ?? [])
            .compactMap { u -> (URL, Int, Date)? in
                guard let v = try? u.resourceValues(forKeys: Set(keys)) else { return nil }
                return (u, v.fileSize ?? 0, v.contentModificationDate ?? .distantPast)
            }
        var total = files.reduce(0) { $0 + $1.1 }
        guard total > limit else { return }
        for f in files.sorted(by: { $0.2 < $1.2 }) where total > limit * 8 / 10 {
            try? FileManager.default.removeItem(at: f.0)
            total -= f.1
        }
    }
}

extension PhotoPrep {
    struct FeedPhoto { var full: Data; var thumb: Data; var preview: UIImage; var plates: Int }

    /// Feed size (1440 px, about 250 KB) plus a small one for grids. Redrawing
    /// drops the location, camera and time stored in the file. nil when the
    /// phone couldn't look for plates: then it isn't posted at all.
    static func forFeed(_ image: UIImage) async -> FeedPhoto? {
        let small = resize(image, maxSide: 1440)
        let plates = await plateBoxes(small)
        guard let plates, let clean = blur(plates, in: small),
              let full = clean.jpegData(compressionQuality: 0.72),
              let thumb = resize(clean, maxSide: 480).jpegData(compressionQuality: 0.65) else { return nil }
        return FeedPhoto(full: full, thumb: thumb, preview: clean, plates: plates.count)
    }
}

// MARK: - Review (admins only)

struct ReviewItem: Codable, Identifiable, Hashable {
    var type: String
    var target: UUID
    var author: UUID?
    var handle: String?
    var body: String?
    var photoKey: String?
    var status: String?
    var reasons: [String]
    var reporters: Int
    var note: String?
    var since: Date
    var illegal: Bool
    var id: String { "\(type)-\(target)" }

    enum CodingKeys: String, CodingKey {
        case author, handle, body, status, reasons, reporters, note, since, illegal
        case type = "target_type", target = "target_id", photoKey = "photo_key"
    }

    /// The terms promise 24 hours; the law allows 48 for intimate photos.
    func hoursLeft(now: Date = Date()) -> Int { Int((24 - now.timeIntervalSince(since) / 3600).rounded(.down)) }

    /// Most urgent first: the legal ones, then nudity reports, then oldest.
    static func ordered(_ items: [ReviewItem]) -> [ReviewItem] {
        func rank(_ i: ReviewItem) -> Int { i.illegal ? 0 : i.reasons.contains("nudity") ? 1 : 2 }
        return items.sorted { (rank($0), $0.since) < (rank($1), $1.since) }
    }
}

@MainActor
@Observable
final class ReviewStore {
    static let shared = ReviewStore()
    private(set) var isAdmin = false
    private(set) var waiting = 0
    private(set) var items: [ReviewItem] = []
    private(set) var problem: String?
    private let api: Supabase
    private static let toldKey = "reviewToldCount"

    init(api: Supabase = .shared) {
        self.api = api
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "SWFeedDemo") { isAdmin = true; items = Self.demo; waiting = items.count }
        #endif
    }

    private var isDemo: Bool {
        #if DEBUG
        return UserDefaults.standard.bool(forKey: "SWFeedDemo")
        #else
        return false
        #endif
    }

    /// Asked when the app opens. Quiet for everyone who isn't an admin.
    func check() async {
        guard !isDemo, api.isSignedIn else { return }
        guard let d = try? await api.rest("rpc/is_admin", method: "POST", json: [String: String]()) else { return }
        isAdmin = String(data: d, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) == "true"
        guard isAdmin, let n = try? await api.rest("rpc/review_waiting", method: "POST", json: [String: String]()) else { waiting = 0; return }
        waiting = Int(String(data: n, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "") ?? 0
        let told = UserDefaults.standard.integer(forKey: Self.toldKey)
        UserDefaults.standard.set(waiting, forKey: Self.toldKey)
        guard waiting > told else { return }
        let c = UNMutableNotificationContent()
        c.title = waiting == 1 ? "1 post needs your review" : "\(waiting) posts need your review"
        c.body = "Open Garage, tap the person button, then Review."
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "review-waiting", content: c, trigger: nil))
    }

    func load() async {
        guard !isDemo else { return }
        do {
            let d = try await api.rest("rpc/review_queue", method: "POST", json: [String: String]())
            items = ReviewItem.ordered(try Community.decoder.decode([ReviewItem].self, from: d))
            waiting = items.count
            problem = nil
        } catch { problem = "Couldn't load the list: \(error.localizedDescription)" }
    }

    enum Decision: String { case keep, remove, ban }

    func decide(_ i: ReviewItem, _ what: Decision) async {
        guard !isDemo else { items.removeAll { $0.id == i.id }; waiting = items.count; return }
        do {
            if i.illegal { _ = try await api.rest("rpc/review_reported", method: "POST", json: ["p_post": i.target.uuidString]) }
            let d = try await api.rest("rpc/review_decide", method: "POST",
                                       json: ["p_type": i.type, "p_id": i.target.uuidString, "p_action": what.rawValue])
            let files = (try? JSONDecoder().decode([String].self, from: d)) ?? []
            try? await api.deletePhotos(files)
            await load()
        } catch { problem = "That didn't go through: \(error.localizedDescription)" }
    }

    // MARK: Feed switch

    private(set) var feedOn = true
    private(set) var pagesPerDay = 40

    func loadSettings() async {
        struct Row: Decodable { var key: String; var value: String }
        guard !isDemo, let d = try? await api.rest("app_settings?select=key,value&key=in.(feed_on,feed_pages_per_day)"),
              let rows = try? JSONDecoder().decode([Row].self, from: d) else { return }
        for r in rows {
            if r.key == "feed_on" { feedOn = r.value == "true" }
            if r.key == "feed_pages_per_day" { pagesPerDay = Int(r.value) ?? pagesPerDay }
        }
    }

    func setFeed(on: Bool, pages: Int) async {
        guard !isDemo else { return }
        do {
            _ = try await api.rest("rpc/set_feed", method: "POST", json: ["p_on": on, "p_pages_per_day": pages])
            problem = nil
        } catch { problem = "That didn't save: \(error.localizedDescription)" }
        await loadSettings()
    }
}
