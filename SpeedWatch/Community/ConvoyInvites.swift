import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI

/// A convoy's shareable link: https://curvecrew.com/join#CODE. It opens the app
/// for people who have it, and a page with the App Store button for people who
/// don't. The code sits after the #, so it never reaches the web server's logs.
enum ConvoyLink {
    static let hosts: Set<String> = ["curvecrew.com", "www.curvecrew.com"]

    static func url(code: String) -> URL { URL(string: "https://curvecrew.com/join#\(code)")! }

    /// The code in a tapped link: the web address, or speedwatch://join#CODE
    /// (the "Open in CurveCrew" button on the web page).
    static func code(from url: URL) -> String? {
        switch url.scheme?.lowercased() {
        case "https", "http":
            guard let h = url.host()?.lowercased(), hosts.contains(h), url.path().hasPrefix("/join") else { return nil }
        case "speedwatch":
            guard url.host()?.lowercased() == "join" else { return nil }
        default: return nil
        }
        return url.fragment().flatMap(clean)
    }

    /// The code in whatever someone typed or pasted: a code, a link, or the whole message.
    static func code(fromText text: String) -> String? {
        if let r = text.range(of: #"join#[A-Za-z0-9]+"#, options: .regularExpression) {
            return clean(String(text[r].dropFirst(5)))
        }
        return clean(text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private static func clean(_ s: String) -> String? {
        s.range(of: "^[A-Za-z0-9]{6,12}$", options: .regularExpression) != nil ? s.uppercased() : nil
    }

    /// "until 6:40 PM", or with the day when it isn't today.
    static func until(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        if calendar.isDate(date, inSameDayAs: now) { return "until \(time)" }
        return "until \(date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())), \(time)"
    }

    static func qr(code: String) -> UIImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(url(code: code).absoluteString.utf8)
        f.correctionLevel = "M"
        guard let out = f.outputImage?.transformed(by: .init(scaleX: 12, y: 12)),
              let cg = CIContext().createCGImage(out, from: out.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

/// How long a link works, counted from when it's picked.
enum ConvoyLinkLife: Int, CaseIterable, Identifiable {
    case hour = 1, fourHours = 4, halfDay = 12, day = 24, threeDays = 72, week = 168
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .hour: "1 hour"
        case .fourHours: "4 hours"
        case .halfDay: "12 hours"
        case .day: "1 day"
        case .threeDays: "3 days"
        case .week: "1 week"
        }
    }
}

/// What a link shows before you join. The server sends no places.
struct ConvoyInvite: Codable, Hashable {
    var name: String
    var leader: String
    var area: String?
    var askFirst: Bool
    var drivers: Int
    var expiresAt: Date
    enum CodingKeys: String, CodingKey {
        case name, leader, area, drivers, askFirst = "ask_first", expiresAt = "expires_at"
    }
}

/// A convoy on the public list.
struct PublicConvoy: Codable, Hashable, Identifiable {
    var id: UUID
    var name: String
    var leader: UUID
    var handle: String
    var car: String?
    var area: String?
    var drivers: Int
    var startedAt: Date
    var expiresAt: Date
    var waiting: Bool
    enum CodingKeys: String, CodingKey {
        case id, name, leader, handle, car, area, drivers, waiting, startedAt = "started_at", expiresAt = "expires_at"
    }
}

/// Someone waiting for the leader to let them in.
struct ConvoyRequest: Codable, Hashable, Identifiable {
    var userID: UUID
    var handle: String
    var car: String?
    var id: UUID { userID }
    enum CodingKeys: String, CodingKey { case handle, car, userID = "user_id" }
}

struct ConvoyMember: Codable, Hashable, Identifiable {
    var userID: UUID
    var profiles: Post.Author?
    var id: UUID { userID }
    enum CodingKeys: String, CodingKey { case profiles, userID = "user_id" }
}

/// What the server answers when you open a link or ask from the public list.
struct ConvoyEntry: Codable, Hashable {
    enum Status: String, Codable { case joined, waiting }
    var status: Status
    var convoy: Convoy?
    var id: UUID?
}

/// Where a join starts: a link, or a row on the public list.
enum ConvoyDoor: Hashable {
    case code(String)
    case listed(PublicConvoy)
}

// MARK: Joining

/// Opened by a link, a typed code or the public list. Nothing is shared until
/// you tap Join.
struct JoinConvoySheet: View {
    let door: ConvoyDoor
    @State private var convoy = ConvoySession.shared
    @State private var community = Community.shared
    @State private var invite: ConvoyInvite?
    @State private var loaded = false
    @State private var working = false
    @State private var waitingID: UUID?
    @State private var joined = false
    @State private var needsProfile = false
    @State private var confirmSwitch = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        if joined {
            ConvoyMapView { dismiss() }
        } else {
            NavigationStack {
                content
                    .appBackground()
                    .navigationTitle("Join convoy")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            }
            .task { await load() }
            // Only while this page is open: a "yes" hours later must not start sharing by itself.
            .task(id: waitingID) {
                while waitingID != nil, !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(5))
                    if !Task.isCancelled { await enter() }
                }
            }
            .sheet(isPresented: $needsProfile) { ProfileSetupSheet(community: community) { Task { await enter() } } }
        }
    }

    @ViewBuilder
    private var content: some View {
        if !loaded {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let invite {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(invite.name).font(.title2.weight(.bold))
                        Text("Led by @\(invite.leader)").foregroundStyle(.secondary)
                        Text(detail(invite)).font(.subheadline).foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                }
                if waitingID != nil {
                    Section {
                        HStack(spacing: 12) {
                            ProgressView()
                            Text("Waiting for @\(invite.leader) to let you in")
                        }
                        Button("Cancel request", role: .destructive) { Task { await cancel() } }
                    } footer: {
                        Text("Keep this page open. You join as soon as they say yes, and nobody sees where you are before then.")
                    }
                } else {
                    Section {
                        Button {
                            if replaces { confirmSwitch = true } else { Task { await enter() } }
                        } label: {
                            Text(asks ? "Ask to join" : "Join convoy").font(.headline).frame(maxWidth: .infinity, minHeight: 36)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(working)
                        .accessibilityIdentifier("joinConvoy")
                    } footer: {
                        Text("Everyone in the convoy sees your live position while you're in it, and you see theirs. Speeds are never shown. Leave any time to stop sharing.")
                    }
                }
                if let e = convoy.errorText { Text(e).foregroundStyle(.orange) }
            }
            .confirmationDialog(convoy.isLeader ? "This ends your own convoy for everyone in it." : "You'll leave the convoy you're in.",
                                isPresented: $confirmSwitch, titleVisibility: .visible) {
                Button(convoy.isLeader ? "End mine and join" : "Leave and join", role: .destructive) { Task { await enter() } }
            }
        } else {
            ContentUnavailableView {
                Label(convoy.unavailable ? "Not available yet" : convoy.errorText != nil ? "Couldn't open the invite" : "This invite doesn't work any more",
                      systemImage: "link")
            } description: {
                Text(convoy.unavailable ? "Convoy links switch on once the server update is in."
                     : convoy.errorText ?? "It expired, was turned off, or the convoy ended. Ask your friend for a new link.")
            } actions: {
                Button("Try again") { Task { loaded = false; await load() } }
            }
        }
    }

    private var asks: Bool { if case .listed = door { true } else { invite?.askFirst == true } }
    private var replaces: Bool {
        guard let v = convoy.convoy else { return false }
        if case .code(let c) = door { return v.code != c }
        return true
    }

    private func detail(_ i: ConvoyInvite) -> String {
        [i.area, "\(i.drivers) in it", "open \(ConvoyLink.until(i.expiresAt))"].compactMap { $0 }.joined(separator: " · ")
    }

    private func load() async {
        switch door {
        case .code(let c):
            if convoy.convoy?.code == c { joined = true; return }
            invite = await convoy.invite(code: c)
        case .listed(let p):
            invite = ConvoyInvite(name: p.name, leader: p.handle, area: p.area, askFirst: true, drivers: p.drivers, expiresAt: p.expiresAt)
            if p.waiting { waitingID = p.id }
        }
        loaded = true
    }

    private func enter() async {
        guard !working else { return }
        working = true
        defer { working = false }
        try? await community.ensureSignedIn()
        if community.profileChecked, community.profile == nil { needsProfile = true; return }
        guard let e = await convoy.enter(door) else {
            // Lost signal: keep waiting. The server saying no ends the wait.
            if !convoy.lostConnection { waitingID = nil }
            return
        }
        switch e.status {
        case .joined: waitingID = nil; joined = true
        case .waiting: waitingID = e.id
        }
    }

    private func cancel() async {
        guard let id = waitingID else { return }
        waitingID = nil
        await convoy.cancelRequest(id)
    }
}

// MARK: Starting

/// Name, link and who can join, before the convoy starts.
struct NewConvoySheet: View {
    var club: Club?
    var started: () -> Void
    @State private var convoy = ConvoySession.shared
    @State private var name = ""
    @State private var life = ConvoyLinkLife.halfDay
    @State private var isPublic = false
    @State private var askFirst = false
    @State private var area = ""
    @State private var working = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Name") { TextField("Convoy name", text: $name).accessibilityIdentifier("convoyName") }
                Section {
                    Picker("Invite link works for", selection: $life) {
                        ForEach(ConvoyLinkLife.allCases) { Text($0.title).tag($0) }
                    }
                } footer: {
                    Text("You can change this or turn the link off any time.")
                }
                ConvoyPrivacySection(isPublic: $isPublic, askFirst: $askFirst, area: $area)
                if convoy.unavailable { Text("Convoys switch on once the server update is in.").foregroundStyle(.secondary) }
                if let e = convoy.errorText { Text(e).foregroundStyle(.orange) }
            }
            .navigationTitle("Start a convoy")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Start") { Task { await start() } }
                        .disabled(working || name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear {
                if name.isEmpty { name = club?.name ?? "\(Community.shared.profile?.handle ?? "My")'s convoy" }
            }
        }
    }

    private func start() async {
        working = true
        defer { working = false }
        let title = String(name.trimmingCharacters(in: .whitespaces).prefix(40))
        await convoy.start(name: title, club: club, hours: life.rawValue, isPublic: isPublic, askFirst: askFirst, area: area)
        if convoy.convoy != nil { dismiss(); started() }
    }
}

/// Private or public, and whether the leader lets each person in.
struct ConvoyPrivacySection: View {
    @Binding var isPublic: Bool
    @Binding var askFirst: Bool
    @Binding var area: String

    var body: some View {
        Section {
            if !AgeCheck.shared.isMinor {   // under 18: by link or code only
                Picker("Who can join", selection: $isPublic) {
                    Text("Private").tag(false)
                    Text("Public").tag(true)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("convoyVisibility")
            }
            Toggle("Ask me before anyone uses the link", isOn: $askFirst)
            if isPublic {
                TextField("Rough area (optional), e.g. Los Gatos", text: $area)
                    .onChange(of: area) { _, a in if a.count > 60 { area = String(a.prefix(60)) } }
            }
        } header: {
            Text("Who can join")
        } footer: {
            Text(isPublic
                 ? "Any CurveCrew user can find this convoy and ask to join. You let in each person who asks from the list. The list shows its name, your handle and car, how many are in it and the area you type, never where anyone is."
                 : "Only people with your link or code can join. Friends in the convoy can pass the link on.")
        }
    }
}

// MARK: The link and its controls

/// Share, QR code, and for the leader: expiry, privacy, requests and people.
struct ConvoyInviteSheet: View {
    @State private var convoy = ConvoySession.shared
    @State private var members: [ConvoyMember] = []
    @State private var isPublic = false
    @State private var askFirst = false
    @State private var area = ""
    @State private var ready = false
    @State private var confirmNew = false
    @State private var removing: ConvoyMember?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if let v = convoy.convoy {
                    link(v)
                    if convoy.isLeader { leader(v) }
                    people
                }
                if let e = convoy.errorText { Text(e).foregroundStyle(.orange) }
            }
            .appBackground()
            .navigationTitle("Invite friends")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { close() } } }
        }
        .onAppear {
            guard !ready, let v = convoy.convoy else { return }
            isPublic = v.isPublic ?? false; askFirst = v.askFirst ?? false; area = v.area ?? ""
            ready = true
        }
        .onDisappear(perform: saveArea)
        .task { await convoy.loadWaiting(); members = await convoy.members() }
        .onChange(of: convoy.others.count) { Task { members = await convoy.members() } }
        .onChange(of: isPublic) { _, on in
            if convoy.convoy?.isPublic != on { Task { await save(["p_public": on, "p_area": area]) } }
        }
        .onChange(of: askFirst) { _, on in if convoy.convoy?.askFirst != on { Task { await save(["p_ask_first": on]) } } }
        .onChange(of: convoy.convoy == nil) { _, ended in if ended { dismiss() } }
    }

    @ViewBuilder
    private func link(_ v: Convoy) -> some View {
        Section {
            if v.linkWorks {
                if let qr = ConvoyLink.qr(code: v.code) {
                    Image(uiImage: qr)
                        .interpolation(.none).resizable().scaledToFit()
                        .frame(width: 170, height: 170)
                        .padding(10).background(.white, in: RoundedRectangle(cornerRadius: 12))
                        .frame(maxWidth: .infinity)
                        .accessibilityLabel("QR code for the invite link")
                }
                ShareLink(item: ConvoyLink.url(code: v.code), subject: Text("Join \(v.name)"),
                          message: Text("Join \(v.name) on CurveCrew. If the link doesn't open the app, type this code in Garage > Clubs: \(v.code)")) {
                    Label("Share invite link", systemImage: "square.and.arrow.up").font(.headline).frame(maxWidth: .infinity, minHeight: 36)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("shareConvoyLink")
                LabeledContent("Code", value: v.code)
                if let end = v.inviteExpiresAt { LabeledContent("Works", value: ConvoyLink.until(end)) }
            } else {
                Label("The invite link is off", systemImage: "link")
                Text(convoy.isLeader ? "Pick how long it should work to turn it back on." : "Only the leader can turn it back on.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        } footer: {
            if v.linkWorks { Text("Friends without CurveCrew get a page with the App Store button. After installing, they tap the link again.") }
        }
    }

    @ViewBuilder
    private func leader(_ v: Convoy) -> some View {
        if !convoy.waiting.isEmpty {
            Section("Waiting to join") {
                ForEach(convoy.waiting) { r in ConvoyRequestRow(request: r) }
            }
        }
        Section("Link") {
            Menu {
                ForEach(ConvoyLinkLife.allCases) { l in
                    Button(l.title) { Task { await save(["p_hours": l.rawValue]) } }
                }
            } label: {
                HStack {
                    Text(v.linkWorks ? "Change how long it works" : "Turn on for…")
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down").font(.footnote)
                }
            }
            .accessibilityIdentifier("convoyLinkLife")
            if v.linkWorks {
                Button("Make a new link") { confirmNew = true }
                    .confirmationDialog("The old link and code stop working. People already in the convoy stay.", isPresented: $confirmNew, titleVisibility: .visible) {
                        Button("Make a new link") { Task { await save(["p_new_link": true]) } }
                    }
                Button("Turn the link off", role: .destructive) { Task { await save(["p_hours": 0]) } }
            }
        }
        ConvoyPrivacySection(isPublic: $isPublic, askFirst: $askFirst, area: $area)
    }

    private var people: some View {
        Section("In the convoy (\(max(members.count, 1)))") {
            ForEach(members) { m in
                let me = m.userID.uuidString.lowercased() == Supabase.shared.session?.userID.lowercased()
                HStack {
                    HandleMenu(handle: m.profiles?.handle ?? "?", user: m.userID) { Text("@\(m.profiles?.handle ?? "?")" + (me ? " (you)" : "")) }
                    Spacer()
                    if m.userID == convoy.convoy?.leader {
                        Text("Leader").font(.caption).foregroundStyle(Theme.accent)
                    } else if convoy.isLeader, !me {
                        Button("Remove", role: .destructive) { removing = m }.font(.subheadline).buttonStyle(.borderless)
                    }
                }
                .reportOrBlock(handle: m.profiles?.handle ?? "", isMe: me) { members = await convoy.members() }
            }
        }
        .confirmationDialog("Remove @\(removing?.profiles?.handle ?? "")? They can't come back, and the invite link changes.",
                            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible,
                            presenting: removing) { m in
            Button("Remove", role: .destructive) { Task { await convoy.remove(m.userID); members = await convoy.members() } }
        }
    }

    /// Saves one control, and puts the switches back if the server said no.
    private func save(_ change: [String: Any]) async {
        await convoy.setInvite(change)
        guard let v = convoy.convoy else { return }
        isPublic = v.isPublic ?? false; askFirst = v.askFirst ?? false
    }

    private func saveArea() {
        let a = area.trimmingCharacters(in: .whitespaces)
        guard ready, convoy.isLeader, isPublic, a != convoy.convoy?.area ?? "" else { return }
        Task { await convoy.setInvite(["p_area": a]) }
    }

    private func close() { dismiss() }
}

/// "@alex wants to join" with big buttons, on the convoy map and the invite page.
struct ConvoyRequestRow: View {
    let request: ConvoyRequest

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                HandleMenu(handle: request.handle, user: request.userID) { Text("@\(request.handle)").font(.headline).lineLimit(1) }
                Text(request.car.flatMap { $0.isEmpty ? nil : $0 } ?? "Wants to join").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            Button("No") { Task { await ConvoySession.shared.answer(request.userID, yes: false) } }.buttonStyle(.bordered)
            Button("Let in") { Task { await ConvoySession.shared.answer(request.userID, yes: true) } }.buttonStyle(.borderedProminent)
        }
        .frame(minHeight: 44)
    }
}

// MARK: Public list

struct PublicConvoysView: View {
    @State private var convoy = ConvoySession.shared
    @State private var list: [PublicConvoy] = []
    @State private var loaded = false
    @State private var picked: PublicConvoy?
    @State private var message: String?

    var body: some View {
        List {
            if loaded, list.isEmpty {
                Text(convoy.unavailable ? "Public convoys switch on once the server update is in."
                     : convoy.errorText ?? "No public convoys right now. Start one and set it to Public.")
                    .foregroundStyle(.secondary)
            }
            ForEach(list) { c in
                Button { picked = c } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(c.name).font(.headline).foregroundStyle(.primary)
                            Text(["@\(c.handle)", c.car, c.area].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(.secondary)
                            Text("\(c.drivers) in it · open \(ConvoyLink.until(c.expiresAt))").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(c.waiting ? "Waiting" : "Ask to join").font(.subheadline)
                    }
                }
                .contextMenu {
                    Button("Report", systemImage: "flag") { Task { await report(c) } }
                    Button("Block @\(c.handle)", systemImage: "hand.raised", role: .destructive) { Task { await block(c) } }
                }
            }
        }
        .overlay { if !loaded { ProgressView() } }
        .appBackground()
        .navigationTitle("Public convoys")
        .safeAreaInset(edge: .bottom) {
            if !list.isEmpty {
                Text("The leader lets each person in. Touch and hold a convoy to report it.")
                    .font(.footnote).foregroundStyle(.secondary).padding(10)
            }
        }
        .task { await load() }
        .refreshable { await load() }
        .sheet(item: $picked, onDismiss: { Task { await load() } }) { JoinConvoySheet(door: .listed($0)) }
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) { Button("OK", role: .cancel) {} }
    }

    private func load() async { list = await convoy.publicList(); loaded = true }

    private func report(_ c: PublicConvoy) async {
        do {
            try await Community.shared.report(type: "convoy", id: c.id, reason: "other")
            message = "Thanks. Reported."
        } catch { message = "Couldn't send the report. Try again." }
    }

    private func block(_ c: PublicConvoy) async {
        do { try await Community.shared.block(c.leader); await load() } catch { message = "Couldn't block them. Try again." }
    }
}
