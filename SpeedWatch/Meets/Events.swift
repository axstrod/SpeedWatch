import CoreLocation
import MapKit
import SwiftUI

/// A one-off meet someone posted (RPC `upcoming_events`).
struct MeetEvent: Codable, Identifiable, Hashable {
    var id: UUID
    var author_handle: String
    var mine: Bool
    var title: String
    var place: String
    var lat: Double
    var lng: Double
    var starts_at: Date
    var ends_at: Date?
    var scenes: [String]
    var note: String?
    var status: String
    var going: Int
    var maybe: Int
    var my_answer: String?

    var coordinate: CLLocationCoordinate2D { .init(latitude: lat, longitude: lng) }
    var end: Date { ends_at ?? starts_at.addingTimeInterval(4 * 3600) }

    func isLive(now: Date = Date()) -> Bool { starts_at <= now && now < end }

    /// "Tonight 8:00 PM", "Sat 9:00 AM", "Dec 24 7:00 PM", or "Live now".
    func when(now: Date = Date(), calendar: Calendar = .current) -> String {
        if isLive(now: now) { return "Live now" }
        let t = starts_at.formatted(date: .omitted, time: .shortened)
        if calendar.isDate(starts_at, inSameDayAs: now) {
            return (calendar.component(.hour, from: starts_at) >= 17 ? "Tonight " : "Today ") + t
        }
        if let tmr = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(starts_at, inSameDayAs: tmr) { return "Tomorrow \(t)" }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: starts_at)).day ?? 99
        let f = DateFormatter()
        f.calendar = calendar; f.timeZone = calendar.timeZone
        f.dateFormat = days < 7 ? "EEE" : "MMM d"
        return "\(f.string(from: starts_at)) \(t)"
    }
}

extension MeetsModel {
    func loadEvents() async {
        do {
            try await community.ensureSignedIn()
            let d = try await community.api.rest("rpc/upcoming_events", method: "POST", json: [String: Any]())
            events = try Community.decoder.decode([MeetEvent].self, from: d)
            eventsProblem = nil
        } catch {
            eventsProblem = Self.friendly(error)
        }
    }

    func createEvent(title: String, place: String, at c: CLLocationCoordinate2D, starts: Date, ends: Date?, scenes: [CarScene], note: String) async throws {
        try await community.ensureSignedIn()
        var row: [String: Any] = [
            "title": title.trimmingCharacters(in: .whitespacesAndNewlines),
            "place": place.trimmingCharacters(in: .whitespacesAndNewlines),
            "lat": c.latitude, "lng": c.longitude,
            "starts_at": ISO8601DateFormatter().string(from: starts),
            "scenes": scenes.map(\.rawValue),
        ]
        if let ends { row["ends_at"] = ISO8601DateFormatter().string(from: ends) }
        let n = note.trimmingCharacters(in: .whitespacesAndNewlines)
        if !n.isEmpty { row["note"] = n }
        _ = try await community.api.rest("meet_events", method: "POST", json: row)
        await loadEvents()
    }

    /// nil clears your RSVP.
    func rsvp(_ e: MeetEvent, _ answer: String?) async throws {
        try await community.ensureSignedIn()
        if let answer {
            _ = try await community.api.rest("meet_rsvps?on_conflict=event_id,user_id", method: "POST",
                                             json: ["event_id": e.id.uuidString, "answer": answer],
                                             prefer: "resolution=merge-duplicates")
        } else {
            _ = try await community.api.rest("meet_rsvps?event_id=eq.\(e.id.uuidString)", method: "DELETE")
        }
        await loadEvents()
    }

    func deleteEvent(_ e: MeetEvent) async throws {
        _ = try await community.api.rest("meet_events?id=eq.\(e.id.uuidString)", method: "DELETE")
        await loadEvents()
    }

    /// Events ordered for these scenes: live first, then by start time, with
    /// your scene breaking ties within the same day.
    nonisolated static func orderedEvents(_ ev: [MeetEvent], for mine: [CarScene], now: Date = Date()) -> [MeetEvent] {
        let cal = Calendar.current
        return ev.sorted { a, b in
            if a.isLive(now: now) != b.isLive(now: now) { return a.isLive(now: now) }
            if !cal.isDate(a.starts_at, inSameDayAs: b.starts_at) { return a.starts_at < b.starts_at }
            let oa = MyScenes.overlap(a.scenes, mine), ob = MyScenes.overlap(b.scenes, mine)
            return oa != ob ? oa > ob : a.starts_at < b.starts_at
        }
    }
}

struct EventRow: View {
    let event: MeetEvent
    let mine: [CarScene]

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(event.title).font(.headline)
                Spacer()
                Text(event.when())
                    .font(Theme.instrument(12, weight: .bold))
                    .foregroundStyle(event.isLive() ? .white : Theme.accent)
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(event.isLive() ? Color.green : Theme.accent.opacity(0.15), in: Capsule())
            }
            Text(event.place).font(.subheadline).foregroundStyle(.secondary)
            HStack(spacing: 10) {
                Label("\(event.going) going", systemImage: "person.2.fill")
                if event.maybe > 0 { Text("\(event.maybe) maybe") }
                if let a = event.my_answer { Text(a == "going" ? "You're going" : "You might go").foregroundStyle(Theme.accent) }
                if event.status == "pending" { Text("Waiting for review").foregroundStyle(.orange) }
            }
            .font(.caption)
            SceneChips(tags: event.scenes, mine: mine)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

struct EventDetailView: View {
    let eventID: UUID
    var model: MeetsModel
    @AppStorage(MyScenes.key) private var scenesRaw = ""
    @Environment(\.dismiss) private var dismiss
    @State private var busy = false
    @State private var message: String?
    @State private var confirmDelete = false

    private var event: MeetEvent? { model.events.first { $0.id == eventID } }

    var body: some View {
        if let e = event {
            List {
                Section {
                    Map(initialPosition: .region(MKCoordinateRegion(center: e.coordinate, latitudinalMeters: 1200, longitudinalMeters: 1200))) {
                        Marker(e.title, coordinate: e.coordinate)
                        UserAnnotation()
                    }
                    .frame(height: 180)
                    .listRowInsets(EdgeInsets())
                    VStack(alignment: .leading, spacing: 6) {
                        Text(e.when()).font(.headline).foregroundStyle(Theme.accent)
                        Text(e.starts_at.formatted(date: .complete, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                        Text(e.place).font(.subheadline)
                        if let n = e.note { Text(n).font(.subheadline).foregroundStyle(.secondary) }
                        HandleMenu(handle: e.author_handle) { Text("Posted by @\(e.author_handle)").font(.caption).foregroundStyle(.secondary) }
                        SceneChips(tags: e.scenes, mine: MyScenes.parse(scenesRaw))
                    }
                }
                Section {
                    HStack(spacing: 10) {
                        rsvpButton(e, "going", "I'm going", "checkmark.circle.fill")
                        rsvpButton(e, "maybe", "Maybe", "questionmark.circle")
                    }
                    .padding(.vertical, 4)
                    Text("\(e.going) going · \(e.maybe) maybe").font(.subheadline)
                    if let message { Text(message).font(.footnote).foregroundStyle(.orange) }
                } header: { Text("Are you in?") } footer: { Text("Only the counts are shown, never who.") }
                if e.status == "visible" { MeetTalkSection(ref: "event:\(e.id.uuidString.lowercased())", name: e.title) }
                Section {
                    Button { AppRouter.shared.drive(to: e.coordinate, name: e.title) } label: {
                        Label("Directions", systemImage: "arrow.triangle.turn.up.right.diamond.fill")
                    }
                    ShareLink(item: "\(e.title), \(e.when()) at \(e.place). On CurveCrew.") {
                        Label("Share", systemImage: "square.and.arrow.up")
                    }
                    if e.mine {
                        Button(role: .destructive) { confirmDelete = true } label: { Label("Delete my event", systemImage: "trash") }
                    } else {
                        Menu {
                            ForEach(Community.reportReasons, id: \.self) { r in
                                Button(r.capitalized) { Task { await report(e, r) } }
                            }
                        } label: { Label("Report", systemImage: "flag") }
                    }
                }
            }
            .appBackground()
            .navigationTitle(e.title)
            .navigationBarTitleDisplayMode(.inline)
            .confirmationDialog("Delete this event?", isPresented: $confirmDelete) {
                Button("Delete", role: .destructive) {
                    Task { try? await model.deleteEvent(e); dismiss() }
                }
            }
        } else {
            ContentUnavailableView("Event gone", systemImage: "calendar.badge.exclamationmark",
                                   description: Text("It was deleted or has ended."))
        }
    }

    private func rsvpButton(_ e: MeetEvent, _ answer: String, _ title: String, _ icon: String) -> some View {
        let on = e.my_answer == answer
        return Button {
            Task {
                busy = true; defer { busy = false }
                do { try await model.rsvp(e, on ? nil : answer); message = nil }
                catch { message = MeetsModel.friendly(error) }
            }
        } label: {
            Label(title, systemImage: icon).frame(maxWidth: .infinity, minHeight: 40)
        }
        .buttonStyle(.borderedProminent)
        .tint(on ? Theme.accent : .gray.opacity(0.5))
        .disabled(busy)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func report(_ e: MeetEvent, _ reason: String) async {
        do { try await model.community.report(type: "event", id: e.id, reason: reason); message = "Thanks, reported." }
        catch { message = MeetsModel.friendly(error) }
    }
}

/// Post a meet: title, place (search or your spot), time, scenes, note.
struct NewEventSheet: View {
    var model: MeetsModel
    @Environment(\.dismiss) private var dismiss
    @AppStorage(MyScenes.key) private var scenesRaw = ""
    @State private var title = ""
    @State private var placeQuery = ""
    @State private var results: [MKMapItem] = []
    @State private var place: (name: String, coord: CLLocationCoordinate2D)?
    @State private var starts = Calendar.current.date(bySettingHour: 20, minute: 0, second: 0, of: Date().addingTimeInterval(86400)) ?? Date()
    @State private var hasEnd = false
    @State private var ends = Date().addingTimeInterval(86400 + 3 * 3600)
    @State private var scenes: [CarScene] = []
    @State private var note = ""
    @State private var posting = false
    @State private var error: String?
    @State private var needsProfile = false
    @State private var locator = OneShotLocation()

    private var valid: Bool { title.trimmingCharacters(in: .whitespaces).count >= 3 && place != nil }

    var body: some View {
        NavigationStack {
            Form {
                Section("What") {
                    TextField("Title, e.g. Friday JDM night", text: $title)
                        .accessibilityIdentifier("eventTitle")
                    TextField("Details (optional): theme, rules, where to park", text: $note, axis: .vertical).lineLimit(2...5)
                }
                Section("Where") {
                    if let place {
                        HStack {
                            Label(place.name, systemImage: "mappin.circle.fill")
                            Spacer()
                            Button("Change") { self.place = nil }
                        }
                    } else {
                        HStack {
                            TextField("Search a lot, store or address", text: $placeQuery)
                                .onSubmit { Task { await search() } }
                            Button("Find") { Task { await search() } }.disabled(placeQuery.isEmpty)
                        }
                        ForEach(results, id: \.self) { item in
                            Button {
                                place = (item.name ?? placeQuery, item.placemark.coordinate); results = []
                            } label: {
                                VStack(alignment: .leading) {
                                    Text(item.name ?? "Place")
                                    Text(item.placemark.title ?? "").font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        Button { Task { await useHere() } } label: { Label("I'm there now", systemImage: "location.fill") }
                    }
                }
                Section("When") {
                    DatePicker("Starts", selection: $starts, in: Date().addingTimeInterval(-3600)...Date().addingTimeInterval(59 * 86400))
                    Toggle("Set an end time", isOn: $hasEnd)
                    if hasEnd {
                        DatePicker("Ends", selection: $ends, in: starts.addingTimeInterval(900)...starts.addingTimeInterval(12 * 3600))
                    }
                }
                Section("Who's it for") { ScenePicker(selection: $scenes) }
                Section {
                    Label("Meets only. No street racing, sideshows or takeovers.", systemImage: "hand.raised")
                    Label("Use lots where cars are welcome, and say if it's private.", systemImage: "parkingsign")
                }
                .font(.caption).foregroundStyle(.secondary)
                if let error { Text(error).foregroundStyle(.orange) }
            }
            .navigationTitle("New meet")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if posting { ProgressView() } else { Button("Post") { Task { await post() } }.disabled(!valid) }
                }
            }
            .onAppear { if scenes.isEmpty { scenes = MyScenes.parse(scenesRaw) } }
            .sheet(isPresented: $needsProfile) { ProfileSetupSheet(community: model.community) { Task { await post() } } }
        }
    }

    private func search() async {
        let req = MKLocalSearch.Request()
        req.naturalLanguageQuery = placeQuery
        if let here = await locator.fix() {
            req.region = MKCoordinateRegion(center: here.coordinate, latitudinalMeters: 80_000, longitudinalMeters: 80_000)
        }
        results = Array(((try? await MKLocalSearch(request: req).start())?.mapItems ?? []).prefix(6))
        if results.isEmpty { error = "No places found for \"\(placeQuery)\"." } else { error = nil }
    }

    private func useHere() async {
        guard let here = await locator.fix() else { error = "Couldn't get your location."; return }
        let name = placeQuery.isEmpty ? "Pinned spot" : placeQuery
        place = (name, here.coordinate)
    }

    private func post() async {
        guard let place else { return }
        posting = true; defer { posting = false }
        do {
            try await model.community.ensureSignedIn()
            guard model.community.profile != nil else { needsProfile = true; return }
            try await model.createEvent(title: title, place: place.name, at: place.coord, starts: starts,
                                        ends: hasEnd ? ends : nil, scenes: scenes, note: note)
            dismiss()
        } catch { self.error = "Couldn't post: \(MeetsModel.friendly(error))" }
    }
}
