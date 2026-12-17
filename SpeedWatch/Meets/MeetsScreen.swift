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

    private var mine: [CarScene] { MyScenes.parse(scenesRaw) }

    private var shown: [Meet] {
        let ordered = MeetsModel.ordered(model.meets, for: mine)
        guard onlyMine, !mine.isEmpty else { return ordered }
        let f = ordered.filter { MyScenes.overlap($0.scenes, mine) > 0 }
        return f.isEmpty ? ordered : f
    }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                if let p = model.liveProblem {
                    Label(p, systemImage: "antenna.radiowaves.left.and.right.slash")
                        .font(.footnote).foregroundStyle(.secondary)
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
                    Button { newEvent = true } label: { Label("Post a meet", systemImage: "plus.circle.fill") }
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
                        Text(mine.isEmpty ? "Regular spots" : "Regular spots, yours first")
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
                }
                .font(.subheadline)
            }
            .appBackground()
            .navigationTitle("Meets")
            .navigationDestination(for: Meet.self) { m in MeetDetailView(meet: m, model: model) }
            .navigationDestination(for: UUID.self) { id in EventDetailView(eventID: id, model: model) }
            .navigationDestination(isPresented: $showShows) { ShowCalendarScreen() }
            .sheet(isPresented: $newEvent) { NewEventSheet(model: model) }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { newEvent = true } label: { Label("Post a meet", systemImage: "plus") }
                }
            }
            .refreshable { await model.load(); await model.loadEvents() }
            .task { await model.load(); await model.loadEvents() }
            .overlay { if model.loading && model.lastLoaded == nil { ProgressView() } }
            #if DEBUG
            .onAppear {
                if UserDefaults.standard.bool(forKey: "SWShows") { showShows = true }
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
                    if let n = meet.note { Text(n).font(.subheadline).foregroundStyle(.secondary) }
                    SceneChips(tags: meet.scenes, mine: MyScenes.parse(scenesRaw))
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
