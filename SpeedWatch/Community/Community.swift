import Foundation
import Observation
import UIKit
import Vision
import CoreImage

/// Rows as the API returns them.
struct Post: Codable, Identifiable, Hashable {
    struct Author: Codable, Hashable { var handle: String; var car: String? }
    struct Reaction: Codable, Hashable { var emoji: String; var userID: String
        enum CodingKeys: String, CodingKey { case emoji, userID = "user_id" } }
    var id: UUID
    var author: UUID
    var spotID: String?
    var roadID: String?
    var caption: String?
    var photoKey: String
    var status: String
    var createdAt: Date
    var profiles: Author?
    var reactions: [Reaction]?
    var comments: [CountRow]?

    struct CountRow: Codable, Hashable { var count: Int }

    enum CodingKeys: String, CodingKey {
        case id, author, caption, status, profiles, reactions, comments
        case spotID = "spot_id", roadID = "road_id", photoKey = "photo_key", createdAt = "created_at"
    }

    var commentCount: Int { comments?.first?.count ?? 0 }

    /// Reaction tallies in a fixed order, with whether `me` reacted.
    func tally(me: String?) -> [(emoji: String, count: Int, mine: Bool)] {
        Community.emojis.map { e in
            let rs = (reactions ?? []).filter { $0.emoji == e }
            return (e, rs.count, rs.contains { $0.userID.lowercased() == me?.lowercased() })
        }
    }
}

struct Comment: Codable, Identifiable, Hashable {
    var id: UUID
    var author: UUID
    var body: String
    var createdAt: Date
    var profiles: Post.Author?
    enum CodingKeys: String, CodingKey { case id, author, body, profiles, createdAt = "created_at" }
}

struct Profile: Codable, Hashable { var id: UUID; var handle: String; var car: String? }

/// Community photos, threads and reactions on spots and roads.
@MainActor
@Observable
final class Community {
    static let shared = Community()
    nonisolated static let emojis = ["🔥", "😍", "🏁", "👏", "😂"]
    nonisolated static let reportReasons = ["spam", "nudity", "violence", "harassment", "doxxing", "illegal", "other"]

    let api: Supabase
    private(set) var profile: Profile?
    private(set) var profileChecked = false
    private var photoCache: [String: UIImage] = [:]

    init(api: Supabase = .shared) { self.api = api }

    nonisolated static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        d.dateDecodingStrategy = .custom { dec in
            var s = try dec.singleValueContainer().decode(String.self)
            // Postgres sends microseconds (.123456); the formatter wants milliseconds.
            if let r = s.range(of: #"\.(\d{3})\d+"#, options: .regularExpression) {
                s.replaceSubrange(r, with: String(s[r].prefix(4)))
            }
            if let date = iso.date(from: s) ?? plain.date(from: s) { return date }
            throw DecodingError.dataCorrupted(.init(codingPath: dec.codingPath, debugDescription: "bad date \(s)"))
        }
        return d
    }()

    /// Makes sure there's a session (anonymous if needed) and loads the profile.
    func ensureSignedIn() async throws {
        if !api.isSignedIn { try await api.signInAnonymously() }
        if !profileChecked { try await loadProfile() }
    }

    func loadProfile() async throws {
        guard let id = api.session?.userID else { return }
        let data = try await api.rest("profiles?select=id,handle,car&id=eq.\(id)")
        profile = try Self.decoder.decode([Profile].self, from: data).first
        profileChecked = true
    }

    func createProfile(handle: String, car: String?) async throws {
        guard let id = api.session?.userID else { throw SupabaseError.notSignedIn }
        var row: [String: Any] = ["id": id, "handle": handle]
        if let car, !car.isEmpty { row["car"] = car }
        _ = try await api.rest("profiles", method: "POST", json: row)
        try await loadProfile()
    }

    nonisolated static func validHandle(_ h: String) -> Bool {
        h.range(of: "^[A-Za-z0-9_]{3,20}$", options: .regularExpression) != nil && !reservedHandle(h)
    }

    /// Names that could pass as the app or its staff (same rule as the database).
    nonisolated static func reservedHandle(_ h: String) -> Bool {
        h.lowercased().range(of: "^(speed_?watch.*|curve_?crew.*|admin.*|official.*|support|help|moderators?|mods?|staff|team|security|system|root|null|undefined)$",
                             options: .regularExpression) != nil
    }

    // MARK: Posts

    static let postSelect = "id,author,spot_id,road_id,caption,photo_key,status,created_at,profiles(handle,car),reactions(emoji,user_id),comments(count)"

    func posts(spotID: String? = nil, roadID: String? = nil) async throws -> [Post] {
        var q = "posts?select=\(Self.postSelect)&order=created_at.desc&limit=50"
        if let spotID { q += "&spot_id=eq.\(Self.enc(spotID))" }
        if let roadID { q += "&road_id=eq.\(Self.enc(roadID))" }
        return try Self.decoder.decode([Post].self, from: try await api.rest(q))
    }

    func post(_ id: UUID) async throws -> Post? {
        try Self.decoder.decode([Post].self, from: try await api.rest("posts?select=\(Self.postSelect)&id=eq.\(id)")).first
    }

    /// Prepares the photo on the phone (resize, strip metadata, blur plates),
    /// uploads it to your folder, then creates the post.
    func createPost(image: UIImage, caption: String, spotID: String?, roadID: String?) async throws {
        try await ensureSignedIn()
        guard let uid = api.session?.userID else { throw SupabaseError.notSignedIn }
        guard let jpeg = await PhotoPrep.prepare(image) else { throw SupabaseError.badResponse }
        let key = "\(uid.lowercased())/\(UUID().uuidString.lowercased()).jpg"
        try await api.uploadPhoto(jpeg, key: key)
        var row: [String: Any] = ["photo_key": key]
        if !caption.isEmpty { row["caption"] = String(caption.prefix(500)) }
        if let spotID { row["spot_id"] = spotID }
        if let roadID { row["road_id"] = roadID }
        do {
            _ = try await api.rest("posts", method: "POST", json: row)
        } catch {
            // Refused (the word filter, a limit): don't leave the photo behind.
            if error is SupabaseError { try? await api.deletePhotos([key]) }
            throw error
        }
        print("SpeedWatch COMMUNITY posted \(key)"); fflush(stdout)
    }

    func deletePost(_ p: Post) async throws {
        _ = try await api.rest("posts?id=eq.\(p.id)", method: "DELETE")
    }

    func toggleReaction(_ emoji: String, on p: Post) async throws {
        guard let me = api.session?.userID else { throw SupabaseError.notSignedIn }
        if p.tally(me: me).first(where: { $0.emoji == emoji })?.mine == true {
            _ = try await api.rest("reactions?post_id=eq.\(p.id)&user_id=eq.\(me)&emoji=eq.\(Self.enc(emoji))", method: "DELETE")
        } else {
            _ = try await api.rest("reactions", method: "POST", json: ["post_id": p.id.uuidString, "emoji": emoji])
        }
    }

    // MARK: Threads

    func comments(on p: Post) async throws -> [Comment] {
        let data = try await api.rest("comments?select=id,author,body,created_at,profiles(handle,car)&post_id=eq.\(p.id)&order=created_at.asc")
        return try Self.decoder.decode([Comment].self, from: data)
    }

    func addComment(_ body: String, to p: Post) async throws {
        _ = try await api.rest("comments", method: "POST", json: ["post_id": p.id.uuidString, "body": String(body.prefix(1000))])
    }

    func deleteComment(_ c: Comment) async throws {
        _ = try await api.rest("comments?id=eq.\(c.id)", method: "DELETE")
    }

    // MARK: Safety

    func report(type: String, id: UUID, reason: String) async throws {
        _ = try await api.rest("reports", method: "POST", json: ["target_type": type, "target_id": id.uuidString, "reason": reason],
                               prefer: "resolution=ignore-duplicates")
    }

    func block(_ user: UUID) async throws {
        guard let me = api.session?.userID else { throw SupabaseError.notSignedIn }
        _ = try await api.rest("blocks", method: "POST", json: ["blocker": me, "blocked": user.uuidString],
                               prefer: "resolution=ignore-duplicates")
    }

    /// The account behind a handle, for boards that send only the handle.
    /// Handles are unique; nil when that person renamed or deleted theirs.
    func userID(handle: String) async throws -> UUID? {
        struct Found: Decodable { var id: UUID }
        try await ensureSignedIn()
        return try Self.decoder.decode([Found].self, from: try await api.rest(Self.userPath(handle: handle))).first?.id
    }

    nonisolated static func userPath(handle: String) -> String { "profiles?select=id&handle=eq.\(enc(handle))" }

    func deleteAccount() async throws {
        guard let me = api.session?.userID else { return }
        let data = try await api.rest("posts?select=photo_key&author=eq.\(me)")
        var keys = ((try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] ?? []).compactMap { $0["photo_key"] as? String }
        // Shared spots and builds (migration 0010; missing tables just add nothing).
        for table in ["car_spots", "builds"] {
            if let d = try? await api.rest("\(table)?select=photo_key&author=eq.\(me)"),
               let rows = (try? JSONSerialization.jsonObject(with: d)) as? [[String: Any]] {
                keys += rows.compactMap { $0["photo_key"] as? String }
            }
        }
        try await api.deleteAccount(photoKeys: keys)
        profile = nil
        profileChecked = false
    }

    func signOut() {
        api.signOut()
        profile = nil
        profileChecked = false
    }

    // MARK: Photos

    func image(_ key: String) async -> UIImage? {
        if let i = photoCache[key] { return i }
        guard let data = try? await api.downloadPhoto(key), let img = UIImage(data: data) else { return nil }
        photoCache[key] = img
        return img
    }

    nonisolated static func enc(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? s
    }
}

/// On-phone photo prep before anything is uploaded.
enum PhotoPrep {
    static let maxSide: CGFloat = 2048

    /// Resizes to 2048 px, blurs text that looks like a licence plate, and
    /// re-encodes as JPEG, which drops all metadata (GPS, device, time).
    static func prepare(_ image: UIImage) async -> Data? {
        let resized = resize(image)
        let blurred = await blurPlates(resized) ?? resized
        return blurred.jpegData(compressionQuality: 0.8)
    }

    static func resize(_ image: UIImage) -> UIImage {
        let s = image.size
        let scale = min(1, maxSide / max(s.width, s.height))
        let size = CGSize(width: (s.width * scale).rounded(), height: (s.height * scale).rounded())
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        return UIGraphicsImageRenderer(size: size, format: fmt).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
    }

    /// Plate-like text: 5–8 letters and digits with at least one of each
    /// (California plates are like 8ABC123).
    static func looksLikePlate(_ s: String) -> Bool {
        let t = s.uppercased().replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "-", with: "")
        guard (5...8).contains(t.count), t.allSatisfy({ $0.isLetter || $0.isNumber }) else { return false }
        return t.contains(where: \.isNumber) && t.contains(where: \.isLetter)
    }

    static func blurPlates(_ image: UIImage) async -> UIImage? {
        guard let cg = image.cgImage else { return nil }
        let boxes: [CGRect] = await withCheckedContinuation { cont in
            let req = VNRecognizeTextRequest { req, _ in
                let obs = (req.results as? [VNRecognizedTextObservation]) ?? []
                cont.resume(returning: obs.filter { o in
                    o.topCandidates(1).first.map { looksLikePlate($0.string) } ?? false
                }.map(\.boundingBox))
            }
            req.recognitionLevel = .accurate
            req.usesLanguageCorrection = false
            do { try VNImageRequestHandler(cgImage: cg).perform([req]) } catch { cont.resume(returning: []) }
        }
        guard !boxes.isEmpty else { return image }
        let w = CGFloat(cg.width), h = CGFloat(cg.height)
        let base = CIImage(cgImage: cg)
        let blurred = base.clampedToExtent().applyingGaussianBlur(sigma: 18).cropped(to: base.extent)
        var out = base
        for b in boxes {
            // Vision boxes are normalised with origin bottom-left, like Core Image.
            let r = CGRect(x: b.minX * w, y: b.minY * h, width: b.width * w, height: b.height * h).insetBy(dx: -12, dy: -12)
            out = blurred.cropped(to: r).composited(over: out)
        }
        guard let result = CIContext().createCGImage(out, from: base.extent) else { return nil }
        print("SpeedWatch COMMUNITY blurred \(boxes.count) plate(s)"); fflush(stdout)
        return UIImage(cgImage: result)
    }
}
