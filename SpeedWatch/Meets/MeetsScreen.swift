import CoreLocation
import MapKit
import SwiftUI

/// Meets tab: is it on right now? Live status comes from check-ins by people
/// who are physically at the meet (the server checks the distance and then
/// forgets where you were). Meets for your scene come first.
struct MeetsScreen: View {
    var model: MeetsModel = .shared
    @AppStorage(MyScenes.key) private var scenesRaw = ""
    @AppStorage("meetsOnlyMine") private var onlyMine = false
    @State private var path = NavigationPath()
    @State private var newEvent = false
    @State private var showShows = false
    @State private var showMap = false
    @AppStorage("meetKindFilter") private var kindRaw = ""
    @State private var shows = ShowStore.shared

    private var mine: [CarScene] { MyScenes.parse(scenesRaw) }
    private var kind: MeetKind? { MeetKind(rawValue: kindRaw) }

    private var shown: [Meet] {
        let ordered = MeetsModel.ordered(model.meets, for: mine).filter { $0.hosts(kind) }
        guard onlyMine, !mine.isEmpty else { return ordered }
        let f = ordered.filter { MyScenes.overlap($0.scenes, mine) > 0 }
        return f.isEmpty ? ordered : f
    }

    /// Spots with something going on now, live reports first.
    private var happening: [LiveMeet] {
        let ev = model.todaysEvents()
        let all: [LiveMeet] = shown.map { LiveMeet(meet: $0, live: model.live($0, events: ev)) }
        return all.filter { $0.live?.isHappening ?? false }
            .sorted { a, b in rank(a.live!) < rank(b.live!) }
    }

    /// Calendar events today that aren't at a listed venue.
    private var otherEventsToday: [ShowOccurrence] {
        model.todaysEvents().filter { o in
            kind.map { MeetKind(o.show.kind) == $0 } ?? true
        }.filter { o in
            let here = CLLocation(latitude: o.show.lat, longitude: o.show.lng)
            return !model.meets.contains { here.distance(from: CLLocation(latitude: $0.lat, longitude: $0.lng)) <= Double($0.radius_m) + 500 }
        }
    }

    private func rank(_ l: MeetLive) -> Int {
        switch l { case .reportedOn: 0; case .event: 1; case .usual: 2; case .reported: 3 }
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if let p = model.liveProblem {
                    Label(p, systemImage: "antenna.radiowaves.left.and.right.slash")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section {
                    MeetKindBar(selection: Binding(get: { kind }, set: { kindRaw = $0?.rawValue ?? "" }))
                        .listRowInsets(EdgeInsets(top: 8, leading: 0, bottom: 8, trailing: 0))
                        .listRowBackground(Color.clear)
                    if let kind {
                        Label(kind.blurb, systemImage: kind.icon).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                Section {
                    let now = happening
                    if now.isEmpty && otherEventsToday.isEmpty {
                        Text(kind == nil ? "Nothing reported or scheduled right now. Check the map for what's on later."
                                         : "No \(kind!.plural.lowercased()) going on right now.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    ForEach(now) { item in
                        NavigationLink(value: item.meet) { HappeningRow(meet: item.meet, live: item.live!) }
                    }
                    ForEach(otherEventsToday) { o in
                        NavigationLink { ShowDetailView(occurrence: o, store: .shared) } label: { HappeningEventRow(occurrence: o) }
                    }
                    Button { showMap = true } label: {
                        Label("Live map", systemImage: "map.fill").font(.headline)
                    }
                    .accessibilityIdentifier("meetsMap")
                } header: {
                    Text("Happening now")
                }
                Section {
                    NavigationLink { ShowCalendarScreen() } label: { ShowCalendarCard() }
                        .accessibilityIdentifier("showCalendar")
                }
                Section {
                    let ev = MeetsModel.orderedEvents(model.events, for: mine)
                    if ev.isEmpty {
                        Text(model.eventsProblem ?? "Nothing posted yet. Got a meet? Post it and people can RSVP.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    ForEach(ev) { e in
                        NavigationLink(value: e.id) { EventRow(event: e, mine: mine) }
                    }
                    Button { newEvent = true } label: {
                        Label(AgeCheck.shared.isMinor ? "Post a meet (18 and older)" : "Post a meet", systemImage: "plus.circle.fill")
                    }
                    .disabled(AgeCheck.shared.isMinor)   // it shows your handle, the place and the time
                        .accessibilityIdentifier("postMeet")
                } header: {
                    Text("Upcoming")
                }
                Section {
                    ForEach(shown) { m in
                        NavigationLink(value: m) {
                            MeetRow(meet: m, status: model.status[m.id], mine: mine)
                        }
                        .accessibilityIdentifier("meet-\(m.id)")
                    }
                } header: {
                    HStack {
                        Text((kind?.plural ?? "Regular spots") + (mine.isEmpty ? "" : ", yours first"))
                        Spacer()
                        if !mine.isEmpty {
                            Toggle("Only my scene", isOn: $onlyMine).toggleStyle(.button).controlSize(.mini)
                                .textCase(nil)
                        }
                    }
                } footer: {
                    Text("Status is what people at the meet reported in the last 2 hours. Pull down to refresh.")
                }
                if mine.isEmpty {
                    Section {
                        NavigationLink { SceneSettingsView() } label: {
                            Label("Pick your scene to put your meets first", systemImage: "person.2.crop.square.stack")
                        }
                    }
                }
                Section("Etiquette") {
                    Label("Roll in quiet, leave quiet. No burnouts, no revving.", systemImage: "speaker.slash")
                    Label("Park, don't block. Respect the lot.", systemImage: "parkingsign")
                    Label("If security says go, everyone goes.", systemImage: "hand.raised")
                    Label("Want to go fast? Do it at the track, the drag strip or an autocross. Street takeovers and street racing get people killed.", systemImage: "flag.checkered")
                }
                .font(.subheadline)
            }
            .appBackground()
            .navigationTitle("Meets")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: Meet.self) { m in MeetDetailView(meet: m, model: model) }
            .navigationDestination(for: UUID.self) { id in EventDetailView(eventID: id, model: model) }
            .navigationDestination(isPresented: $showShows) { ShowCalendarScreen() }
            .sheet(isPresented: $newEvent) { NewEventSheet(model: model) }
            .fullScreenCover(isPresented: $showMap) { MeetsMapScreen(model: model, kindRaw: $kindRaw) }
            .toolbar {
                ToolbarItem(placement: .principal) { SocialPicker() }
                ToolbarItem(placement: .topBarLeading) { PeopleButton() }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { newEvent = true } label: { Label("Post a meet", systemImage: "plus") }
                        .disabled(AgeCheck.shared.isMinor)
                }
            }
            .onChange(of: AppRouter.shared.openMeetsMap, initial: true) { _, open in
                guard open else { return }
                AppRouter.shared.openMeetsMap = false
                showMap = true
            }
            .refreshable { await model.load(); await model.loadEvents() }
            .task { await model.load(); await model.loadEvents() }
            .overlay { if model.loading && model.lastLoaded == nil { ProgressView() } }
            #if DEBUG
            .onAppear {
                if UserDefaults.standard.bool(forKey: "SWShows") { showShows = true }
                if let k = UserDefaults.standard.string(forKey: "SWMeetKind") { kindRaw = k }
                if UserDefaults.standard.bool(forKey: "SWMeetsMap") { showMap = true }
                if let id = UserDefaults.standard.string(forKey: "SWMeet"), path.isEmpty,
                   let m = model.meets.first(where: { $0.id == id }) { path.append(m) }
            }
            #endif
        }
    }
}

/// Big, glanceable status badge.
struct StatusBadge: View {
    let status: MeetStatus?

    var body: some View {
        if let r = status?.latest {
            Label(r.title.uppercased(), systemImage: r.icon)
                .font(Theme.instrument(12, weight: .bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(r.color, in: Capsule())
        } else {
            Text("NO REPORTS")
                .font(Theme.instrument(11))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .overlay(Capsule().stroke(.secondary.opacity(0.5)))
        }
    }
}

private struct MeetRow: View {
    let meet: Meet
    let status: MeetStatus?
    let mine: [CarScene]

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(meet.name).font(.headline)
                Spacer()
                StatusBadge(status: status)
            }
            Text("\(meet.place) · \(meet.schedule)").font(.subheadline).foregroundStyle(Theme.accent)
            KindChips(kinds: meet.types)
            if let s = status?.summary() {
                Text(s).font(.caption).foregroundStyle(.secondary)
            }
            SceneChips(tags: meet.scenes, mine: mine)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

/// Scene tags on a meet; yours are highlighted.
struct SceneChips: View {
    let tags: [String]
    let mine: [CarScene]

    var body: some View {
        HStack(spacing: 6) {
            ForEach(tags.compactMap(CarScene.init(rawValue:))) { s in
                let yours = mine.contains(s)
                Label(s.short, systemImage: s.icon)
                    .font(.caption2.weight(yours ? .bold : .regular))
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(yours ? Theme.accent.opacity(0.25) : Color.primary.opacity(0.07), in: Capsule())
                    .foregroundStyle(yours ? Theme.accent : .secondary)
            }
        }
    }
}

/// One meet: status breakdown, check-in buttons (only at the meet), route there.
struct MeetDetailView: View {
    let meet: Meet
    var model: MeetsModel
    @AppStorage(MyScenes.key) private var scenesRaw = ""
    @State private var here: CLLocation?
    @State private var locating = false
    @State private var sending: MeetReport?
    @State private var message: String?
    @State private var locator = OneShotLocation()

    private var status: MeetStatus? { model.status[meet.id] }
    private var gate: String? { MeetsModel.gate(meet, from: here) }

    var body: some View {
        List {
            Section {
                Map(initialPosition: .region(MKCoordinateRegion(center: meet.coordinate, latitudinalMeters: Double(meet.radius_m) * 3, longitudinalMeters: Double(meet.radius_m) * 3))) {
                    MapCircle(center: meet.coordinate, radius: Double(meet.radius_m))
                        .foregroundStyle(Theme.accent.opacity(0.18))
                        .stroke(Theme.accent, lineWidth: 2)
                    Marker(meet.name, coordinate: meet.coordinate)
                    UserAnnotation()
                }
                .frame(height: 180)
                .listRowInsets(EdgeInsets())
                VStack(alignment: .leading, spacing: 6) {
                    HStack { Text(meet.schedule).font(.headline); Spacer(); StatusBadge(status: status) }
                    KindChips(kinds: meet.types)
                    if let n = meet.note { Text(n).font(.subheadline).foregroundStyle(.secondary) }
                    if let a = meet.address { Label(a, systemImage: "mappin.and.ellipse").font(.caption).foregroundStyle(.secondary) }
                    SceneChips(tags: meet.scenes, mine: MyScenes.parse(scenesRaw))
                    if let u = meet.url.flatMap(URL.init(string:)), u.scheme == "https" {
                        Link(destination: u) { Label("Organizer page and dates", systemImage: "safari") }.font(.subheadline)
                    }
                }
            }

            let upcoming = MeetsMapScreen.upcoming(at: meet)
            if !upcoming.isEmpty {
                Section("Coming up here") {
                    ForEach(upcoming.prefix(6)) { o in
                        NavigationLink { ShowDetailView(occurrence: o, store: .shared) } label: { HappeningEventRow(occurrence: o, showDate: true) }
                    }
                }
            }

            Section("Right now") {
                if let s = status, s.total > 0 {
                    if let sum = s.summary() { Text(sum).font(.subheadline) }
                    ForEach(MeetReport.allCases.filter { s.count($0) > 0 }) { r in
                        HStack {
                            Label(r.title, systemImage: r.icon).foregroundStyle(r.color)
                            Spacer()
                            Text("\(s.count(r))").font(Theme.instrument(15))
                        }
                    }
                } else {
                    Text("Nobody has reported in the last 2 hours. If you're there, be the first.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }

            Section {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    ForEach(MeetReport.allCases) { r in
                        Button {
                            Task { await send(r) }
                        } label: {
                            HStack {
                                if sending == r { ProgressView() } else { Image(systemName: r.icon) }
                                Text(r.button).font(.subheadline.weight(.semibold))
                            }
                            .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.bordered)
                        .tint(r.color)
                        .disabled(gate != nil || sending != nil)
                        .accessibilityIdentifier("checkin-\(r.rawValue)")
                    }
                }
                .padding(.vertical, 4)
                if let g = gate {
                    Label(locating ? "Finding you..." : g, systemImage: "location")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if let message {
                    Text(message).font(.footnote.weight(.semibold)).foregroundStyle(Theme.accent)
                }
            } header: {
                Text("Report from the meet")
            } footer: {
                Text("Only works when you're there. We check the distance, then throw your location away. Nobody sees who reported.")
            }

            MeetTalkSection(ref: "meet:\(meet.id)", name: meet.name)

            Section {
                Button {
                    AppRouter.shared.drive(to: meet.coordinate, name: meet.name)
                } label: {
                    Label("Directions", systemImage: "arrow.triangle.turn.up.right.diamond.fill")
                }
            }
        }
        .appBackground()
        .navigationTitle(meet.name)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await model.load(); await locate() }
        .task { await locate() }
    }

    private func locate() async {
        locating = true
        here = await locator.fix()
        locating = false
    }

    private func send(_ r: MeetReport) async {
        guard let here else { return }
        sending = r; message = nil
        defer { sending = nil }
        do {
            try await model.checkIn(meet, r, at: here)
            message = "Thanks. You reported \"\(r.title)\"."
        } catch {
            message = MeetsModel.friendly(error)
        }
    }
}
