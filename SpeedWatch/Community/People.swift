import Foundation
import Observation

/// What two people are to each other (migration 0025).
enum FriendState: String, Codable { case me, friends, asked, askedYou = "asked_you", none, blocked }

/// Someone in a list: friends, search, who liked something.
struct Person: Codable, Identifiable, Hashable {
    var id: UUID
    var handle: String
    var car: String?
    var avatar: String?
    var state: FriendState
}

struct PersonPage: Codable, Hashable {
    struct Meet: Codable, Hashable, Identifiable {
        var id: UUID
        var title: String
        var place: String
        var startsAt: Date
        enum CodingKeys: String, CodingKey { case id, title, place, startsAt = "starts_at" }
    }
    var id: UUID
    var handle: String
    var car: String?
    var state: FriendState
    var bio: String?
    var avatar: String?
    var requestsFrom: String?
    var canAsk: Bool?
    var friends: Int?
    var photos: Int?
    var roads: Int?
    var meets: [Meet]?
    enum CodingKeys: String, CodingKey {
        case id, handle, car, state, bio, avatar, friends, photos, roads, meets
        case requestsFrom = "requests_from", canAsk = "can_ask"
    }
}

/// One conversation in the list.
struct InboxRow: Codable, Identifiable, Hashable {
    var id: UUID            // the other person
    var handle: String
    var car: String?
    var avatar: String?
    var body: String
    var mine: Bool
    var createdAt: Date
    var unread: Int
    var friends: Bool
    enum CodingKeys: String, CodingKey { case id, handle, car, avatar, body, mine, unread, friends, createdAt = "created_at" }
}

struct ChatMessage: Codable, Identifiable, Hashable {
    var id: UUID
    var author: UUID
    var handle: String
    var body: String
    var createdAt: Date
    enum CodingKeys: String, CodingKey { case id, author, handle, body, createdAt = "created_at" }

    /// The convoy an invite in this message leads to.
    var convoyCode: String? { body.contains("join#") ? ConvoyLink.code(fromText: body) : nil }
}

/// Who may ask to be friends.
enum RequestsFrom: String, CaseIterable, Identifiable {
    case everyone, known, nobody
    var id: Self { self }
    var title: String {
        switch self {
        case .everyone: "Everyone"
        case .known: "People in my clubs and convoys"
        case .nobody: "Nobody"
        }
    }
    static func choices(minor: Bool) -> [RequestsFrom] { minor ? [.known, .nobody] : allCases }
}

/// Friends, messages and profiles.
@MainActor
@Observable
final class PeopleStore {
    static let shared = PeopleStore()

    private(set) var friends: [Person] = []
    private(set) var inbox: [InboxRow] = []
    private(set) var unread = 0
    private(set) var requests = 0
    private(set) var loaded = false
    /// The server doesn't have migration 0025 yet.
    private(set) var unavailable = false
    @ObservationIgnored private var toldUnread = 0
    @ObservationIgnored private var toldRequests = 0
    @ObservationIgnored private var owner: String?
    let community: Community

    init(community: Community = .shared) {
        self.community = community
        #if DEBUG
        if Self.isDemo { friends = Self.demoFriends; inbox = Self.demoInbox; unread = 2; requests = 1; loaded = true }
        #endif
    }

    static var isDemo: Bool {
        #if DEBUG
        return UserDefaults.standard.bool(forKey: "SWFeedDemo")
        #else
        return false
        #endif
    }

    var badge: Int { unread + requests }
    var myID: UUID? { community.api.session.flatMap { UUID(uuidString: $0.userID) } }
    func isMe(_ id: UUID?) -> Bool { id != nil && id == myID }

    func friend(_ handle: String) -> Person? { friends.first { $0.handle == handle } }

    // MARK: Calls

    func call(_ fn: String, _ body: [String: Any] = [:]) async throws -> Data {
        try await community.ensureSignedIn()
        do {
            let d = try await community.api.rest("rpc/\(fn)", method: "POST", json: body)
            unavailable = false
            return d
        } catch SupabaseError.http(404, let m) {
            unavailable = true
            throw SupabaseError.http(404, m.contains("schema cache") || m.isEmpty ? "This isn't switched on yet." : m)
        }
    }

    func get<T: Decodable>(_ fn: String, _ body: [String: Any] = [:]) async throws -> T {
        try Community.decoder.decode(T.self, from: try await call(fn, body))
    }

    // MARK: Lists

    func load() async throws {
        guard !Self.isDemo else { return }
        forgetOtherAccount()
        await protectMinor()
        let f: [Person] = try await get("my_friends")
        let i: [InboxRow] = try await get("inbox")
        friends = f; inbox = i; loaded = true
        count(unread: i.reduce(0) { $0 + $1.unread }, requests: f.filter { $0.state == .askedYou }.count)
        toldUnread = unread; toldRequests = requests      // they're looking at it
    }

    /// Once a minute while the app is open, and when iOS wakes it in the
    /// background. Only for people who already have a handle.
    func poll() async {
        guard !Self.isDemo, community.api.isSignedIn else { return }
        forgetOtherAccount()
        try? await community.ensureSignedIn()
        guard community.profile != nil else { return }
        await protectMinor()
        struct Waiting: Decodable { var messages: Int; var requests: Int }
        guard let w: Waiting = try? await get("people_waiting") else { return }
        count(unread: w.messages, requests: w.requests)
        if let text = Self.news(unread: unread, told: toldUnread, requests: requests, toldRequests: toldRequests) {
            RoadWatch.post(title: "CurveCrew", body: text)
        }
        toldUnread = unread; toldRequests = requests
        if !loaded, let f: [Person] = try? await get("my_friends") { friends = f; loaded = true }
    }

    /// The words of a notification, or nil when nothing is new. Never says what a message says.
    nonisolated static func news(unread: Int, told: Int, requests: Int, toldRequests: Int) -> String? {
        if unread > told { return unread == 1 ? "You have a new message" : "You have \(unread) unread messages" }
        if requests > toldRequests { return requests == 1 ? "Someone wants to be friends" : "\(requests) people want to be friends" }
        return nil
    }

    private func count(unread u: Int, requests r: Int) { unread = u; requests = r }

    func forgetOtherAccount() {
        let me = community.api.session?.userID
        guard owner != me else { return }
        owner = me
        friends = []; inbox = []; unread = 0; requests = 0; toldUnread = 0; toldRequests = 0; loaded = false
    }

    // MARK: Changes

    /// Under 18, only people from the same club or convoy can ask to be
    /// friends, and search doesn't list them. The phone knows the age and the
    /// server doesn't, so the phone has to ask for this.
    func protectMinor() async {
        guard AgeCheck.shared.isMinor, community.profile != nil, let me = community.api.session?.userID else { return }
        let key = "requestsClosed.\(me)"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        if (try? await call("set_person", ["p_requests_from": RequestsFrom.known.rawValue])) != nil {
            UserDefaults.standard.set(true, forKey: key)
        }
    }

    func page(id: UUID?, handle: String) async throws -> PersonPage? {
        #if DEBUG
        if Self.isDemo { return Self.demoPage(handle) }
        #endif
        await protectMinor()
        return try await get("person_page", id.map { ["p_user": $0.uuidString] } ?? ["p_handle": handle])
    }

    func find(_ text: String) async throws -> [Person] {
        #if DEBUG
        if Self.isDemo { return Self.demoFriends.filter { $0.handle.hasPrefix(text.lowercased()) } }
        #endif
        return try await get("find_people", ["p_text": text])
    }

    /// Asks, or says yes if they asked first.
    func ask(_ user: UUID) async throws -> FriendState {
        await protectMinor()
        let s: String = try await get("ask_friend", ["p_user": user.uuidString])
        try? await load()
        return FriendState(rawValue: s) ?? .asked
    }

    func answer(_ user: UUID, yes: Bool) async throws {
        if Self.isDemo { friends.removeAll { $0.id == user }; requests = 0; return }
        _ = try await call("answer_friend", ["p_user": user.uuidString, "p_yes": yes])
        try? await load()
    }

    /// Ends a friendship or takes back a request.
    func remove(_ user: UUID) async throws {
        _ = try await call("remove_friend", ["p_user": user.uuidString])
        try? await load()
    }

    func block(_ user: UUID) async throws {
        try await community.block(user)
        friends.removeAll { $0.id == user }
        inbox.removeAll { $0.id == user }
    }

    func unblock(_ user: UUID) async throws {
        guard let me = community.api.session?.userID else { throw SupabaseError.notSignedIn }
        _ = try await community.api.rest("blocks?blocker=eq.\(me)&blocked=eq.\(user)", method: "DELETE")
    }

    func save(bio: String?, avatar: UUID? = nil, noAvatar: Bool = false, requestsFrom: RequestsFrom? = nil) async throws {
        var b: [String: Any] = ["p_no_avatar": noAvatar]
        if let bio { b["p_bio"] = String(bio.prefix(160)) }
        if let avatar { b["p_avatar"] = avatar.uuidString }
        if let requestsFrom { b["p_requests_from"] = requestsFrom.rawValue }
        _ = try await call("set_person", b)
    }

    // MARK: Messages

    func send(_ text: String, to chat: Chat) async throws {
        var b: [String: Any] = ["p_body": String(text.prefix(1000))]
        switch chat {
        case .person(let id, _): b["p_to"] = id.uuidString
        case .convoy(let id, _): b["p_convoy"] = id.uuidString
        }
        _ = try await call("send_message", b)
    }

    /// Newest first, 50 at a time. Marks the chat read.
    func messages(_ chat: Chat, before: Date? = nil) async throws -> [ChatMessage] {
        #if DEBUG
        if Self.isDemo { return Self.demoMessages(chat) }
        #endif
        var b: [String: Any] = switch chat {
        case .person(let id, _): ["p_with": id.uuidString]
        case .convoy(let id, _): ["p_convoy": id.uuidString]
        }
        if let before {
            let f = ISO8601DateFormatter()
            f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            b["p_before"] = f.string(from: before.addingTimeInterval(0.001))   // see FeedStore.query
        }
        return try await get("read_messages", b)
    }

    func unsend(_ m: ChatMessage) async throws { _ = try await call("delete_message", ["p_id": m.id.uuidString]) }

    /// The invite to the convoy that's running, as a message.
    func inviteToConvoy(_ user: UUID) async throws {
        guard let v = ConvoySession.shared.convoy, v.linkWorks else { throw PeopleProblem.noInvite }
        try await send("Join my convoy \(v.name): \(ConvoyLink.url(code: v.code).absoluteString)", to: .person(user, ""))
    }

    /// Older pages and refreshes overlap; each message shows once, oldest first.
    nonisolated static func merged(_ a: [ChatMessage], _ b: [ChatMessage]) -> [ChatMessage] {
        var byID: [UUID: ChatMessage] = [:]
        for m in a + b { byID[m.id] = m }
        return byID.values.sorted { ($0.createdAt, $0.id.uuidString) < ($1.createdAt, $1.id.uuidString) }
    }
}

enum PeopleProblem: LocalizedError {
    case noInvite
    var errorDescription: String? { "The convoy's invite link is off, so there's nothing to send." }
}

/// A chat with one person, or with everyone in a convoy.
enum Chat: Hashable, Identifiable {
    case person(UUID, String)
    case convoy(UUID, String)
    var id: UUID { switch self { case .person(let i, _), .convoy(let i, _): i } }
    var title: String { switch self { case .person(_, let t), .convoy(_, let t): t } }
    var isConvoy: Bool { if case .convoy = self { true } else { false } }
}
