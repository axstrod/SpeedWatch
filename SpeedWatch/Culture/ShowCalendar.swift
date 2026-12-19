import CoreLocation
import EventKit
import EventKitUI
import MapKit
import Observation
import SwiftUI

/// What kind of event a calendar entry is.
enum ShowKind: String, Codable, CaseIterable, Identifiable {
    case show, coffee, track, cruise, drift, autocross, drags
    var id: Self { self }
    var title: String {
        switch self {
        case .show: "Car show"
        case .coffee: "Cars & Coffee"
        case .track: "Track day"
        case .cruise: "Cruise night"
        case .drift: "Drift day"
        case .autocross: "Autocross"
        case .drags: "Drag racing (at the strip)"
        }
    }
    var plural: String {
        switch self {
        case .show: "Shows"
        case .coffee: "Cars & Coffee"
        case .track: "Track days"
        case .cruise: "Cruise nights"
        case .drift: "Drifting"
        case .autocross: "Autocross"
        case .drags: "Drag strip"
        }
    }
    var icon: String {
        switch self {
        case .show: "trophy"
        case .coffee: "cup.and.saucer"
        case .track: "flag.checkered"
        case .cruise: "moon.stars"
        case .drift: "tirepressure"
        case .autocross: "point.topleft.down.to.point.bottomright.curvepath"
        case .drags: "road.lanes"
        }
    }
}

/// When a listed event happens. Weekdays use Calendar numbering (1 Sunday … 7 Saturday).
enum ShowRule: Codable, Hashable {
    /// The nth weekday of the month (nth -1 = last), optionally only in some months.
    case monthly(nth: Int, weekday: Int, months: [Int]?)
    case weekly(weekday: Int, months: [Int]?)
    /// One day or a run of days ("yyyy-MM-dd").
    case dates(first: String, last: String)

    private enum K: String, CodingKey { case type, nth, weekday, months, first, last }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        switch try c.decode(String.self, forKey: .type) {
        case "monthly":
            self = .monthly(nth: try c.decode(Int.self, forKey: .nth), weekday: try c.decode(Int.self, forKey: .weekday),
                            months: try c.decodeIfPresent([Int].self, forKey: .months))
        case "weekly":
            self = .weekly(weekday: try c.decode(Int.self, forKey: .weekday), months: try c.decodeIfPresent([Int].self, forKey: .months))
        default:
            let first = try c.decode(String.self, forKey: .first)
            self = .dates(first: first, last: try c.decodeIfPresent(String.self, forKey: .last) ?? first)
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: K.self)
        switch self {
        case .monthly(let n, let w, let m):
            try c.encode("monthly", forKey: .type); try c.encode(n, forKey: .nth); try c.encode(w, forKey: .weekday)
            try c.encodeIfPresent(m, forKey: .months)
        case .weekly(let w, let m):
            try c.encode("weekly", forKey: .type); try c.encode(w, forKey: .weekday); try c.encodeIfPresent(m, forKey: .months)
        case .dates(let f, let l):
            try c.encode("dates", forKey: .type); try c.encode(f, forKey: .first); try c.encode(l, forKey: .last)
        }
    }

    /// "3rd Saturday monthly", "Every Sunday", "Mar 20–21".
    func describe(calendar: Calendar = .current) -> String {
        let names = calendar.weekdaySymbols
        func months(_ m: [Int]?) -> String {
            guard let m, let a = m.min(), let b = m.max(), m.count < 12 else { return "" }
            let s = calendar.shortMonthSymbols
            return ", \(s[a - 1])–\(s[b - 1])"
        }
        switch self {
        case .monthly(let n, let w, let m):
            let ord = n == -1 ? "Last" : ["1st", "2nd", "3rd", "4th", "5th"][max(0, min(4, n - 1))]
            return "\(ord) \(names[w - 1]) monthly" + months(m)
        case .weekly(let w, let m):
            return "Every \(names[w - 1])" + months(m)
        case .dates(let f, let l):
            guard let a = ShowRule.day(f, calendar: calendar), let b = ShowRule.day(l, calendar: calendar) else { return f }
            let df = DateFormatter(); df.calendar = calendar; df.dateFormat = "MMM d"
            if f == l { return df.string(from: a) }
            let sameMonth = calendar.component(.month, from: a) == calendar.component(.month, from: b)
            let end = sameMonth ? String(calendar.component(.day, from: b)) : df.string(from: b)
            return "\(df.string(from: a))–\(end)"
        }
    }

    var recurring: Bool { if case .dates = self { false } else { true } }

    static func day(_ s: String, calendar: Calendar = .current) -> Date? {
        let p = s.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: p[0], month: p[1], day: p[2]))
    }

    /// Whether the rule has an event starting on `day` (any time that day).
    func starts(on day: Date, calendar: Calendar = .current) -> Bool {
        let wd = calendar.component(.weekday, from: day)
        let month = calendar.component(.month, from: day)
        switch self {
        case .weekly(let w, let m):
            return wd == w && (m?.contains(month) ?? true)
        case .monthly(let n, let w, let m):
            guard wd == w, m?.contains(month) ?? true else { return false }
            if n == -1 {
                guard let next = calendar.date(byAdding: .day, value: 7, to: day) else { return false }
                return calendar.component(.month, from: next) != month
            }
            return (calendar.component(.day, from: day) - 1) / 7 + 1 == n
        case .dates(let f, _):
            guard let a = ShowRule.day(f, calendar: calendar) else { return false }
            return calendar.isDate(a, inSameDayAs: day)
        }
    }

    /// Days the event lasts (multi-day shows and track weekends).
    var days: Int {
        guard case .dates(let f, let l) = self, let a = ShowRule.day(f), let b = ShowRule.day(l) else { return 1 }
        return max(1, (Calendar.current.dateComponents([.day], from: a, to: b).day ?? 0) + 1)
    }
}

/// One listed event (bundled, or submitted by someone and approved).
struct CarShow: Codable, Identifiable, Hashable {
    var id: String
    var kind: ShowKind
    var name: String
    var venue: String
    var address: String?
    var lat: Double
    var lng: Double
    var rule: ShowRule
    /// "08:00" local time.
    var start: String
    var end: String?
    var organizer: String?
    var url: String?
    var cost: String?
    var note: String?
    /// Set for events people posted (report and delete apply).
    var serverID: UUID?
    var author: UUID?
    var authorHandle: String?
    var pending = false

    enum CodingKeys: String, CodingKey { case id, kind, name, venue, address, lat, lng, rule, start, end, organizer, url, cost, note }

    var coordinate: CLLocationCoordinate2D { .init(latitude: lat, longitude: lng) }
    var city: String {
        guard let a = address else { return venue }
        let parts = a.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count >= 2, let last = parts.last else { return venue }
        return last.hasPrefix("CA") ? parts[parts.count - 2] : last
    }

    static func minutes(_ hhmm: String?) -> Int? {
        guard let p = hhmm?.split(separator: ":").compactMap({ Int($0) }), p.count == 2 else { return nil }
        return p[0] * 60 + p[1]
    }
}

/// A dated instance of an event, for the feed.
struct ShowOccurrence: Identifiable, Hashable {
    var show: CarShow
    var start: Date
    var end: Date
    var id: String { "\(show.id)@\(Int(start.timeIntervalSince1970))" }
}

/// Builds the dated feed from the rules.
enum ShowSchedule {
    static func occurrences(_ shows: [CarShow], from: Date, days: Int, calendar: Calendar = .current) -> [ShowOccurrence] {
        let today = calendar.startOfDay(for: from)
        var out: [ShowOccurrence] = []
        for i in 0..<days {
            guard let day = calendar.date(byAdding: .day, value: i, to: today) else { continue }
            for s in shows where s.rule.starts(on: day, calendar: calendar) {
                let startMin = CarShow.minutes(s.start) ?? 8 * 60
                let endMin = CarShow.minutes(s.end) ?? (startMin + 180)
                let start = day.addingTimeInterval(TimeInterval(startMin * 60))
                let lastDay = calendar.date(byAdding: .day, value: s.rule.days - 1, to: day) ?? day
                let end = lastDay.addingTimeInterval(TimeInterval(endMin * 60))
                if end > from { out.append(ShowOccurrence(show: s, start: start, end: end)) }
            }
        }
        return out.sorted { $0.start == $1.start ? $0.show.name < $1.show.name : $0.start < $1.start }
    }
}

/// Server row for events people post (migration 0010).
struct CarShowRow: Codable {
    struct Author: Codable { var handle: String }
    var id: UUID
    var author: UUID
    var kind: String
    var name: String
    var venue: String
    var address: String?
    var lat: Double
    var lng: Double
    var starts_at: Date
    var ends_at: Date?
    var url: String?
    var cost: String?
    var note: String?
    var status: String
    var profiles: Author?

    func show(calendar: Calendar = .current) -> CarShow {
        let df = DateFormatter(); df.calendar = calendar; df.dateFormat = "yyyy-MM-dd"
        let tf = DateFormatter(); tf.calendar = calendar; tf.dateFormat = "HH:mm"
        let end = ends_at ?? starts_at.addingTimeInterval(3 * 3600)
        var s = CarShow(id: "u-\(id.uuidString.lowercased())", kind: ShowKind(rawValue: kind) ?? .show, name: name, venue: venue,
                        address: address, lat: lat, lng: lng,
                        rule: .dates(first: df.string(from: starts_at), last: df.string(from: end)),
                        start: tf.string(from: starts_at), end: tf.string(from: end),
                        organizer: nil, url: url, cost: cost, note: note)
        s.serverID = id; s.author = author; s.authorHandle = profiles?.handle; s.pending = status != "visible"
        return s
    }
}

@MainActor
@Observable
final class ShowStore {
    static let shared = ShowStore()
    private(set) var bundled: [CarShow] = []
    private(set) var posted: [CarShow] = []
    private(set) var updated = ""
    private(set) var problem: String?
    private(set) var loading = false
    var community: Community { .shared }

    init() {
        struct File: Codable { var updated: String; var shows: [CarShow] }
        if let url = Bundle.main.url(forResource: "shows.bayarea", withExtension: "json"),
           let data = try? Data(contentsOf: url),
           let f = try? JSONDecoder().decode(File.self, from: data) {
            bundled = f.shows
            updated = f.updated
        }
        print("SpeedWatch SHOWS loaded \(bundled.count) listed events"); fflush(stdout)
    }

    var all: [CarShow] { bundled + posted }

    func upcoming(from now: Date = Date(), days: Int = 120) -> [ShowOccurrence] {
        ShowSchedule.occurrences(all, from: now, days: days)
    }

    func load() async {
        loading = true
        defer { loading = false }
        do {
            try await community.ensureSignedIn()
            let since = ISO8601DateFormatter().string(from: Date().addingTimeInterval(-86_400))
            let data = try await community.api.rest("car_shows?select=id,author,kind,name,venue,address,lat,lng,starts_at,ends_at,url,cost,note,status,profiles(handle)&starts_at=gte.\(since)&order=starts_at.asc&limit=200")
            posted = try Community.decoder.decode([CarShowRow].self, from: data).map { $0.show() }
            problem = nil
        } catch SupabaseError.http(let code, _) where code == 404 {
            problem = "Posting events switches on once the server update is in. The listed events below still work."
        } catch {
            problem = (error as NSError).domain == NSURLErrorDomain ? "You're offline. Showing the listed events." : nil
        }
    }

    func submit(kind: ShowKind, name: String, venue: String, address: String, at c: CLLocationCoordinate2D,
                start: Date, end: Date, url: String, cost: String, note: String) async throws {
        try await community.ensureSignedIn()
        let iso = ISO8601DateFormatter()
        var row: [String: Any] = ["kind": kind.rawValue, "name": String(name.prefix(80)), "venue": String(venue.prefix(80)),
                                  "lat": c.latitude, "lng": c.longitude,
                                  "starts_at": iso.string(from: start), "ends_at": iso.string(from: max(end, start))]
        if !address.isEmpty { row["address"] = String(address.prefix(160)) }
        let u = url.trimmingCharacters(in: .whitespaces)
        if u.hasPrefix("https://") { row["url"] = String(u.prefix(300)) }
        if !cost.isEmpty { row["cost"] = String(cost.prefix(40)) }
        if !note.isEmpty { row["note"] = String(note.prefix(300)) }
        _ = try await community.api.rest("car_shows", method: "POST", json: row)
        await load()
    }

    func delete(_ s: CarShow) async throws {
        guard let id = s.serverID else { return }
        _ = try await community.api.rest("car_shows?id=eq.\(id)", method: "DELETE")
        await load()
    }
}

// MARK: - Views

/// Meets > Shows, Cars & Coffee and track days.
struct ShowCalendarScreen: View {
    var store: ShowStore = .shared
    @State private var filter: ShowKind?
    @State private var here: CLLocation?
    @State private var locator = OneShotLocation()
    @State private var submitting = false
    @State private var nearOnly = false

    private var items: [ShowOccurrence] {
        store.upcoming().filter { o in
            (filter == nil || o.show.kind == filter) && (!nearOnly || (miles(o.show) ?? 0) <= 50)
        }
    }

    private struct DayGroup: Identifiable {
        var day: Date
        var items: [ShowOccurrence]
        var id: Date { day }
    }

    private var grouped: [DayGroup] {
        let cal = Calendar.current
        let d = Dictionary(grouping: items) { cal.startOfDay(for: $0.start) }
        return d.keys.sorted().map { DayGroup(day: $0, items: d[$0] ?? []) }
    }

    private func miles(_ s: CarShow) -> Double? {
        here.map { $0.distance(from: CLLocation(latitude: s.lat, longitude: s.lng)) / 1609.344 }
    }

    var body: some View {
        List {
            Section {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        chip(nil, "All")
                        ForEach(ShowKind.allCases) { k in chip(k, k.plural) }
                    }
                    .padding(.vertical, 2)
                }
                Toggle("Within 50 miles", isOn: $nearOnly).disabled(here == nil)
                if let p = store.problem { Text(p).font(.footnote).foregroundStyle(.secondary) }
            }
            if grouped.isEmpty {
                Text("Nothing on in the next four months for this filter.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            ForEach(grouped) { g in
                Section {
                    ForEach(g.items) { o in
                        NavigationLink { ShowDetailView(occurrence: o, store: store) } label: {
                            ShowRow(occurrence: o, miles: miles(o.show))
                        }
                        .accessibilityIdentifier("show-\(o.show.id)")
                    }
                } header: {
                    Text(Self.dayHeader(g.day))
                }
            }
            Section {
                Button { submitting = true } label: { Label("Add an event", systemImage: "plus.circle.fill") }
                    .accessibilityIdentifier("submitShow")
            } footer: {
                Text("Listed events come from organizers' public calendars (updated \(store.updated)). Times and dates change, and track-day dates are preliminary: check the organizer's page before you go.")
            }
        }
        .appBackground()
        .navigationTitle("Shows & track days")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $submitting) { SubmitShowSheet(store: store) }
        .refreshable { await store.load() }
        .task {
            await store.load()
            here = await locator.fix()
        }
        .onAppear {
            print("SpeedWatch SHOWS upcoming=\(store.upcoming().count)"); fflush(stdout)
        }
    }

    private func chip(_ k: ShowKind?, _ title: String) -> some View {
        let on = filter == k
        return Button { filter = k } label: {
            Text(title)
                .font(.subheadline.weight(on ? .semibold : .regular))
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(on ? Theme.accent : Color.primary.opacity(0.07), in: Capsule())
                .foregroundStyle(on ? Color.black : Color.primary)
        }
        .buttonStyle(.plain)
    }

    static func dayHeader(_ d: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(d) { return "Today" }
        if cal.isDateInTomorrow(d) { return "Tomorrow" }
        return d.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
    }
}

/// Date stub plus name, place, time.
struct ShowRow: View {
    let occurrence: ShowOccurrence
    var miles: Double?

    var body: some View {
        let s = occurrence.show
        HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 0) {
                Text(occurrence.start.formatted(.dateTime.month(.abbreviated)).uppercased())
                    .font(Theme.label(.caption2)).foregroundStyle(Theme.accent)
                Text(occurrence.start.formatted(.dateTime.day()))
                    .font(Theme.instrument(22, weight: .bold))
                Text(occurrence.start.formatted(.dateTime.weekday(.abbreviated)).uppercased())
                    .font(Theme.label(.caption2)).foregroundStyle(.secondary)
            }
            .frame(width: 44)
            .padding(.vertical, 4)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Theme.panelStroke))
            VStack(alignment: .leading, spacing: 3) {
                Text(s.name).font(.headline).lineLimit(2)
                Text("\(s.venue) · \(s.city)").font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                HStack(spacing: 8) {
                    Label(s.kind.title, systemImage: s.kind.icon)
                    Text(timeText)
                    if let m = miles { Text(Units.distance(m * 1609.344)) }
                }
                .font(.caption).foregroundStyle(.secondary)
                if s.pending {
                    Label("Waiting for review", systemImage: "hourglass").font(.caption2).foregroundStyle(.orange)
                }
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    private var timeText: String {
        let o = occurrence
        let days = o.show.rule.days
        let t = "\(o.start.formatted(date: .omitted, time: .shortened))–\(o.end.formatted(date: .omitted, time: .shortened))"
        return days > 1 ? "\(days) days · from \(o.start.formatted(date: .omitted, time: .shortened))" : t
    }
}

struct ShowDetailView: View {
    let occurrence: ShowOccurrence
    var store: ShowStore
    @State private var addToCalendar = false
    @State private var reporting = false
    @State private var message: String?
    @Environment(\.dismiss) private var dismiss

    private var show: CarShow { occurrence.show }
    private var mine: Bool {
        guard let a = show.author else { return false }
        return a.uuidString.lowercased() == store.community.api.session?.userID.lowercased()
    }

    var body: some View {
        List {
            Section {
                Map(initialPosition: .region(MKCoordinateRegion(center: show.coordinate, latitudinalMeters: 1600, longitudinalMeters: 1600))) {
                    Marker(show.venue, systemImage: show.kind.icon, coordinate: show.coordinate).tint(Theme.accent)
                }
                .frame(height: 170)
                .listRowInsets(EdgeInsets())
                VStack(alignment: .leading, spacing: 6) {
                    Label(show.kind.title.uppercased(), systemImage: show.kind.icon)
                        .font(Theme.label(.caption)).foregroundStyle(Theme.accent)
                    Text(show.name).font(.title3.weight(.bold))
                    if let n = show.note { Text(n).font(.subheadline).foregroundStyle(.secondary) }
                }
                .padding(.vertical, 4)
            }
            Section {
                row("When", occurrence.start.formatted(.dateTime.weekday(.wide).month(.wide).day()) + ", " + timeRange)
                if show.rule.recurring { row("Repeats", show.rule.describe()) }
                row("Where", show.venue)
                if let a = show.address { row("Address", a) }
                if let c = show.cost { row("Entry", c) }
                if let o = show.organizer { row("Run by", o) }
                if let h = show.authorHandle { row("Posted by", "@\(h)") }
            }
            Section {
                Button { AppRouter.shared.drive(to: show.coordinate, name: show.venue) } label: {
                    Label("Directions", systemImage: "arrow.triangle.turn.up.right.diamond.fill")
                }
                Button { addToCalendar = true } label: { Label("Add to Calendar", systemImage: "calendar.badge.plus") }
                    .accessibilityIdentifier("showAddCalendar")
                if let u = show.url, let url = URL(string: u) {
                    Link(destination: url) { Label("Organizer's page", systemImage: "safari") }
                }
                ShareLink(item: shareText) { Label("Send to the group chat", systemImage: "square.and.arrow.up") }
            }
            if show.serverID != nil {
                Section {
                    if mine {
                        Button("Delete this event", role: .destructive) {
                            Task { try? await store.delete(show); dismiss() }
                        }
                    } else {
                        Button("Report", systemImage: "flag") { reporting = true }
                        if let a = show.author {
                            Button("Block poster", systemImage: "hand.raised", role: .destructive) {
                                Task { try? await store.community.block(a); await store.load(); dismiss() }
                            }
                        }
                    }
                    if let message { Text(message).font(.footnote).foregroundStyle(.secondary) }
                }
            }
        }
        .appBackground()
        .navigationTitle(show.kind.title)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $addToCalendar) {
            CalendarEventSheet(title: show.name, start: occurrence.start, end: occurrence.end,
                               location: show.address ?? show.venue, notes: show.note, url: show.url.flatMap(URL.init(string:)))
                .ignoresSafeArea()
        }
        .confirmationDialog("Why are you reporting this event?", isPresented: $reporting, titleVisibility: .visible) {
            ForEach(Community.reportReasons, id: \.self) { r in
                Button(r.capitalized) {
                    Task {
                        if let id = show.serverID { try? await store.community.report(type: "show", id: id, reason: r) }
                        message = "Thanks. Reported."
                    }
                }
            }
        }
    }

    private var timeRange: String {
        "\(occurrence.start.formatted(date: .omitted, time: .shortened))–\(occurrence.end.formatted(date: .omitted, time: .shortened))"
            + (show.rule.days > 1 ? " (\(show.rule.days) days)" : "")
    }

    private var shareText: String {
        var t = "\(show.name)\n\(occurrence.start.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())), \(timeRange)\n\(show.venue)"
        if let a = show.address { t += ", \(a)" }
        if let u = show.url { t += "\n\(u)" }
        return t
    }

    private func row(_ k: String, _ v: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(k).foregroundStyle(.secondary).frame(width: 84, alignment: .leading)
            Text(v)
        }
        .font(.subheadline)
    }
}

/// Apple's add-event screen. On iOS 17 it runs outside the app, so it needs no
/// calendar permission.
struct CalendarEventSheet: UIViewControllerRepresentable {
    let title: String
    let start: Date
    let end: Date
    var location: String?
    var notes: String?
    var url: URL?
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> EKEventEditViewController {
        let store = EKEventStore()
        let vc = EKEventEditViewController()
        vc.eventStore = store
        let ev = EKEvent(eventStore: store)
        ev.title = title
        ev.startDate = start
        ev.endDate = end
        ev.location = location
        ev.notes = notes
        ev.url = url
        vc.event = ev
        vc.editViewDelegate = context.coordinator
        return vc
    }

    func updateUIViewController(_ vc: EKEventEditViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(done: { dismiss() }) }

    final class Coordinator: NSObject, EKEventEditViewDelegate {
        let done: () -> Void
        init(done: @escaping () -> Void) { self.done = done }
        func eventEditViewController(_ controller: EKEventEditViewController, didCompleteWith action: EKEventEditViewAction) {
            done()
        }
    }
}

/// Post an event (goes to review, auto-approved on the test server).
struct SubmitShowSheet: View {
    var store: ShowStore
    @Environment(\.dismiss) private var dismiss
    @State private var kind: ShowKind = .coffee
    @State private var name = ""
    @State private var venue = ""
    @State private var address = ""
    @State private var start = Calendar.current.date(bySettingHour: 8, minute: 0, second: 0,
                                                     of: Calendar.current.date(byAdding: .day, value: 2, to: Date()) ?? Date()) ?? Date()
    @State private var hours = 3.0
    @State private var url = ""
    @State private var cost = ""
    @State private var note = ""
    @State private var error: String?
    @State private var saving = false
    @State private var needsProfile = false

    private var ok: Bool { name.count >= 3 && venue.count >= 2 && address.count >= 5 }

    var body: some View {
        NavigationStack {
            Form {
                Picker("Type", selection: $kind) {
                    ForEach(ShowKind.allCases) { Text($0.title).tag($0) }
                }
                Section("Event") {
                    TextField("Name, e.g. Sunday Euro Coffee", text: $name)
                    TextField("Venue, e.g. Peet's lot", text: $venue)
                    TextField("Street address, city", text: $address)
                        .textContentType(.fullStreetAddress)
                }
                Section("When") {
                    DatePicker("Starts", selection: $start, in: Date()..., displayedComponents: [.date, .hourAndMinute])
                    Stepper(String(format: "Runs %.1f hours", hours), value: $hours, in: 0.5...72, step: 0.5)
                }
                Section {
                    TextField("Organizer link (https://)", text: $url)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    TextField("Entry, e.g. Free, $20 per car", text: $cost)
                    TextField("Notes (optional)", text: $note, axis: .vertical).lineLimit(1...3)
                } footer: {
                    Text("Public events only. No takeovers, street races or private addresses: those get removed and the account blocked.")
                }
                if let error { Text(error).foregroundStyle(.orange) }
            }
            .navigationTitle("Add an event")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if saving { ProgressView() } else { Button("Post") { Task { await post() } }.disabled(!ok) }
                }
            }
            .sheet(isPresented: $needsProfile) { ProfileSetupSheet(community: store.community) { Task { await post() } } }
        }
    }

    private func post() async {
        saving = true
        defer { saving = false }
        do {
            try await store.community.ensureSignedIn()
            guard store.community.profile != nil else { needsProfile = true; return }
            let marks = try await CLGeocoder().geocodeAddressString(address)
            guard let c = marks.first?.location?.coordinate else { error = "Couldn't find that address."; return }
            try await store.submit(kind: kind, name: name, venue: venue, address: address, at: c,
                                   start: start, end: start.addingTimeInterval(hours * 3600), url: url, cost: cost, note: note)
            dismiss()
        } catch SupabaseError.http(let code, _) where code == 404 {
            error = "Posting events switches on once the server update is in."
        } catch {
            self.error = "Couldn't post: \(error.localizedDescription)"
        }
    }
}
