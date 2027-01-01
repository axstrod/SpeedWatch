import SwiftUI

struct TalkComment: Codable, Identifiable, Hashable {
    var id: UUID
    var author: UUID
    var handle: String
    var car: String?
    var avatar: String?
    var body: String
    var createdAt: Date
    enum CodingKeys: String, CodingKey { case id, author, handle, car, avatar, body, createdAt = "created_at" }
}

struct TalkCount: Codable, Hashable {
    var ref: String
    var likes: Int
    var liked: Bool
    var comments: Int
    var photos: Int
}

/// Comments on a meet or a posted road.
struct TalkView: View {
    let ref: String
    let title: String
    /// Your own road: you can take anyone's comment off it.
    var mine = false
    var changed: (Int) -> Void = { _ in }
    @State private var people = PeopleStore.shared
    @State private var list: [TalkComment] = []
    @State private var loaded = false
    @State private var draft = ""
    @State private var sending = false
    @State private var problem: String?
    @State private var needsProfile = false
    @State private var reporting: TalkComment?

    var body: some View {
        FeedAgeGate { content }
            .appBackground()
            .navigationTitle("Comments").navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $needsProfile) { ProfileSetupSheet(community: people.community) { Task { await send() } } }
            .confirmationDialog("What's wrong with this comment?", isPresented: Binding(get: { reporting != nil }, set: { if !$0 { reporting = nil } }),
                                titleVisibility: .visible, presenting: reporting) { c in
                ForEach(Community.reportReasons, id: \.self) { r in
                    Button(reportTitle(r)) { act { try await people.community.report(type: "talk_comment", id: c.id, reason: r) } hide: { $0.id == c.id } }
                }
            }
    }

    private var content: some View {
        List {
            Text(verbatim: title).font(.headline).listRowSeparator(.hidden)
            if loaded && list.isEmpty && problem == nil { Text("No comments yet.").foregroundStyle(.secondary).listRowSeparator(.hidden) }
            ForEach(list) { c in row(c).listRowSeparator(.hidden) }
            if let problem { Text(problem).font(.footnote).foregroundStyle(.orange).listRowSeparator(.hidden) }
        }
        .listStyle(.plain)
        .task { await load() }
        .refreshable { await load() }
        .safeAreaInset(edge: .bottom) {
            HStack(alignment: .bottom, spacing: 10) {
                TextField("Add a comment", text: $draft, axis: .vertical).lineLimit(1...5).accessibilityIdentifier("talkField")
                Button("Send") { Task { await send() } }.fontWeight(.semibold)
                    .disabled(sending || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.horizontal, 16).padding(.vertical, 11)
            .background(Theme.panel, in: .rect(cornerRadius: 22))
            .padding(.horizontal, 12).padding(.vertical, 8).background(.bar)
        }
    }

    private func row(_ c: TalkComment) -> some View {
        HStack(alignment: .top, spacing: 11) {
            PersonAvatar(handle: c.handle, key: c.avatar, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    HandleMenu(handle: c.handle, user: c.author, changed: { Task { await load() } }) { Text(c.handle).font(.subheadline.weight(.semibold)) }
                    Text([c.car, feedAge(c.createdAt)].compactMap { $0 }.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Text(verbatim: c.body).font(.subheadline)
            }
            Spacer(minLength: 0)
            Menu {
                if mine || people.isMe(c.author) {
                    Button("Delete comment", systemImage: "trash", role: .destructive) {
                        act { _ = try await people.call("unsay", ["p_id": c.id.uuidString]) } hide: { $0.id == c.id }
                    }
                }
                if !people.isMe(c.author) { Button("Report comment", systemImage: "flag") { reporting = c } }
            } label: { Image(systemName: "ellipsis").font(.caption).foregroundStyle(.secondary).frame(width: 32, height: 32).contentShape(Rectangle()) }
            .accessibilityLabel("Options for \(c.handle)'s comment")
        }
    }

    private func load() async {
        #if DEBUG
        if PeopleStore.isDemo { list = PeopleStore.demoTalk; loaded = true; return }
        #endif
        do { list = try await people.get("talk", ["p_ref": ref]); changed(list.count); problem = nil }
        catch is CancellationError { return } catch { problem = feedProblem(error) }
        loaded = true
    }

    private func send() async {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !sending else { return }
        sending = true; defer { sending = false }
        do {
            try await people.community.ensureSignedIn()
            guard people.community.profile != nil else { needsProfile = true; return }
            _ = try await people.call("say", ["p_ref": ref, "p_body": String(text.prefix(1000))])
            draft = ""
            await load()
        } catch { problem = feedProblem(error) }
    }

    private func act(_ f: @escaping () async throws -> Void, hide: @escaping (TalkComment) -> Bool) {
        Task {
            do { try await f(); list.removeAll(where: hide); changed(list.count) } catch { problem = feedProblem(error) }
        }
    }
}

/// Likes, comments and photos on a meet's page.
struct MeetTalkSection: View {
    let ref: String
    let name: String
    @State private var people = PeopleStore.shared
    @State private var count: TalkCount?
    @State private var photos: FeedStore
    @State private var posting = false
    @State private var needsProfile = false
    @State private var problem: String?

    init(ref: String, name: String) {
        self.ref = ref
        self.name = name
        _photos = State(initialValue: FeedStore(meet: ref))
    }

    var body: some View {
        if !AgeCheck.shared.isUnder13 {
            Section {
                HStack(spacing: 26) {
                    Button(action: like) {
                        Label("\(count?.likes ?? 0)", systemImage: count?.liked == true ? "flame.fill" : "flame")
                            .foregroundStyle(count?.liked == true ? Theme.accent : Color.primary)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("\(count?.likes ?? 0) likes\(count?.liked == true ? ", you like this" : "")").accessibilityIdentifier("meetLike")
                    Spacer()
                    if FeedSwitch.on {
                        Button { posting = true } label: { Label("Post a photo", systemImage: "camera") }
                            .buttonStyle(.borderless).accessibilityIdentifier("meetPhoto")
                    }
                }
                // On this row, not the Section, which would hand them to every row.
                .task { await load() }
                .sheet(isPresented: $posting) { FeedPostSheet(store: photos, placeName: name, meetRef: ref) { Task { await load() } } }
                .sheet(isPresented: $needsProfile) { ProfileSetupSheet(community: people.community, done: like) }
                NavigationLink { TalkView(ref: ref, title: name) { count?.comments = $0 } } label: {
                    Label("\(count?.comments ?? 0) comments", systemImage: "bubble.left")
                }
                .accessibilityIdentifier("meetComments")
                if FeedSwitch.on && !photos.posts.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(photos.posts) { p in
                                NavigationLink {
                                    ScrollView { FeedCard(post: photos.posts.first { $0.id == p.id } ?? p, store: photos).padding(.vertical, 8) }
                                        .appBackground().navigationTitle(name).navigationBarTitleDisplayMode(.inline)
                                } label: { FeedImage(key: p.thumbKey ?? p.photoKey, ratio: 1).frame(width: 110, height: 110).clipShape(.rect(cornerRadius: 10)) }
                                .buttonStyle(.plain).accessibilityLabel("Photo by \(p.handle)")
                            }
                        }
                    }
                }
                if let problem { Text(problem).font(.footnote).foregroundStyle(.orange) }
            } header: { Text("From the crew") }
        }
    }

    private func load() async {
        #if DEBUG
        if PeopleStore.isDemo { count = TalkCount(ref: ref, likes: 23, liked: false, comments: 4, photos: 3); return }
        #endif
        // Loading must not ask for an age: this shows on every meet.
        guard AgeCheck.shared.bracket != nil else { return }
        if let c: [TalkCount] = try? await people.get("talk_counts", ["p_refs": [ref]]) { count = c.first }
        if FeedSwitch.on, (count?.photos ?? 0) > 0 { await photos.reload() }
    }

    private func like() {
        Task {
            let on = !(count?.liked ?? false)
            do {
                if !PeopleStore.isDemo {
                    try await people.community.ensureSignedIn()
                    guard people.community.profile != nil else { needsProfile = true; return }
                    _ = try await people.call("like_ref", ["p_ref": ref, "p_on": on])
                }
                var c = count ?? TalkCount(ref: ref, likes: 0, liked: false, comments: 0, photos: 0)
                c.liked = on; c.likes = max(0, c.likes + (on ? 1 : -1))
                count = c; problem = nil
            } catch { problem = feedProblem(error) }
        }
    }
}
