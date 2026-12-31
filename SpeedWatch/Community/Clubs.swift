import CoreLocation
import Foundation
import MapKit
import Observation
import SwiftUI

struct Club: Codable, Identifiable, Hashable {
    var id: UUID
    var name: String
    var description: String?
    var owner: UUID
    var inviteCode: String
    var createdAt: Date
    enum CodingKeys: String, CodingKey {
        case id, name, description, owner, inviteCode = "invite_code", createdAt = "created_at"
    }
}

struct ClubMember: Codable, Hashable, Identifiable {
    var userID: UUID
    var role: String
    var profiles: Post.Author?
    var id: UUID { userID }
    enum CodingKeys: String, CodingKey { case role, profiles, userID = "user_id" }
}

/// A route shared in a club: the same waypoints a saved route has.
struct ClubRoute: Codable, Hashable, Identifiable {
    struct Payload: Codable, Hashable {
        var kind: SavedRoute.Kind
        var waypoints: [Waypoint]
        var roadIDs: [String]
        var targetMinutes: Int
    }
    var id: UUID
    var clubID: UUID
    var createdBy: UUID
    var name: String
    var blurb: String?
    var route: Payload
    var createdAt: Date
    var profiles: Post.Author?
    enum CodingKeys: String, CodingKey {
        case id, name, blurb, route, profiles, clubID = "club_id", createdBy = "created_by", createdAt = "created_at"
    }

    var asSavedRoute: SavedRoute {
        SavedRoute(name: name, blurb: blurb ?? "", kind: route.kind, waypoints: route.waypoints,
                   roadIDs: route.roadIDs, targetMinutes: route.targetMinutes)
    }
}

struct Convoy: Codable, Hashable, Identifiable {
    var id: UUID
    var name: String
    var leader: UUID
    var code: String
    var startedAt: Date
    // From migration 0023; nil on a server without it.
    var inviteExpiresAt: Date?
    var isPublic: Bool?
    var askFirst: Bool?
    var area: String?
    enum CodingKeys: String, CodingKey {
        case id, name, leader, code, area, startedAt = "started_at", inviteExpiresAt = "invite_expires_at"
        case isPublic = "is_public", askFirst = "ask_first"
    }

    /// Whether the link and code still let people in.
    var linkWorks: Bool { (inviteExpiresAt ?? startedAt.addingTimeInterval(12 * 3600)) > Date() }
}

struct ConvoyPosition: Codable, Hashable, Identifiable {
    var userID: UUID
    var lat: Double
    var lng: Double
    var heading: Double?
    var updatedAt: Date
    var profiles: Post.Author?
    var id: UUID { userID }
    var coordinate: CLLocationCoordinate2D { .init(latitude: lat, longitude: lng) }
    enum CodingKeys: String, CodingKey {
        case lat, lng, heading, profiles, userID = "user_id", updatedAt = "updated_at"
    }
}

/// Clubs: invite-only groups with private routes. Server tables come from
/// migration 0008; until it's run, the screens say so instead of failing.
@MainActor
@Observable
final class ClubStore {
    static let shared = ClubStore()
    private(set) var clubs: [Club] = []
    private(set) var unavailable = false
    private(set) var errorText: String?
    var community: Community { .shared }
    var api: Supabase { .shared }

    private func run<T>(_ body: () async throws -> T) async -> T? {
        do {
            try await community.ensureSignedIn()
            let v = try await body()
            unavailable = false; errorText = nil
            return v
        } catch SupabaseError.http(let code, let msg) {
            if code == 404 { unavailable = true } else { errorText = msg.isEmpty ? "Server error \(code)" : msg }
        } catch {
            errorText = error.localizedDescription
        }
        return nil
    }

    func load() async {
        try? await community.ensureSignedIn()
        guard let me = api.session?.userID else { return }
        if let data = await run({ try await self.api.rest("club_members?select=clubs(*)&user_id=eq.\(me)") }) {
            struct Row: Codable { var clubs: Club? }
            clubs = ((try? Community.decoder.decode([Row].self, from: data)) ?? []).compactMap(\.clubs).sorted { $0.name < $1.name }
        }
    }

    func create(name: String, description: String) async -> Club? {
        let body: [String: Any] = ["p_name": name, "p_description": description]
        guard let data = await run({ try await self.api.rest("rpc/create_club", method: "POST", json: body) }),
              let c = try? Community.decoder.decode(Club.self, from: data) else { return nil }
        await load()
        return c
    }

    func join(code: String) async -> Club? {
        guard let data = await run({ try await self.api.rest("rpc/join_club", method: "POST", json: ["p_code": code]) }),
              let c = try? Community.decoder.decode(Club.self, from: data) else { return nil }
        await load()
        return c
    }

    func leave(_ c: Club) async {
        guard let me = api.session?.userID else { return }
        _ = await run { try await self.api.rest("club_members?club_id=eq.\(c.id)&user_id=eq.\(me)", method: "DELETE") }
        await load()
    }

    func members(_ c: Club) async -> [ClubMember] {
        guard let data = await run({ try await self.api.rest("club_members?select=user_id,role,profiles(handle,car)&club_id=eq.\(c.id)") }) else { return [] }
        return (try? Community.decoder.decode([ClubMember].self, from: data)) ?? []
    }

    func routes(_ c: Club) async -> [ClubRoute] {
        guard let data = await run({ try await self.api.rest("club_routes?select=*,profiles(handle,car)&club_id=eq.\(c.id)&order=created_at.desc") }) else { return [] }
        return (try? Community.decoder.decode([ClubRoute].self, from: data)) ?? []
    }

    func share(_ r: SavedRoute, in c: Club) async -> Bool {
        let payload = ClubRoute.Payload(kind: r.kind, waypoints: r.waypoints, roadIDs: r.roadIDs, targetMinutes: r.targetMinutes)
        guard let pd = try? JSONEncoder().encode(payload), let pj = try? JSONSerialization.jsonObject(with: pd) else { return false }
        let row: [String: Any] = ["club_id": c.id.uuidString, "name": r.name, "blurb": r.blurb, "route": pj]
        return await run({ try await self.api.rest("club_routes", method: "POST", json: row) }) != nil
    }

    func delete(_ r: ClubRoute) async {
        _ = await run { try await self.api.rest("club_routes?id=eq.\(r.id)", method: "DELETE") }
    }
}

/// Convoy mode: a live group drive. Every 4 seconds your position goes up and
/// everyone else's comes down. Shared only with this convoy, only while it
/// runs; leaving (or the leader ending it) deletes the positions.
@MainActor
@Observable
final class ConvoySession {
    static let shared = ConvoySession()
    private(set) var convoy: Convoy?
    private(set) var others: [ConvoyPosition] = []
    private(set) var errorText: String?
    private(set) var unavailable = false
    /// The last call never reached the server (as opposed to the server saying no).
    private(set) var lostConnection = false
    /// People waiting for the leader to let them in. Empty for everyone else.
    private(set) var waiting: [ConvoyRequest] = []
    @ObservationIgnored private var announced: Set<UUID> = []
    @ObservationIgnored private var ticks = 0
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var startedTrip = false
    @ObservationIgnored private var lastSent: CLLocation?
    @ObservationIgnored private var lastSentAt = Date.distantPast
    @ObservationIgnored private var ticking = false
    @ObservationIgnored private var monitor = ConvoyMonitor()
    /// Everyone else's place in the convoy, front first.
    private(set) var gaps: [ConvoyGap] = []
    /// The latest heads-up ("Alex dropped back..."), cleared after 15 seconds.
    private(set) var notice: String?
    @ObservationIgnored private var noticeAt = Date.distantPast
    // The convoy's group chat (0025).
    private(set) var unreadChat = false
    @ObservationIgnored private var chatOpen = false
    @ObservationIgnored private var chatSeen: Date?
    var api: Supabase { .shared }
    #if DEBUG
    @ObservationIgnored private var isDemo = false
    #endif
    var isLeader: Bool {
        #if DEBUG
        if isDemo { return true }
        #endif
        return convoy.map { $0.leader.uuidString.lowercased() == api.session?.userID.lowercased() } ?? false
    }

    private func call(_ path: String, _ body: [String: Any]) async -> Data? {
        lostConnection = false
        do {
            try await Community.shared.ensureSignedIn()
            let d = try await api.rest(path, method: "POST", json: body)
            errorText = nil; unavailable = false
            return d
        } catch SupabaseError.http(let code, let msg) {
            if code == 404 { unavailable = true } else { errorText = msg.isEmpty ? "Server error \(code)" : msg.prefix(1).uppercased() + msg.dropFirst() }
        } catch {
            lostConnection = true
            errorText = error.localizedDescription
        }
        return nil
    }

    func start(name: String, club: Club?, hours: Int, isPublic: Bool, askFirst: Bool, area: String) async {
        var body: [String: Any] = ["p_name": name]
        if let club { body["p_club"] = club.id.uuidString }
        guard let d = await call("rpc/start_convoy", body), let v = try? Community.decoder.decode(Convoy.self, from: d) else { return }
        begin(v)
        let isPublic = isPublic && !AgeCheck.shared.isMinor   // the age may only be known since start_convoy asked
        await setInvite(["p_hours": hours, "p_public": isPublic, "p_ask_first": askFirst, "p_area": isPublic ? area : ""])
        if let e = errorText { notice = "It started as private, link on for 12 hours: \(e)"; noticeAt = Date() }
    }

    /// What a link leads to, before joining. Nil with no error means it no longer works.
    func invite(code: String) async -> ConvoyInvite? {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "SWInviteDemo") {
            return ConvoyInvite(name: "Sunday Skyline run", leader: "maya_gr86", area: "Woodside", askFirst: false, drivers: 4,
                                expiresAt: .now.addingTimeInterval(4 * 3600))
        }
        #endif
        guard let d = await call("rpc/convoy_invite", ["p_code": code]) else { return nil }
        return try? Community.decoder.decode(ConvoyInvite.self, from: d)
    }

    /// Joins, or asks the leader. Leaves the convoy you were in only once you're in the new one.
    func enter(_ door: ConvoyDoor) async -> ConvoyEntry? {
        let body: [String: Any] = switch door {
        case .code(let c): ["p_code": c]
        case .listed(let p): ["p_id": p.id.uuidString]
        }
        guard let d = await call("rpc/enter_convoy", body), let e = try? Community.decoder.decode(ConvoyEntry.self, from: d) else { return nil }
        if e.status == .joined, let v = e.convoy {
            if let old = convoy, old.id != v.id { await leave() }
            begin(v)
        }
        return e
    }

    func cancelRequest(_ id: UUID) async { _ = await call("rpc/cancel_convoy_request", ["p_convoy": id.uuidString]) }

    /// The leader's controls (see set_convoy_invite in migration 0023).
    func setInvite(_ change: [String: Any]) async {
        guard let v = convoy else { return }
        guard let d = await call("rpc/set_convoy_invite", change.merging(["p_convoy": v.id.uuidString]) { a, _ in a }) else { return }
        take(d)
    }

    func answer(_ user: UUID, yes: Bool) async {
        guard let v = convoy else { return }
        if await call("rpc/answer_convoy_request", ["p_convoy": v.id.uuidString, "p_user": user.uuidString, "p_yes": yes]) != nil {
            waiting.removeAll { $0.userID == user }
        }
    }

    func remove(_ user: UUID) async {
        guard let v = convoy, let d = await call("rpc/remove_convoy_member", ["p_convoy": v.id.uuidString, "p_user": user.uuidString]) else { return }
        others.removeAll { $0.userID == user }
        take(d)
    }

    func members() async -> [ConvoyMember] {
        #if DEBUG
        if isDemo { return others.map { ConvoyMember(userID: $0.userID, profiles: $0.profiles) } }
        #endif
        guard let v = convoy,
              let d = try? await api.rest("convoy_members?select=user_id,profiles(handle,car)&convoy_id=eq.\(v.id)&order=joined_at") else { return [] }
        return (try? Community.decoder.decode([ConvoyMember].self, from: d)) ?? []
    }

    func publicList() async -> [PublicConvoy] {
        guard let d = await call("rpc/public_convoys", [:]) else { return [] }
        return (try? Community.decoder.decode([PublicConvoy].self, from: d)) ?? []
    }

    /// Convoys you're still in after the app was closed or you paused.
    func mine() async -> [Convoy] {
        guard api.isSignedIn, let d = try? await api.rest("convoys?select=*&ended_at=is.null&order=started_at.desc&limit=5") else { return [] }
        let week = Date().addingTimeInterval(-8 * 86_400)
        return ((try? Community.decoder.decode([Convoy].self, from: d)) ?? []).filter { $0.startedAt > week }
    }

    func resume(_ v: Convoy) async { if convoy == nil { begin(v) } }

    func loadWaiting() async {
        #if DEBUG
        if isDemo { return }
        #endif
        guard let v = convoy, isLeader else { waiting = []; return }
        guard let d = try? await api.rest("rpc/convoy_waiting", method: "POST", json: ["p_convoy": v.id.uuidString]),
              let w = try? Community.decoder.decode([ConvoyRequest].self, from: d), convoy?.id == v.id else { return }
        waiting = w
        let new = w.filter { announced.insert($0.userID).inserted }
        if let first = new.first {
            say(new.count == 1 ? "\(first.handle) wants to join the convoy." : "\(new.count) people want to join the convoy.")
        }
    }

    /// The convoy as the server just returned it.
    private func take(_ d: Data) {
        guard let v = try? Community.decoder.decode(Convoy.self, from: d), v.id == convoy?.id else { return }
        convoy = v
    }

    private func say(_ text: String) {
        notice = text; noticeAt = Date()
        AppModel.shared.trip.speak(text)
    }

    /// Picks up the leader's changes, and notices when you were taken out.
    private func refreshConvoy() async {
        guard let v = convoy, let d = try? await api.rest("convoys?select=*&id=eq.\(v.id)"), convoy?.id == v.id else { return }
        struct Ended: Codable { var ended_at: Date? }
        guard let rows = try? Community.decoder.decode([Convoy].self, from: d),
              let ends = try? Community.decoder.decode([Ended].self, from: d) else { return }
        guard let now = rows.first else { stop(saying: "You're no longer in the convoy."); return }
        if ends.first?.ended_at != nil { stop(saying: "The convoy has ended."); return }
        if now.isPublic == true, v.isPublic != true, !isLeader {
            say("The leader made this convoy public. New people still need the leader's OK or the link.")
        }
        convoy = now
    }

    private func begin(_ v: Convoy) {
        convoy = v
        clear()
        ticks = 0
        let trip = AppModel.shared.trip
        if !trip.isActive { trip.start(); startedTrip = trip.isActive }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.tick() }
        }
        Task { await tick() }
        print("SpeedWatch CONVOY \(v.code)"); fflush(stdout)
    }

    func leave() async {
        guard let v = convoy else { return }
        timer?.invalidate(); timer = nil
        _ = await call("rpc/leave_convoy", ["p_convoy": v.id.uuidString])
        stop()
    }

    /// Stops sharing but stays in, so a link sent the night before keeps working.
    func pause() async {
        guard let v = convoy else { return }
        stop()   // first, so no position goes up after this
        _ = await call("rpc/pause_convoy", ["p_convoy": v.id.uuidString])
    }

    private func stop(saying text: String? = nil) {
        timer?.invalidate(); timer = nil
        convoy = nil; clear()
        if startedTrip { AppModel.shared.trip.stop(); startedTrip = false }
        if let text { AppModel.shared.trip.speak(text) }
    }

    private func clear() {
        others = []; gaps = []; notice = nil; waiting = []; announced = []
        unreadChat = false; chatOpen = false; chatSeen = nil
        monitor = ConvoyMonitor()
        lastSent = nil; lastSentAt = .distantPast
    }

    func chatOpened() { chatOpen = true; unreadChat = false }
    func chatClosed() { chatOpen = false; unreadChat = false }
    func chatRead(_ last: Date?) { if let last { chatSeen = max(chatSeen ?? last, last) }; unreadChat = false }

    /// New group messages are read aloud, so nobody has to look while driving.
    private func checkChat(_ v: Convoy) async {
        guard !chatOpen, Community.shared.profile != nil,
              let list = try? await PeopleStore.shared.messages(.convoy(v.id, v.name)), convoy?.id == v.id else { return }
        let last = chatSeen
        chatSeen = list.first?.createdAt ?? chatSeen ?? v.startedAt
        let new = Self.unheard(list, after: last, me: PeopleStore.shared.myID)
        guard let first = new.last else { return }
        unreadChat = true
        say(new.count == 1 ? "\(first.handle) says: \(first.convoyCode == nil ? first.body : "sent a convoy link")" : "\(new.count) new convoy messages.")
    }

    /// Newest first, like the server sends them. Nothing on the first look: those are old.
    nonisolated static func unheard(_ list: [ChatMessage], after last: Date?, me: UUID?) -> [ChatMessage] {
        guard let last else { return [] }
        return list.filter { $0.createdAt > last && $0.author != me }
    }

    /// Works out the gaps and says who dropped back or stopped.
    private func updateGaps(now: Date = Date()) {
        if now.timeIntervalSince(noticeAt) > 15 { notice = nil }
        let me = AppModel.shared.trip.location.fix.flatMap { l -> ConvoyMonitor.Me? in
            // A parked phone gets no new fixes, but it's still there now. At road
            // speed, no new fix means GPS is lost and the gaps would be wrong.
            let parked = l.speed < 8
            guard parked || now.timeIntervalSince(l.timestamp) < 15 else { return nil }
            return ConvoyMonitor.Me(lat: l.coordinate.latitude, lng: l.coordinate.longitude,
                                    course: l.course >= 0 ? l.course : nil, at: parked ? now : l.timestamp)
        }
        let reports = others.map {
            ConvoyMonitor.Report(id: $0.userID, name: $0.profiles?.handle ?? "A friend",
                                 lat: $0.lat, lng: $0.lng, heading: $0.heading, at: $0.updatedAt)
        }
        let r = monitor.update(me: me, friends: reports, now: now)
        gaps = r.gaps
        if let text = ConvoyMonitor.spoken(r.alerts) {
            notice = text; noticeAt = now
            AppModel.shared.trip.speak(text)
        }
    }

    private func tick() async {
        guard let v = convoy, !ticking else { return }
        ticking = true
        defer { ticking = false }
        // Every 20 seconds, starting with the second tick.
        ticks += 1
        if ticks % 5 == 2 {
            await refreshConvoy()
            await loadWaiting()
            guard convoy?.id == v.id else { return }
            await checkChat(v)
            guard convoy?.id == v.id else { return }
        }
        if let l = AppModel.shared.trip.location.fix, l.horizontalAccuracy < 100,
           ConvoyMonitor.shouldSend(moved: lastSent.map { l.distance(from: $0) }, sinceSent: Date().timeIntervalSince(lastSentAt),
                                    fixAge: Date().timeIntervalSince(l.timestamp), fixSpeed: l.speed) {
            let ok = await call("rpc/update_convoy_position", [
                "p_convoy": v.id.uuidString, "p_lat": l.coordinate.latitude, "p_lng": l.coordinate.longitude,
                "p_heading": l.course >= 0 ? (l.course as Any) : (NSNull() as Any),
            ]) != nil
            if ok { lastSent = l; lastSentAt = Date() }
            guard convoy?.id == v.id else { return }   // left or paused while this was sending
            if !ok, errorText?.lowercased().contains("convoy has ended") == true { stop(saying: "The convoy has ended."); return }
            if !ok, errorText?.lowercased().contains("not in this convoy") == true { stop(saying: "You're no longer in the convoy."); return }
        }
        do {
            let d = try await api.rest("convoy_positions?select=user_id,lat,lng,heading,updated_at,profiles(handle,car)&convoy_id=eq.\(v.id)")
            let me = api.session?.userID.lowercased()
            guard convoy?.id == v.id else { return }   // left while this was loading
            others = ((try? Community.decoder.decode([ConvoyPosition].self, from: d)) ?? [])
                .filter { $0.userID.uuidString.lowercased() != me }
        } catch {}
        guard convoy?.id == v.id else { return }
        updateGaps()
    }

    #if DEBUG
    /// Made-up friends for screenshots (-SWConvoyDemo YES). Nothing is sent.
    func demo() {
        func friend(_ name: String, _ place: ConvoyGap.Place, stopped: Bool = false, silent: Int? = nil) -> ConvoyGap {
            ConvoyGap(id: UUID(), name: name, place: place, stopped: stopped, silent: silent)
        }
        isDemo = true
        convoy = Convoy(id: UUID(), name: "Sunday Hicks run", leader: UUID(), code: "K7M2QXR4TB", startedAt: .now,
                        inviteExpiresAt: .now.addingTimeInterval(4 * 3600), isPublic: false, askFirst: true)
        gaps = [friend("maya_gr86", .ahead(700)), friend("k20_dan", .together), friend("alex", .behind(1_300), stopped: true),
                friend("sam_miata", .away(2_900), silent: 45)]
        for (i, g) in gaps.enumerated() {
            others.append(ConvoyPosition(userID: g.id, lat: 37.338 + Double(i) * 0.004 - 0.006, lng: -121.886 + Double(i) * 0.003 - 0.004,
                                         heading: 140, updatedAt: .now, profiles: .init(handle: g.name)))
        }
        notice = ConvoyMonitor.spoken([.stopped(name: "alex", place: .behind(1_300))])
        waiting = [ConvoyRequest(userID: UUID(), handle: "rx7_kim", car: "1993 RX-7")]
    }
    #endif
}

// MARK: Screens

/// Garage › Clubs and convoy.
struct ClubsScreen: View {
    @State private var store = ClubStore.shared
    @State private var convoy = ConvoySession.shared
    @State private var community = Community.shared
    @State private var newName = ""
    @State private var code = ""
    @State private var convoyCode = ""
    @State private var creating = false
    @State private var showConvoy = false
    @State private var starting = false
    @State private var joining: String?
    @State private var paused: [Convoy] = []

    var body: some View {
        if AgeCheck.shared.isUnder13 { UnderThirteenNotice().navigationTitle("Clubs") } else { list }
    }

    private var list: some View {
        List {
            if store.unavailable || convoy.unavailable {
                Text("Clubs and convoy switch on once the server update is in.").foregroundStyle(.secondary)
            }
            if community.profileChecked && community.profile == nil {
                NavigationLink { AccountView() } label: {
                    Label("Pick a handle first (You › Account)", systemImage: "at")
                }
            }
            Section {
                if let v = convoy.convoy {
                    Button { showConvoy = true } label: {
                        Label("\(v.name): \(convoy.others.count + 1) driving", systemImage: "car.2.fill")
                    }
                } else {
                    ForEach(paused) { v in
                        Button { Task { await convoy.resume(v); showConvoy = convoy.convoy != nil } } label: {
                            Label("Back to \(v.name)", systemImage: "arrow.uturn.forward")
                        }
                    }
                    Button { starting = true } label: { Label("Start a convoy", systemImage: "car.2.fill") }
                        .accessibilityIdentifier("startConvoy")
                    TextField("Invite link or code", text: $convoyCode)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("Join convoy") { joining = ConvoyLink.code(fromText: convoyCode) }
                        .disabled(ConvoyLink.code(fromText: convoyCode) == nil)
                }
                if !AgeCheck.shared.isMinor {   // strangers' convoys: 18 and older
                    NavigationLink { PublicConvoysView() } label: { Label("Public convoys", systemImage: "globe") }
                }
                if let e = convoy.errorText { Text(e).font(.footnote).foregroundStyle(.red) }
            } header: {
                Text("Convoy")
            } footer: {
                Text("Everyone in the convoy sees each other on the map and how far ahead or behind they are. You hear when someone drops back or stops. Speeds are never shown. Positions are shared only with them, only while it runs, and deleted when it ends.")
            }
            Section("Your clubs") {
                if store.clubs.isEmpty { Text("No clubs yet.").foregroundStyle(.secondary) }
                ForEach(store.clubs) { c in
                    NavigationLink { ClubDetailView(club: c) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(c.name).font(.headline)
                            if let d = c.description, !d.isEmpty { Text(d).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                        }
                    }
                }
            }
            Section("Join a club") {
                TextField("Invite code", text: $code).textInputAutocapitalization(.characters).autocorrectionDisabled()
                Button("Join") { Task { _ = await store.join(code: code); code = "" } }.disabled(code.count < 6)
            }
            Section("Start a club") {
                TextField("Club name", text: $newName)
                Button("Create") { Task { _ = await store.create(name: newName, description: ""); newName = "" } }
                    .disabled(newName.trimmingCharacters(in: .whitespaces).count < 2)
            }
            if let e = store.errorText { Text(e).font(.footnote).foregroundStyle(.red) }
        }
        .appBackground()
        .navigationTitle("Clubs")
        .task { try? await community.ensureSignedIn(); await store.load() }
        .task(id: convoy.convoy?.id) { paused = convoy.convoy == nil ? await convoy.mine() : [] }
        .sheet(isPresented: $starting) { NewConvoySheet { showConvoy = true } }
        .sheet(isPresented: Binding(get: { joining != nil }, set: { if !$0 { joining = nil; convoyCode = "" } })) {
            if let joining { JoinConvoySheet(door: .code(joining)) }
        }
        .refreshable { await store.load() }
        .fullScreenCover(isPresented: $showConvoy) { ConvoyMapView { showConvoy = false } }
    }
}

struct ClubDetailView: View {
    let club: Club
    @State private var store = ClubStore.shared
    @State private var members: [ClubMember] = []
    @State private var routes: [ClubRoute] = []
    @State private var sharing = false
    @State private var added: Set<UUID> = []
    @State private var showConvoy = false
    @State private var starting = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            Section {
                if let d = club.description, !d.isEmpty { Text(d) }
                HStack {
                    Text("Invite code").foregroundStyle(.secondary)
                    Spacer()
                    Text(club.inviteCode).font(Theme.instrument(18, weight: .bold))
                }
                ShareLink(item: "Join \(club.name) on CurveCrew: Garage › Clubs › Join, code \(club.inviteCode)") {
                    Label("Invite people", systemImage: "person.badge.plus")
                }
                Button { starting = true } label: { Label("Start a club convoy", systemImage: "car.2.fill") }
                    .disabled(ConvoySession.shared.convoy != nil)
            }
            ClubDriveBoard(club: club)
            Section("Private routes") {
                if routes.isEmpty { Text("No routes yet. Share one of yours below.").foregroundStyle(.secondary) }
                ForEach(routes) { r in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(r.name).font(.headline)
                        Text("\(r.route.kind.title) · \(r.route.waypoints.count) stops · by @\(r.profiles?.handle ?? "?")")
                            .font(.caption).foregroundStyle(.secondary)
                        Button(added.contains(r.id) ? "Added to your routes" : "Add to my routes") {
                            RouteStore.shared.upsert(r.asSavedRoute)
                            added.insert(r.id)
                        }
                        .disabled(added.contains(r.id))
                        .font(.subheadline)
                    }
                    .swipeActions { Button("Delete", role: .destructive) { Task { await store.delete(r); routes = await store.routes(club) } } }
                }
                Button { sharing = true } label: { Label("Share one of my routes", systemImage: "square.and.arrow.up") }
                    .disabled(RouteStore.shared.records.isEmpty)
            }
            Section("Members (\(members.count))") {
                ForEach(members) { m in
                    HStack {
                        HandleMenu(handle: m.profiles?.handle ?? "?", user: m.userID) { Text("@\(m.profiles?.handle ?? "?")") }
                        Spacer()
                        if m.role == "owner" { Text("Owner").font(.caption).foregroundStyle(Theme.accent) }
                    }
                }
            }
            Section {
                Button("Leave club", role: .destructive) { Task { await store.leave(club); dismiss() } }
            }
        }
        .appBackground()
        .navigationTitle(club.name)
        .task { members = await store.members(club); routes = await store.routes(club) }
        .refreshable { members = await store.members(club); routes = await store.routes(club) }
        .sheet(isPresented: $starting) { NewConvoySheet(club: club) { showConvoy = true } }
        .sheet(isPresented: $sharing) {
            NavigationStack {
                List(RouteStore.shared.records) { r in
                    Button(r.name) { Task { _ = await store.share(r, in: club); routes = await store.routes(club); sharing = false } }
                }
                .navigationTitle("Share a route")
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { sharing = false } } }
            }
        }
        .fullScreenCover(isPresented: $showConvoy) { ConvoyMapView { showConvoy = false } }
    }
}

/// The convoy map: you and everyone else, live.
struct ConvoyMapView: View {
    var onClose: () -> Void
    @State private var convoy = ConvoySession.shared
    @State private var position: MapCameraPosition = .userLocation(fallback: .automatic)
    @State private var confirmLeave = false
    @State private var inviting = false
    @State private var chatting = false

    var body: some View {
        Map(position: $position) {
            UserAnnotation()
            ForEach(convoy.others) { p in
                Annotation(p.profiles?.handle ?? "?", coordinate: p.coordinate) {
                    Image(systemName: "car.fill")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.black)
                        .padding(7)
                        .background(Circle().fill(Date().timeIntervalSince(p.updatedAt) > 30 ? Color.gray : Theme.accent))
                        .rotationEffect(.degrees(p.heading ?? 0))
                }
            }
        }
        .mapStyle(.standard(emphasis: .muted, pointsOfInterest: .excludingAll))
        .mapControls { MapUserLocationButton(); MapCompass() }
        .safeAreaInset(edge: .top) {
            if let v = convoy.convoy {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(v.name).font(.headline)
                        Text("\(convoy.others.count + 1) in convoy · \(v.isPublic == true ? "public" : "private")").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button { chatting = true; convoy.chatOpened() } label: {
                        Image(systemName: convoy.unreadChat ? "bubble.left.and.text.bubble.right.fill" : "bubble.left").font(.headline).frame(width: 44, height: 44)
                    }
                    .foregroundStyle(convoy.unreadChat ? Color.orange : Theme.accent)
                    .accessibilityLabel(convoy.unreadChat ? "Convoy chat, new messages" : "Convoy chat").accessibilityIdentifier("convoyChat")
                    Button { inviting = true } label: { Label("Invite", systemImage: "person.badge.plus").font(.headline).frame(minHeight: 44) }
                        .accessibilityIdentifier("convoyInvite")
                }
                .padding(12).dashPanel().padding(.horizontal)
            }
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 10) {
                if let n = convoy.notice {
                    Label(n, systemImage: "bell.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12).dashPanel()
                }
                if let w = convoy.waiting.first {
                    ConvoyRequestRow(request: w).padding(12).dashPanel()
                }
                if !convoy.gaps.isEmpty { ConvoyGapList(gaps: convoy.gaps) }
                HStack(spacing: 12) {
                    Button { onClose() } label: { Text("Hide map").frame(maxWidth: .infinity, minHeight: 50) }
                        .buttonStyle(.bordered)
                    Button(role: .destructive) { confirmLeave = true } label: {
                        Text(convoy.isLeader ? "End convoy" : "Leave").frame(maxWidth: .infinity, minHeight: 50)
                    }
                    .buttonStyle(.borderedProminent).tint(.red)
                }
            }
            .padding()
        }
        .confirmationDialog(convoy.isLeader ? "End the convoy for everyone?" : "Leave the convoy?", isPresented: $confirmLeave, titleVisibility: .visible) {
            Button(convoy.isLeader ? "End convoy" : "Leave", role: .destructive) { Task { await convoy.leave(); onClose() } }
            Button("Pause sharing, stay in") { Task { await convoy.pause(); onClose() } }
        } message: {
            Text("Pausing hides you from the map. Come back from Garage › Clubs.")
        }
        .sheet(isPresented: $inviting) { ConvoyInviteSheet() }
        .sheet(isPresented: $chatting, onDismiss: { convoy.chatClosed() }) {
            if let v = convoy.convoy { NavigationStack { ChatView(chat: .convoy(v.id, v.name)).doneButton { chatting = false } } }
        }
        .preferredColorScheme(.dark)
        .onChange(of: convoy.convoy == nil) { _, ended in if ended { onClose() } }
    }
}

/// Everyone else in the convoy, front first, with how far ahead or behind they are.
struct ConvoyGapList: View {
    let gaps: [ConvoyGap]
    /// Four rows; a bigger convoy scrolls.
    private static let shown = 4

    var body: some View {
        Group {
            if gaps.count > Self.shown {
                ScrollView { rows }.frame(height: 176)
            } else {
                rows
            }
        }
        .dashPanel()
        .accessibilityIdentifier("convoyGaps")
    }

    private var rows: some View {
        VStack(spacing: 0) {
            ForEach(gaps) { g in
                HStack(spacing: 10) {
                    Image(systemName: Self.icon(g))
                        .foregroundStyle(g.silent != nil ? Color.secondary : g.stopped ? Color.orange : Theme.accent)
                        .frame(width: 24)
                    Text("@\(g.name)").font(.headline).lineLimit(1)
                    Spacer(minLength: 8)
                    Text(g.text)
                        .font(.subheadline.weight(.semibold)).monospacedDigit()
                        .foregroundStyle(g.silent != nil ? Color.secondary : g.stopped ? Color.orange : Color.primary)
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
                .accessibilityElement(children: .combine)
            }
        }
    }

    static func icon(_ g: ConvoyGap) -> String {
        if g.silent != nil { return "antenna.radiowaves.left.and.right.slash" }
        if g.stopped { return "pause.circle.fill" }
        switch g.place {
        case .together: return "car.2.fill"
        case .ahead: return "arrow.up"
        case .behind: return "arrow.down"
        case .away: return "arrow.triangle.branch"
        }
    }
}

/// One line for the Drive map while a convoy runs: the nearest friend ahead
/// and the nearest behind.
struct ConvoyStrip: View {
    let gaps: [ConvoyGap]

    var body: some View {
        if let line = Self.line(gaps) {
            Label(line, systemImage: "car.2.fill")
                .font(.subheadline.weight(.semibold)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("convoyStrip")
        }
    }

    static func line(_ gaps: [ConvoyGap]) -> String? {
        let heard = gaps.filter { $0.silent == nil }
        let ahead = heard.last { if case .ahead = $0.place { true } else { false } }
        let behind = heard.first { if case .behind = $0.place { true } else { false } }
        let picks = [ahead, behind].compactMap { $0 }
        guard !picks.isEmpty else {
            return heard.contains { $0.place == .together } ? "Convoy together" : nil
        }
        return picks.map { "\($0.name) \($0.placeText)" }.joined(separator: " · ")
    }
}
