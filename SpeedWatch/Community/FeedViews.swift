import PhotosUI
import SwiftUI

/// The photo feed is hidden in 1.3 (John, January 1, 2027). Turning it on again also
/// needs the website, App Store and privacy texts and the paid Supabase plan.
/// Photos on roads and photo spots, there since 1.0, don't depend on this.
enum FeedSwitch {
    static var on: Bool {
        #if DEBUG
        return UserDefaults.standard.bool(forKey: "SWFeed")      // -SWFeed YES, for the feed's own tests
        #else
        return false
        #endif
    }
}

/// First tab: the photo feed (when it's on), posted roads and the meets, side by side.
struct SocialScreen: View {
    enum Page: String { case feed, roads, meets }
    static let key = "socialPage"
    @AppStorage(SocialScreen.key) private var page: Page = FeedSwitch.on ? .feed : .meets

    /// Phones that had the feed remember it as the open page.
    static func shown(_ p: Page, feedOn: Bool = FeedSwitch.on) -> Page { p == .feed && !feedOn ? .meets : p }

    var body: some View {
        Group {
            switch Self.shown(page) {
            case .feed: FeedScreen()
            case .roads: RoadsFeedScreen()
            case .meets: MeetsScreen()
            }
        }
        // Siri and Shortcuts open the meet map.
        .onChange(of: AppRouter.shared.openMeetsMap, initial: true) { _, open in if open { page = .meets } }
        #if DEBUG
        .onAppear {
            switch UserDefaults.standard.string(forKey: "SWTab") {
            case "meets": page = .meets
            case "feed": page = .feed
            case "roadfeed": page = .roads
            default: break
            }
        }
        #endif
    }
}

/// Feed | Roads | Meets, in the middle of the navigation bar of every page.
struct SocialPicker: View {
    @AppStorage(SocialScreen.key) private var page: SocialScreen.Page = FeedSwitch.on ? .feed : .meets

    var body: some View {
        Picker("Show", selection: Binding(get: { SocialScreen.shown(page) }, set: { page = $0 })) {
            if FeedSwitch.on { Text("Feed").tag(SocialScreen.Page.feed) }
            Text("Roads").tag(SocialScreen.Page.roads)
            Text("Meets").tag(SocialScreen.Page.meets)
        }
        .pickerStyle(.segmented)
        .frame(width: FeedSwitch.on ? 205 : 150)
        .accessibilityIdentifier("socialPicker")
    }
}

struct FeedScreen: View {
    @State private var store = FeedStore.shared
    @State private var review = ReviewStore.shared
    @State private var composing = false
    private var allowed: Bool { AgeCheck.shared.bracket.map { $0 > .under13 } ?? false }

    var body: some View {
        NavigationStack {
            FeedAgeGate { FeedList(store: store, showsScenes: true, compose: { composing = true }) }
            .appBackground()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) { SocialPicker() }
                if allowed { ToolbarItem(placement: .topBarLeading) { PeopleButton() } }
                if allowed {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Post") { composing = true }
                            .accessibilityLabel("Post a photo")
                            .accessibilityIdentifier("feedPost")
                    }
                }
                if review.isAdmin {
                    ToolbarItem(placement: .topBarLeading) {
                        NavigationLink { ReviewScreen() } label: {
                            Image(systemName: review.waiting > 0 ? "flag.badge.ellipsis.fill" : "flag")
                        }
                        .accessibilityLabel("Review, \(review.waiting) waiting")
                        .accessibilityIdentifier("feedReview")
                    }
                }
            }
            .sheet(isPresented: $composing) { FeedPostSheet(store: store) }
        }
    }
}

/// Shows what's inside to people 13 and up. Photos and comments come from other
/// people, so the age is needed before anyone can read them.
struct FeedAgeGate<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        if let age = AgeCheck.shared.bracket {
            if age == .under13 { UnderThirteenNotice() } else { content() }
        } else {
            ContentUnavailableView {
                Label("This is for people 13 and older", systemImage: "person.3")
            } description: {
                Text("Tell us your birth year to see it. We only ask once.")
            } actions: {
                Button("Enter birth year") { Task { await AgeCheck.shared.ask() } }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("feedAge")
            }
        }
    }
}

/// The scrolling list, for everyone or for one person.
struct FeedList: View {
    @Bindable var store: FeedStore
    var showsScenes = false
    var compose: (() -> Void)?
    @State private var loaded = false

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 18) {
                if showsScenes { scenes }
                if let p = store.problem {
                    Label(p, systemImage: "exclamationmark.triangle")
                        .font(.subheadline).foregroundStyle(.secondary).padding(.horizontal)
                }
                ForEach(store.posts) { p in
                    FeedCard(post: p, store: store)
                        .task { await store.loadMore(after: p) }
                }
                if store.loading { ProgressView().padding() }
                else if store.posts.isEmpty && store.problem == nil && loaded { empty }
                else if store.ended && store.posts.count > 3 {
                    Text("That's everything").font(.footnote).foregroundStyle(.secondary).padding(.vertical, 8)
                }
            }
            .padding(.vertical, 8)
        }
        .refreshable { await store.reload() }
        .task(id: store.scene) { await store.reload(); loaded = true }
    }

    private var scenes: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip("Everyone", nil)
                ForEach(CarScene.allCases) { chip($0.short, $0) }
            }
            .padding(.horizontal, 14)
        }
    }

    private func chip(_ title: String, _ s: CarScene?) -> some View {
        let on = store.scene == s
        return Button { store.scene = s } label: {
            Text(title).font(Theme.label(.subheadline))
                .padding(.horizontal, 13).padding(.vertical, 7)
                .background(on ? Theme.accent : Theme.panel, in: .capsule)
                .foregroundStyle(on ? (RGB(Theme.accent).luminance > 0.5 ? Color.black : Color.white) : Color.primary)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var empty: some View {
        VStack(spacing: 14) {
            Image(systemName: "camera").font(.largeTitle).foregroundStyle(Theme.accent)
            Text(store.scene == nil ? "No photos yet" : "No \(store.scene!.short) photos yet").font(.headline)
            Text("Got a good one of your car, or the view from a pull-off?").font(.subheadline).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if let compose { Button("Post a photo", action: compose).buttonStyle(.borderedProminent) }
        }
        .padding(.horizontal, 32).padding(.top, 60)
    }
}

/// A photo from the feed, filling the width.
struct FeedImage: View {
    let key: String
    var ratio: CGFloat? = nil
    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        // Tall photos are cropped to 4:5, wide ones keep their shape.
        let shape = ratio ?? image.map { max(0.8, min(1.91, $0.size.width / max($0.size.height, 1))) } ?? 1
        Color.primary.opacity(0.07)
            .aspectRatio(shape, contentMode: .fit)
            .overlay {
                if let image { Image(uiImage: image).resizable().scaledToFill() }
                else if failed { Image(systemName: "photo").font(.title).foregroundStyle(.secondary) }
                else { ProgressView() }
            }
            .clipped()
            .contentShape(Rectangle())
            .task(id: key) {
                #if DEBUG
                if UserDefaults.standard.bool(forKey: "SWFeedDemo") { image = FeedStore.demoImage(key); return }
                #endif
                image = await FeedPhotos.shared.image(key, api: .shared)
                failed = image == nil && !Task.isCancelled
            }
    }
}

struct FeedAvatar: View {
    let handle: String
    var size: CGFloat = 36

    var body: some View {
        Text(handle.prefix(1).uppercased())
            .font(.system(size: size * 0.45, weight: .bold))
            .foregroundStyle(Theme.accent)
            .frame(width: size, height: size)
            .background(Theme.panel, in: .circle)
            .accessibilityHidden(true)
    }
}

/// "2h", "3d": short, like people expect in a feed.
func feedAge(_ d: Date, now: Date = Date()) -> String {
    let m = Int(max(0, now.timeIntervalSince(d)) / 60)
    switch m {
    case 0: return "now"
    case ..<60: return "\(m)m"
    case ..<(60 * 24): return "\(m / 60)h"
    case ..<(60 * 24 * 7): return "\(m / 60 / 24)d"
    default: return d.formatted(.dateTime.month(.abbreviated).day())
    }
}

/// The server's own sentence when it has one ("slow down...", the word filter).
func feedProblem(_ error: Error) -> String {
    if (error as NSError).domain == NSURLErrorDomain { return "You're offline. Try again when you have signal." }
    if case SupabaseError.http(let code, let msg) = error {
        if msg.contains("row-level security") { return "That photo isn't there anymore." }
        return code >= 500 || msg.isEmpty ? "The server had a problem. Try again in a minute." : msg
    }
    return error.localizedDescription
}

/// The reasons people see, in plain words; the server gets the short name.
func reportTitle(_ reason: String) -> String {
    switch reason {
    case "nudity": "Nudity or an intimate photo"
    case "violence": "Violence"
    case "harassment": "Bullying or threats"
    case "doxxing": "Shows private information"
    case "illegal": "Street racing or something illegal"
    case "spam": "Spam or a scam"
    default: "Something else"
    }
}

struct FeedCard: View {
    let post: FeedPost
    let store: FeedStore
    @State private var reporting = false
    @State private var blocking = false
    @State private var deleting = false
    @State private var needsProfile = false
    @State private var notice: String?

    private var road: AreaRoad? { post.roadID.flatMap { id in BayAreaRoads.shared.roads.first { $0.id == id } } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                HandleMenu(handle: post.handle, user: post.author, changed: { Task { await store.reload() } }) {
                    HStack(spacing: 10) {
                        PersonAvatar(handle: post.handle, key: post.avatar, size: 36)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(post.handle).font(.subheadline.weight(.semibold))
                            if let car = post.car, !car.isEmpty { Text(car).font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                }
                Spacer()
                Text(feedAge(post.createdAt)).font(.caption).foregroundStyle(.secondary)
                Menu {
                    if store.isMine(post) {
                        Button("Delete photo", systemImage: "trash", role: .destructive) { deleting = true }
                    } else {
                        Button("Report photo", systemImage: "flag") { reporting = true }
                        Button("Block \(post.handle)", systemImage: "hand.raised", role: .destructive) { blocking = true }
                    }
                } label: { Image(systemName: "ellipsis").frame(width: 36, height: 36).contentShape(Rectangle()) }
                .accessibilityLabel("Options for this photo")
                .accessibilityIdentifier("feedOptions")
            }
            .padding(.leading, 14).padding(.trailing, 6).padding(.bottom, 8)

            FeedImage(key: post.photoKey)
                .overlay(alignment: .topLeading) { roadTag }
                .overlay(alignment: .bottomLeading) { meetTag }
                .onTapGesture(count: 2) { if !post.liked { like() } }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Photo by \(post.handle)\(post.caption.map { ": \($0)" } ?? "")")

            if let w = post.waitingText {
                Label(w, systemImage: post.blocked ? "xmark.circle" : "hourglass")
                    .font(.caption).foregroundStyle(.orange).padding(.horizontal, 14).padding(.top, 10)
            }
            HStack(spacing: 20) {
                Button(action: like) {
                    Label("\(post.likes)", systemImage: post.liked ? "flame.fill" : "flame")
                        .foregroundStyle(post.liked ? Theme.accent : Color.primary)
                }
                .accessibilityLabel("\(post.likes) likes\(post.liked ? ", you like this" : "")")
                .accessibilityIdentifier("feedLike")
                NavigationLink { FeedComments(post: post, store: store) } label: {
                    Label("\(post.comments)", systemImage: "bubble.left")
                }
                .accessibilityLabel("\(post.comments) comments")
                .accessibilityIdentifier("feedComments")
                Spacer()
                if post.likes > 0 {
                    NavigationLink { LikersView(ref: "post:\(post.id.uuidString.lowercased())") } label: {
                        Text("Who liked it").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
            .buttonStyle(.plain)
            .font(.body.weight(.semibold))
            .padding(.horizontal, 14).padding(.vertical, 10)

            if let c = post.caption, !c.isEmpty {
                (Text(post.handle).fontWeight(.semibold) + Text(" ") + Text(verbatim: c))
                    .font(.subheadline).padding(.horizontal, 14)
            }
            if let notice { Text(notice).font(.footnote).foregroundStyle(.orange).padding(.horizontal, 14).padding(.top, 4) }
        }
        .confirmationDialog("What's wrong with this photo?", isPresented: $reporting, titleVisibility: .visible) {
            ForEach(Community.reportReasons, id: \.self) { r in
                Button(reportTitle(r)) { act { try await store.report(post, reason: r) } }
            }
        } message: { Text("We don't tell \(post.handle) who reported it.") }
        .confirmationDialog("Block \(post.handle)?", isPresented: $blocking, titleVisibility: .visible) {
            Button("Block", role: .destructive) { act { try await store.block(post) } }
        } message: { Text("You won't see each other's photos in the feed.") }
        .confirmationDialog("Delete this photo?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Delete photo", role: .destructive) { act { try await store.delete(post) } }
        } message: { Text("Its likes and comments go too.") }
        .sheet(isPresented: $needsProfile) { ProfileSetupSheet(community: .shared) { act { try await store.toggleLike(post) } } }
    }

    @ViewBuilder private var roadTag: some View {
        if let name = post.roadName, !name.isEmpty {
            let label = Label(name, systemImage: "road.lanes.curved.right")
                .font(Theme.label(.footnote))
                .foregroundStyle(.white)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(.black.opacity(0.65), in: .capsule)
                .padding(12)
            if let road {
                NavigationLink { AreaRoadDetail(road: road) } label: { label }.buttonStyle(.plain)
            } else { label }
        }
    }

    /// The meet the photo was posted from, linked while it's still listed.
    @ViewBuilder private var meetTag: some View {
        if let name = post.meetName, let ref = post.meetRef, store.meet == nil {
            let label = Label(name, systemImage: "person.3.fill").font(Theme.label(.footnote)).foregroundStyle(.white)
                .padding(.horizontal, 10).padding(.vertical, 6).background(.black.opacity(0.65), in: .capsule).padding(12)
            if ref.hasPrefix("event:"), let id = UUID(uuidString: String(ref.dropFirst(6))) {
                NavigationLink { EventLoader(id: id) } label: { label }.buttonStyle(.plain)
            } else if let m = MeetsModel.shared.meets.first(where: { "meet:\($0.id)" == ref }) {
                NavigationLink { MeetDetailView(meet: m, model: .shared) } label: { label }.buttonStyle(.plain)
            } else { label }
        }
    }

    private func like() { act { try await store.toggleLike(post) } }

    private func act(_ f: @escaping () async throws -> Void) {
        Task {
            do { notice = nil; try await f() } catch { notice = feedProblem(error) }
        }
    }
}

/// One person's photos, as a grid. Goes inside a ScrollView (PersonProfile).
struct PersonPhotos: View {
    let handle: String
    @State private var store: FeedStore

    init(author: UUID, handle: String) {
        self.handle = handle
        _store = State(initialValue: FeedStore(author: author))
    }

    var body: some View {
        VStack {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 3), spacing: 2) {
                ForEach(store.posts) { p in
                    NavigationLink {
                        ScrollView { FeedCard(post: store.posts.first { $0.id == p.id } ?? p, store: store).padding(.vertical, 8) }
                            .appBackground().navigationTitle(handle).navigationBarTitleDisplayMode(.inline)
                    } label: { FeedImage(key: p.thumbKey ?? p.photoKey, ratio: 1) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Photo\(p.caption.map { ": \($0)" } ?? "")")
                    .task { await store.loadMore(after: p) }
                }
            }
            if store.loading { ProgressView().padding() }
            else if let p = store.problem { Text(p).font(.subheadline).foregroundStyle(.secondary).padding() }
            else if store.posts.isEmpty { Text("No photos yet.").font(.subheadline).foregroundStyle(.secondary).padding(40) }
        }
        .task { if store.posts.isEmpty { await store.reload() } }
    }
}

struct FeedComments: View {
    let post: FeedPost
    let store: FeedStore
    var community: Community = .shared
    @State private var comments: [Comment] = []
    @State private var loaded = false
    @State private var draft = ""
    @State private var sending = false
    @State private var problem: String?
    @State private var needsProfile = false
    @State private var reporting: Comment?
    @FocusState private var typing: Bool

    private func mine(_ c: Comment) -> Bool { c.author.uuidString.lowercased() == community.api.session?.userID.lowercased() }

    var body: some View {
        List {
            HStack(alignment: .top, spacing: 12) {
                FeedImage(key: post.thumbKey ?? post.photoKey, ratio: 0.8).frame(width: 62).clipShape(.rect(cornerRadius: 9))
                VStack(alignment: .leading, spacing: 3) {
                    Text(post.handle).font(.subheadline.weight(.semibold))
                    if let c = post.caption { Text(verbatim: c).font(.subheadline) }
                }
            }
            .listRowSeparator(.hidden)
            if comments.isEmpty && loaded && problem == nil {
                Text("No comments yet. Say something about it.").font(.subheadline).foregroundStyle(.secondary).listRowSeparator(.hidden)
            }
            ForEach(comments) { c in row(c).listRowSeparator(.hidden) }
            if let problem { Text(problem).font(.footnote).foregroundStyle(.orange).listRowSeparator(.hidden) }
        }
        .listStyle(.plain)
        .appBackground()
        .navigationTitle("Comments")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) { composer }
        .task { await load() }
        .refreshable { await load() }
        .sheet(isPresented: $needsProfile) { ProfileSetupSheet(community: community) { Task { await send() } } }
        .confirmationDialog("What's wrong with this comment?", isPresented: Binding(get: { reporting != nil }, set: { if !$0 { reporting = nil } }),
                            titleVisibility: .visible, presenting: reporting) { c in
            ForEach(Community.reportReasons, id: \.self) { r in
                Button(reportTitle(r)) { change { try await community.report(type: "comment", id: c.id, reason: r) } hide: { $0.id == c.id } }
            }
        }
    }

    private func row(_ c: Comment) -> some View {
        let handle = c.profiles?.handle ?? "driver"
        return HStack(alignment: .top, spacing: 11) {
            PersonAvatar(handle: handle, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    HandleMenu(handle: handle, user: c.author, changed: { Task { await load() } }) { Text(handle).font(.subheadline.weight(.semibold)) }
                    Text([c.profiles?.car, feedAge(c.createdAt)].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Text(verbatim: c.body).font(.subheadline)
            }
            Spacer(minLength: 0)
            Menu {
                if mine(c) || store.isMine(post) {
                    Button("Delete comment", systemImage: "trash", role: .destructive) {
                        change { try await community.deleteComment(c) } hide: { $0.id == c.id }
                    }
                }
                if !mine(c) {
                    Button("Report comment", systemImage: "flag") { reporting = c }
                    Button("Block \(handle)", systemImage: "hand.raised", role: .destructive) {
                        change { try await community.block(c.author) } hide: { $0.author == c.author }
                    }
                }
            } label: { Image(systemName: "ellipsis").font(.caption).foregroundStyle(.secondary).frame(width: 32, height: 32).contentShape(Rectangle()) }
            .accessibilityLabel("Options for \(handle)'s comment")
            .accessibilityIdentifier("commentOptions")
        }
    }

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 10) {
            TextField("Add a comment", text: $draft, axis: .vertical)
                .lineLimit(1...5).focused($typing).accessibilityIdentifier("commentField")
            Button("Send") { Task { await send() } }
                .fontWeight(.semibold)
                .disabled(sending || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(.horizontal, 16).padding(.vertical, 11)
        .background(Theme.panel, in: .rect(cornerRadius: 22))
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(.bar)
    }

    private func load() async {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "SWFeedDemo") { comments = FeedStore.demoComments; loaded = true; return }
        #endif
        do {
            comments = try await community.comments(postID: post.id)
            store.commentsChanged(post.id, count: comments.count)
            problem = nil
        } catch is CancellationError {
        } catch { problem = "Couldn't load the comments. Pull down to try again." }
        loaded = true
    }

    private func send() async {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !sending else { return }
        sending = true
        defer { sending = false }
        do {
            try await community.ensureSignedIn()
            guard community.profile != nil else { needsProfile = true; return }
            try await community.addComment(text, postID: post.id)
            draft = ""
            await load()
        } catch { problem = feedProblem(error) }
    }

    private func change(_ f: @escaping () async throws -> Void, hide: @escaping (Comment) -> Bool) {
        Task {
            do {
                try await f()
                comments.removeAll(where: hide)
                store.commentsChanged(post.id, count: comments.count)
                problem = nil
            } catch { problem = feedProblem(error) }
        }
    }
}

/// Pick or take a photo, say which car and road, post.
struct FeedPostSheet: View {
    var store: FeedStore = .shared
    var spotID: String?
    var fixedRoad: (id: String, name: String)?
    var placeName: String?
    var meetRef: String?
    var community: Community = .shared
    var posted: () -> Void = {}

    @Environment(\.dismiss) private var dismiss
    @State private var item: PhotosPickerItem?
    @State private var cameraOpen = false
    @State private var photo: PhotoPrep.FeedPhoto?
    @State private var preparing = false
    @State private var caption = ""
    @State private var car = HistoryStore.shared.vehicles.first { $0.id == HistoryStore.shared.defaultVehicleID }?.feedName ?? ""
    @State private var scene = FeedSwitch.on ? MyScenes.current.first : nil
    @State private var road: AreaRoad?
    @State private var posting = false
    @State private var problem: String?
    @State private var needsProfile = false
    @State private var askCheck = false
    @State private var result: FeedStore.PostResult?
    @AppStorage(PhotoCheckChoice.key) private var checkRaw = ""

    var body: some View {
        NavigationStack {
            FeedAgeGate { form }
            .appBackground()
            .navigationTitle("New post")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(posting)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(posting) }
                ToolbarItem(placement: .confirmationAction) {
                    if posting { ProgressView() } else {
                        Button("Post") { Task { await post() } }.disabled(photo == nil).accessibilityIdentifier("feedSend")
                    }
                }
            }
            .onChange(of: item) { _, new in
                guard let new else { return }
                Task {
                    if let d = try? await new.loadTransferable(type: Data.self), let img = UIImage(data: d) { await prepare(img) }
                    else { problem = "Couldn't open that photo. Try another one." }
                    item = nil
                }
            }
            .fullScreenCover(isPresented: $cameraOpen) { CameraPicker { img in Task { await prepare(img) } }.ignoresSafeArea() }
            .sheet(isPresented: $needsProfile) { ProfileSetupSheet(community: community) { Task { await post() } } }
            .alert("How should we check your photo?", isPresented: $askCheck) {
                Button("Use AI (seconds)") { checkRaw = PhotoCheckChoice.ai.rawValue; Task { await post() } }
                Button("A person (up to a day)") { checkRaw = PhotoCheckChoice.person.rawValue; Task { await post() } }
                Button("Cancel", role: .cancel) {}
            } message: { Text(PhotoCheckChoice.explanation) }
            .alert(result == .refused ? "This photo can't be posted" : "Your photo is being checked",
                   isPresented: Binding(get: { result != nil }, set: { if !$0 { result = nil; dismiss() } })) {
                Button("OK") {}
            } message: {
                Text(result == .refused ? "It breaks the community rules, so nobody else will see it. Think that's wrong? Write to support@curvecrew.com."
                     : "Others will see it once it passes. Until then it shows only to you.")
            }
        }
    }

    private var form: some View {
            Form {
                Section { photoArea }
                Section {
                    TextField("Caption", text: $caption, axis: .vertical).lineLimit(1...5).accessibilityIdentifier("feedCaption")
                    Picker(selection: $car) {
                        Text("None").tag("")
                        ForEach(cars, id: \.self) { Text($0).tag($0) }
                    } label: { Label("Car", systemImage: "car.side") }
                    if let name = fixedRoad?.name ?? placeName {
                        LabeledContent { Text(name) } label: { Label("Place", systemImage: "mappin.and.ellipse") }
                    } else {
                        NavigationLink { RoadPicker(selection: $road) } label: {
                            LabeledContent { Text(road?.name ?? "None") } label: { Label("Road", systemImage: "road.lanes.curved.right") }
                        }
                    }
                    if FeedSwitch.on {
                        Picker(selection: $scene) {
                            Text("None").tag(CarScene?.none)
                            ForEach(CarScene.allCases) { Text($0.title).tag(Optional($0)) }
                        } label: { Label("Scene", systemImage: "person.2") }
                    }
                } footer: {
                    Text("Everyone in the app can see your handle, photo and whatever you add here. Leave the road off if it's near home.")
                }
                if let photo {
                    Section {
                        Label("Location and camera details removed", systemImage: "checkmark")
                        Label(plateText(photo.plates), systemImage: photo.plates > 0 ? "checkmark" : "eye")
                        Picker(selection: $checkRaw) {
                            if checkRaw.isEmpty { Text("Choose when you post").tag("") }
                            Text("AI, in seconds").tag(PhotoCheckChoice.ai.rawValue)
                            Text("A person, up to a day").tag(PhotoCheckChoice.person.rawValue)
                        } label: { Label("Checked by", systemImage: "checkmark.shield") }
                    }
                    .font(.subheadline)
                }
                if let problem { Section { Text(problem).foregroundStyle(.orange) } }
            }
    }

    private var cars: [String] {
        var seen = Set<String>()
        return HistoryStore.shared.vehicles.map(\.feedName).filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    private func plateText(_ n: Int) -> String {
        switch n {
        case 0: "No plate found to blur. Check the photo yourself"
        case 1: "1 license plate blurred"
        default: "\(n) license plates blurred"
        }
    }

    @ViewBuilder private var photoArea: some View {
        if let photo {
            Image(uiImage: photo.preview).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: 340)
                .listRowInsets(EdgeInsets()).accessibilityLabel("Your photo")
        }
        if preparing { HStack { ProgressView(); Text("Blurring plates and removing the location").foregroundStyle(.secondary) } }
        PhotosPicker(selection: $item, matching: .images) {
            Label(photo == nil ? "Choose a photo" : "Choose another photo", systemImage: "photo.on.rectangle")
        }
        .disabled(preparing || posting)
        if UIImagePickerController.isSourceTypeAvailable(.camera) {
            Button { cameraOpen = true } label: { Label("Take a photo", systemImage: "camera") }.disabled(preparing || posting)
        }
    }

    private func prepare(_ image: UIImage) async {
        preparing = true
        problem = nil
        photo = await PhotoPrep.forFeed(image)
        if photo == nil { problem = "Couldn't prepare that photo. Try another one." }
        preparing = false
    }

    private func post() async {
        guard let photo, !posting else { return }
        guard let checkBy = PhotoCheckChoice(rawValue: checkRaw) else { askCheck = true; return }
        posting = true
        problem = nil
        do {
            try await community.ensureSignedIn()
            guard community.profile != nil else { posting = false; needsProfile = true; return }
            let r = try await store.post(photo, caption: caption, car: car, scene: scene, spotID: spotID,
                                         road: fixedRoad ?? road.map { (id: $0.id, name: $0.name) },
                                         meetName: meetRef == nil ? nil : placeName, checkBy: checkBy)
            posting = false
            posted()
            if r == .live { dismiss() } else { result = r }
        } catch {
            posting = false
            problem = feedProblem(error)
        }
    }
}

extension Vehicle {
    /// "2019 Honda Civic Type R", never the private nickname when there's a real name.
    var feedName: String { String((subtitle.isEmpty ? name : subtitle).prefix(60)) }
}

private struct RoadPicker: View {
    @Binding var selection: AreaRoad?
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    private var shown: [AreaRoad] {
        let all = BayAreaRoads.shared.roads.sorted { $0.name < $1.name }
        return search.isEmpty ? all : all.filter { $0.name.localizedCaseInsensitiveContains(search) || $0.region.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        List {
            Button("None") { selection = nil; dismiss() }
            ForEach(shown) { r in
                Button { selection = r; dismiss() } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(r.name).foregroundStyle(.primary)
                        Text(r.region).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .searchable(text: $search, prompt: "Road or area")
        .appBackground()
        .navigationTitle("Road")
        .navigationBarTitleDisplayMode(.inline)
    }
}
