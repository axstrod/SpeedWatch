import SwiftUI

/// The picture someone picked, or the first letter of their handle.
struct PersonAvatar: View {
    let handle: String
    var key: String?
    var size: CGFloat = 40

    var body: some View {
        if let key {
            FeedImage(key: key, ratio: 1).frame(width: size, height: size).clipShape(.circle).accessibilityHidden(true)
        } else {
            FeedAvatar(handle: handle, size: size)
        }
    }
}

/// A handle you can tap anywhere in the app: profile, add friend, message,
/// convoy, report, block.
struct HandleMenu<Name: View>: View {
    let handle: String
    var user: UUID?
    var changed: () -> Void = {}
    @ViewBuilder var name: () -> Name

    private enum Page: Identifiable {
        case profile, chat(UUID), convoy(UUID)
        var id: String { switch self { case .profile: "profile"; case .chat: "chat"; case .convoy: "convoy" } }
    }
    @State private var people = PeopleStore.shared
    @State private var convoy = ConvoySession.shared
    @State private var page: Page?
    @State private var notice: String?
    @State private var reporting = false
    @State private var blocking = false
    @State private var needsProfile = false

    private var isMe: Bool { people.isMe(user) || (handle == people.community.profile?.handle) }
    private var state: FriendState { people.friend(handle)?.state ?? .none }

    var body: some View {
        Menu {
            Button(isMe ? "My profile" : "View profile", systemImage: "person.crop.circle") { page = .profile }
            if !isMe && !AgeCheck.shared.isUnder13 {
                switch state {
                case .friends: Label("Friends", systemImage: "checkmark")
                case .asked: Label("Friend request sent", systemImage: "hourglass")
                case .askedYou: Button("Accept friend request", systemImage: "person.badge.plus") { act(add) }
                default: Button("Add friend", systemImage: "person.badge.plus") { act(add) }
                }
                Button("Message", systemImage: "bubble.left") { act { id in needFriend { page = .chat(id) } } }
                Button(convoy.convoy == nil ? "Start a convoy together" : "Invite to my convoy", systemImage: "car.2") {
                    act { id in
                        if convoy.convoy == nil { needFriend { page = .convoy(id) } } else {
                            try await friendsOnly { try await people.inviteToConvoy(id); notice = "Invite sent to @\(handle)." }
                        }
                    }
                }
                Divider()
                Button("Report \(handle)", systemImage: "flag") { reporting = true }
                Button("Block \(handle)", systemImage: "hand.raised", role: .destructive) { blocking = true }
            }
        } label: { name().contentShape(Rectangle()) }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .accessibilityIdentifier("handle-\(handle)")
        .accessibilityHint("Profile, friends, messages and convoys")
        .sheet(item: $page) { p in
            switch p {
            case .profile: NavigationStack { PersonProfile(user: user, handle: handle).doneButton { page = nil } }
            case .chat(let id): NavigationStack { ChatView(chat: .person(id, handle)).doneButton { page = nil } }
            case .convoy(let id):
                NewConvoySheet {
                    Task {
                        do { try await people.inviteToConvoy(id); try? await Task.sleep(for: .seconds(0.7)); notice = "Your convoy is running, and @\(handle) has the invite in their messages. Open it in Garage › Clubs." }
                        catch { notice = feedProblem(error) }
                    }
                }
            }
        }
        .sheet(isPresented: $needsProfile) { ProfileSetupSheet(community: people.community) {} }
        .alert(notice ?? "", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) { Button("OK", role: .cancel) {} }
        .confirmationDialog("What's wrong with this profile?", isPresented: $reporting, titleVisibility: .visible) {
            ForEach(Community.reportReasons, id: \.self) { r in
                Button(reportTitle(r)) { act { id in try await people.community.report(type: "profile", id: id, reason: r); notice = "Thanks. We'll look at it within 24 hours." } }
            }
        } message: { Text("We don't tell \(handle) who reported them.") }
        .confirmationDialog("Block \(handle)?", isPresented: $blocking, titleVisibility: .visible) {
            Button("Block", role: .destructive) { act { id in try await people.block(id); changed() } }
        } message: { Text("You won't see each other's profile, photos, roads or messages, and you stop being friends.") }
    }

    private func add(_ id: UUID) async throws {
        switch try await people.ask(id) {
        case .friends: notice = "You and @\(handle) are friends."
        default: notice = "Friend request sent to @\(handle)."
        }
    }

    private func needFriend(_ f: () -> Void) {
        if state == .friends { f() } else { notice = "Only friends can message each other. Add @\(handle) as a friend first." }
    }

    private func friendsOnly(_ f: () async throws -> Void) async throws {
        if state == .friends { try await f() } else { needFriend {} }
    }

    /// Finds the account behind the handle, makes sure you have a handle too, then acts.
    private func act(_ f: @escaping (UUID) async throws -> Void) {
        Task {
            do {
                if PeopleStore.isDemo { try await f(people.friend(handle)?.id ?? UUID()); return }
                try await people.community.ensureSignedIn()
                guard people.community.profile != nil else { needsProfile = true; return }
                if !people.loaded { try? await people.load() }
                var id = user
                if id == nil { id = try await people.community.userID(handle: handle) }
                guard let id else { notice = "This profile isn't there anymore."; return }
                try await f(id)
            } catch { notice = feedProblem(error) }
        }
    }
}

extension View {
    func doneButton(_ close: @escaping () -> Void) -> some View {
        toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done", action: close).accessibilityIdentifier("sheetDone") } }
    }
}

/// Handle, car and picture in one tappable row.
struct PersonRow: View {
    let person: Person
    var body: some View {
        HandleMenu(handle: person.handle, user: person.id) {
            HStack(spacing: 11) {
                PersonAvatar(handle: person.handle, key: person.avatar)
                VStack(alignment: .leading, spacing: 1) {
                    Text(person.handle).font(.subheadline.weight(.semibold))
                    if let c = person.car, !c.isEmpty { Text(c).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                }
            }
        }
    }
}

// MARK: - Profile

struct PersonProfile: View {
    var user: UUID?
    let handle: String
    private enum Tab: String { case photos, roads }
    @State private var people = PeopleStore.shared
    @State private var page: PersonPage?
    @State private var loaded = false
    @State private var problem: String?
    @State private var tab: Tab = FeedSwitch.on ? .photos : .roads
    @State private var editing = false
    @State private var busy = false
    @State private var chatting = false
    @State private var unfriending = false
    @State private var sharing = false
    @State private var needsProfile = false

    var body: some View {
        FeedAgeGate {
            ScrollView {
                if let p = page { content(p) }
                else if !loaded { ProgressView().padding(60) }
                else {
                    ContentUnavailableView("This profile isn't available", systemImage: "person.slash",
                                           description: Text(problem ?? "It was deleted, or it can't be shown to you."))
                }
            }
            .refreshable { await load() }
            .task { if !loaded { await load() } }
        }
        .appBackground()
        .navigationTitle(handle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let p = page, p.state != .me, p.state != .blocked {
                ToolbarItem(placement: .topBarTrailing) {
                    HandleMenu(handle: p.handle, user: p.id, changed: { Task { await load() } }) { Image(systemName: "ellipsis.circle") }
                }
            }
        }
        .sheet(isPresented: $editing, onDismiss: { Task { await load() } }) { if let page { EditProfileSheet(page: page) } }
        .sheet(isPresented: $sharing, onDismiss: { Task { await load() } }) { PickDriveSheet() }
        .sheet(isPresented: $needsProfile) { ProfileSetupSheet(community: people.community) { Task { await load() } } }
        .navigationDestination(isPresented: $chatting) { if let page { ChatView(chat: .person(page.id, page.handle)) } }
    }

    @ViewBuilder private func content(_ p: PersonPage) -> some View {
        VStack(spacing: 16) {
            HStack(spacing: 16) {
                PersonAvatar(handle: p.handle, key: p.avatar, size: 78)
                HStack {
                    if FeedSwitch.on { count(p.photos, "photos") }
                    count(p.roads, "roads"); count(p.friends, "friends")
                }
            }
            VStack(alignment: .leading, spacing: 3) {
                if let c = p.car, !c.isEmpty { Label(c, systemImage: "car.side").font(.subheadline.weight(.semibold)) }
                if let b = p.bio { Text(verbatim: b).font(.subheadline) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            buttons(p)
            if let problem { Text(problem).font(.footnote).foregroundStyle(.orange) }
        }
        .padding(.horizontal, 16).padding(.top, 12)

        if p.state != .blocked {
            if let m = p.meets, !m.isEmpty { meets(m) }
            if FeedSwitch.on {
                Picker("Show", selection: $tab) {
                    Text("Photos").tag(Tab.photos)
                    Text("Roads").tag(Tab.roads)
                }
                .pickerStyle(.segmented).padding(16)
                .accessibilityIdentifier("profileTabs")
            } else {
                Text("Roads").font(.headline).frame(maxWidth: .infinity, alignment: .leading).padding(16)
            }
            switch tab {
            case .photos: PersonPhotos(author: p.id, handle: p.handle)
            case .roads:
                if p.state == .me {
                    Button { sharing = true } label: { Label("Post a drive", systemImage: "plus") }
                        .buttonStyle(.bordered).padding(.bottom, 8).accessibilityIdentifier("postDrive")
                }
                PostedDriveList(author: p.id)
            }
        }
    }

    private func count(_ n: Int?, _ what: String) -> some View {
        VStack(spacing: 1) {
            Text("\(n ?? 0)").font(Theme.instrument(20, weight: .bold))
            Text(what).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity).accessibilityElement(children: .combine)
    }

    @ViewBuilder private func buttons(_ p: PersonPage) -> some View {
        HStack(spacing: 10) {
            switch p.state {
            case .me:
                big("Edit profile", "pencil", prominent: false) { editing = true }
            case .blocked:
                big("Unblock", "hand.raised.slash", prominent: false) { act { try await people.unblock(p.id) } }
            case .friends:
                big("Message", "bubble.left.fill", prominent: true) { chatting = true }
                big("Friends", "checkmark", prominent: false) { unfriending = true }
            case .asked:
                big("Request sent", "hourglass", prominent: false) { unfriending = true }
            case .askedYou:
                big("Accept", "person.badge.plus", prominent: true) { act { _ = try await people.ask(p.id) } }
                big("No thanks", "xmark", prominent: false) { act { try await people.answer(p.id, yes: false) } }
            case .none:
                if p.canAsk == false {
                    Text("\(p.handle) isn't taking friend requests from people they don't know.").font(.footnote).foregroundStyle(.secondary)
                } else {
                    big("Add friend", "person.badge.plus", prominent: true) { act { _ = try await people.ask(p.id) } }
                }
            }
        }
        .disabled(busy)
        .confirmationDialog(p.state == .friends ? "Stop being friends with \(p.handle)?" : "Take back your friend request?",
                            isPresented: $unfriending, titleVisibility: .visible) {
            Button(p.state == .friends ? "Remove friend" : "Take it back", role: .destructive) { act { try await people.remove(p.id) } }
        }
    }

    private func big(_ t: String, _ icon: String, prominent: Bool, _ f: @escaping () -> Void) -> some View {
        Button(action: f) { Label(t, systemImage: icon).font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 34) }
            .buttonStyle(.bordered)
            .tint(prominent ? Theme.accent : .gray)
            .foregroundStyle(prominent ? Theme.accent : .primary)
    }

    private func meets(_ list: [PersonPage.Meet]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(list) { m in
                NavigationLink { EventLoader(id: m.id) } label: {
                    HStack {
                        Image(systemName: "calendar").foregroundStyle(Theme.accent)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(m.title).font(.subheadline.weight(.semibold))
                            Text("\(m.startsAt.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute())) · \(m.place)")
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(12).background(Theme.panel, in: .rect(cornerRadius: 12))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16).padding(.top, 14)
    }

    private func load() async {
        do {
            if !PeopleStore.isDemo {
                try await people.community.ensureSignedIn()
                if user == nil, handle.isEmpty { needsProfile = true }
            }
            page = try await people.page(id: user, handle: handle)
            problem = nil
        } catch is CancellationError { return } catch { problem = feedProblem(error) }
        loaded = true
    }

    private func act(_ f: @escaping () async throws -> Void) {
        Task {
            busy = true; defer { busy = false }
            do {
                if !PeopleStore.isDemo {
                    try await people.community.ensureSignedIn()
                    guard people.community.profile != nil else { needsProfile = true; return }
                }
                try await f()
                await load()
            } catch { problem = feedProblem(error) }
        }
    }
}

/// Opens a posted meet from anywhere, loading the list first if needed.
struct EventLoader: View {
    let id: UUID
    var body: some View {
        EventDetailView(eventID: id, model: .shared)
            .task { if !MeetsModel.shared.events.contains(where: { $0.id == id }) { await MeetsModel.shared.loadEvents() } }
    }
}

struct EditProfileSheet: View {
    let page: PersonPage
    @State private var people = PeopleStore.shared
    @State private var bio = ""
    @State private var from: RequestsFrom = .everyone
    @State private var photo: UUID?
    @State private var noPhoto = false
    @State private var photos: FeedStore
    @State private var saving = false
    @State private var problem: String?
    @Environment(\.dismiss) private var dismiss

    init(page: PersonPage) {
        self.page = page
        _photos = State(initialValue: FeedStore(author: page.id))
    }

    private var mine: [FeedPost] { photos.posts.filter { $0.status == "visible" } }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("About you and your car", text: $bio, axis: .vertical).lineLimit(2...4)
                        .onChange(of: bio) { _, b in if b.count > 160 { bio = String(b.prefix(160)) } }
                        .accessibilityIdentifier("editBio")
                } header: { Text("Bio") } footer: { Text("Everyone in the app can see your profile. Leave out your address, phone number and plate.") }
                Section {
                    if mine.isEmpty {
                        Text(FeedSwitch.on ? "Post a photo to the feed first, then pick it here."
                             : "Post a photo on a road's page or a photo spot first, then pick it here.").foregroundStyle(.secondary)
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(mine) { p in
                                    Button { photo = p.id; noPhoto = false } label: {
                                        FeedImage(key: p.thumbKey ?? p.photoKey, ratio: 1).frame(width: 68, height: 68).clipShape(.circle)
                                            .overlay { Circle().stroke(photo == p.id ? Theme.accent : .clear, lineWidth: 3) }
                                    }
                                    .buttonStyle(.plain).accessibilityLabel("Use this photo").accessibilityAddTraits(photo == p.id ? .isSelected : [])
                                }
                            }
                            .padding(.vertical, 4)
                        }
                        if page.avatar != nil { Toggle("No profile picture", isOn: $noPhoto) }
                    }
                } header: { Text("Profile picture") }
                Section {
                    Picker("Friend requests from", selection: $from) {
                        ForEach(RequestsFrom.choices(minor: AgeCheck.shared.isMinor)) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.navigationLink)
                } footer: {
                    Text(AgeCheck.shared.isMinor
                         ? "Under 18, only people in a club or convoy with you can ask, and search doesn't show you. You can ask anyone."
                         : "Only friends can message you.")
                }
                if let problem { Text(problem).foregroundStyle(.orange) }
            }
            .navigationTitle("Edit profile").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { Task { await save() } }.disabled(saving) }
            }
            .onAppear {
                bio = page.bio ?? ""
                from = page.requestsFrom.flatMap(RequestsFrom.init(rawValue:)) ?? .everyone
                if AgeCheck.shared.isMinor && from == .everyone { from = .known }
            }
            .task { if photos.posts.isEmpty { await photos.reload() } }
        }
    }

    private func save() async {
        saving = true; defer { saving = false }
        do { try await people.save(bio: bio, avatar: noPhoto ? nil : photo, noAvatar: noPhoto, requestsFrom: from); dismiss() }
        catch { problem = feedProblem(error) }
    }
}

// MARK: - Friends and messages

struct PeopleScreen: View {
    @State private var people = PeopleStore.shared
    @State private var convoy = ConvoySession.shared
    @State private var search = ""
    @State private var found: [Person] = []
    @State private var problem: String?
    @State private var needsProfile = false

    private var asked: [Person] { people.friends.filter { $0.state == .askedYou } }
    private var friends: [Person] { people.friends.filter { $0.state == .friends } }
    private var sent: [Person] { people.friends.filter { $0.state == .asked } }

    var body: some View {
        FeedAgeGate { list }
            .appBackground()
            .navigationTitle("Friends and messages")
            .navigationBarTitleDisplayMode(.inline)
    }

    private var list: some View {
        List {
            if search.trimmingCharacters(in: .whitespaces).count >= 2 {
                Section("People") {
                    ForEach(found) { PersonRow(person: $0) }
                    if found.isEmpty { Text("No handle starts with that.").foregroundStyle(.secondary) }
                }
            } else {
                if let problem { Text(problem).foregroundStyle(.orange) }
                if !asked.isEmpty {
                    Section("Want to be friends") {
                        ForEach(asked) { p in
                            HStack {
                                PersonRow(person: p)
                                Spacer(minLength: 4)
                                Button("No") { answer(p, false) }.buttonStyle(.bordered)
                                Button("Accept") { answer(p, true) }.buttonStyle(.borderedProminent)
                                    .accessibilityIdentifier("accept-\(p.handle)")
                            }
                        }
                    }
                }
                Section("Messages") {
                    if let v = convoy.convoy {
                        NavigationLink { ChatView(chat: .convoy(v.id, v.name)) } label: {
                            Label("\(v.name) (convoy)", systemImage: "car.2.fill")
                        }
                    }
                    if people.inbox.isEmpty && convoy.convoy == nil {
                        Text("No messages yet. Tap a friend's handle and pick Message.").foregroundStyle(.secondary)
                    }
                    ForEach(people.inbox) { r in
                        NavigationLink { ChatView(chat: .person(r.id, r.handle)) } label: { InboxRowView(row: r) }
                            .accessibilityIdentifier("chat-\(r.handle)")
                    }
                }
                Section("Friends (\(friends.count))") {
                    if friends.isEmpty { Text("Search for a handle above, or tap any handle in the app.").foregroundStyle(.secondary) }
                    ForEach(friends) { PersonRow(person: $0) }
                }
                if !sent.isEmpty { Section("Waiting for an answer") { ForEach(sent) { PersonRow(person: $0) } } }
            }
        }
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Find a handle")
        .textInputAutocapitalization(.never).autocorrectionDisabled()
        .task(id: search) {
            guard search.trimmingCharacters(in: .whitespaces).count >= 2 else { found = []; return }
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            found = (try? await people.find(search)) ?? []
        }
        .refreshable { await load() }
        // onAppear, not task: coming back from a chat clears its unread count.
        .onAppear { Task { await load() } }
        .sheet(isPresented: $needsProfile) { ProfileSetupSheet(community: people.community) { Task { await load() } } }
    }

    private func load() async {
        do {
            if !PeopleStore.isDemo {
                try await people.community.ensureSignedIn()
                guard people.community.profile != nil else { needsProfile = true; return }
            }
            try await people.load(); problem = nil
        }
        catch is CancellationError {} catch { problem = feedProblem(error) }
    }

    private func answer(_ p: Person, _ yes: Bool) {
        Task { do { try await people.answer(p.id, yes: yes) } catch { problem = feedProblem(error) } }
    }
}

struct InboxRowView: View {
    let row: InboxRow
    var body: some View {
        HStack(spacing: 11) {
            PersonAvatar(handle: row.handle, key: row.avatar)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(row.handle).font(.subheadline.weight(.semibold))
                    Spacer()
                    Text(feedAge(row.createdAt)).font(.caption).foregroundStyle(.secondary)
                }
                Text(verbatim: (row.mine ? "You: " : "") + row.body).font(.subheadline)
                    .foregroundStyle(row.unread > 0 ? .primary : .secondary).fontWeight(row.unread > 0 ? .semibold : .regular).lineLimit(1)
            }
            if row.unread > 0 {
                Text("\(row.unread)").font(.caption2.weight(.bold)).foregroundStyle(.white)
                    .padding(.horizontal, 7).padding(.vertical, 3).background(.red, in: .capsule).accessibilityLabel("\(row.unread) unread")
            }
        }
    }
}

/// Who liked a photo, a meet or a road.
struct LikersView: View {
    let ref: String
    @State private var list: [Person] = []
    @State private var loaded = false

    var body: some View {
        List(list) { PersonRow(person: $0) }
            .overlay {
                if !loaded { ProgressView() } else if list.isEmpty { Text("Nobody yet").foregroundStyle(.secondary) }
            }
            .appBackground()
            .navigationTitle("Likes").navigationBarTitleDisplayMode(.inline)
            .task {
                #if DEBUG
                if PeopleStore.isDemo { list = PeopleStore.demoFriends; loaded = true; return }
                #endif
                list = (try? await PeopleStore.shared.get("likers", ["p_ref": ref])) ?? []
                loaded = true
            }
    }
}

/// Friends and messages, from every page of the Social tab.
struct PeopleButton: View {
    @State private var people = PeopleStore.shared
    var body: some View {
        if !AgeCheck.shared.isUnder13 {
            NavigationLink { PeopleScreen() } label: {
                Image(systemName: "bubble.left.and.bubble.right")
                    .overlay(alignment: .topTrailing) {
                        if people.badge > 0 { Circle().fill(.red).frame(width: 9, height: 9).offset(x: 4, y: -3) }
                    }
            }
            .accessibilityLabel(people.badge > 0 ? "Friends and messages, \(people.badge) new" : "Friends and messages")
            .accessibilityIdentifier("peopleButton")
        }
    }
}
