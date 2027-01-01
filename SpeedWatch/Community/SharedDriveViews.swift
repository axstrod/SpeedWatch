import Charts
import MapKit
import SwiftUI

/// Slow is blue, fast is orange-red, the same everywhere a posted road is drawn.
enum SpeedColor {
    static func color(_ mph: Double, top: Double) -> Color {
        let f = min(1, max(0, mph / max(top, 1)))
        return Color(hue: 0.58 * (1 - f) + 0.02, saturation: 0.85, brightness: 0.98)
    }
}

/// The shape of a drive, drawn without a map: a list of live maps costs too much memory.
struct RouteTrace: View {
    let line: [[Double]]
    var speeds: [Double]?

    var body: some View {
        Canvas { ctx, size in
            let pts = Self.fit(line, in: size, inset: 16)
            guard pts.count > 1 else { return }
            let style = StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round)
            var whole = Path(); whole.addLines(pts)
            ctx.stroke(whole, with: .color(.black.opacity(0.35)), style: StrokeStyle(lineWidth: 9, lineCap: .round, lineJoin: .round))
            if let speeds, speeds.count == pts.count {
                let top = speeds.max() ?? 1
                for i in 1..<pts.count {
                    var p = Path(); p.move(to: pts[i - 1]); p.addLine(to: pts[i])
                    ctx.stroke(p, with: .color(SpeedColor.color((speeds[i - 1] + speeds[i]) / 2, top: top)), style: style)
                }
            } else {
                ctx.stroke(whole, with: .color(Theme.accent), style: style)
            }
        }
        .accessibilityHidden(true)
    }

    /// North up, shape kept, centred.
    static func fit(_ line: [[Double]], in size: CGSize, inset: CGFloat) -> [CGPoint] {
        guard let la = line.map({ $0[0] }).min(), let lb = line.map({ $0[0] }).max(),
              let na = line.map({ $0[1] }).min(), let nb = line.map({ $0[1] }).max() else { return [] }
        let k = cos((la + lb) / 2 * .pi / 180)
        let w = CGFloat(max((nb - na) * k, 1e-6)), h = CGFloat(max(lb - la, 1e-6))
        let s = min((size.width - inset * 2) / w, (size.height - inset * 2) / h)
        let ox = (size.width - w * s) / 2, oy = (size.height - h * s) / 2
        return line.map { (p: [Double]) -> CGPoint in
            let x: CGFloat = ox + CGFloat((p[1] - na) * k) * s
            let y: CGFloat = oy + CGFloat(lb - p[0]) * s
            return CGPoint(x: x, y: y)
        }
    }
}

/// What the colours of a road mean.
struct SpeedKey: View {
    var body: some View {
        HStack(spacing: 6) {
            Text("Slower")
            LinearGradient(colors: stride(from: 0.0, through: 1, by: 0.25).map { SpeedColor.color($0, top: 1) }, startPoint: .leading, endPoint: .trailing)
                .frame(width: 44, height: 5).clipShape(.capsule)
            Text("Faster")
        }
        .font(.caption2).foregroundStyle(.secondary)
        .accessibilityElement(children: .ignore).accessibilityLabel("Blue is slower, red is faster")
    }
}

/// Distance, top speed, time.
struct DriveNumbers: View {
    let drive: SharedDrive
    var body: some View {
        HStack(alignment: .top, spacing: 26) {
            stat(String(format: "%.1f", drive.miles), "miles")
            if let t = drive.topMph { stat("\(t)", "top mph") }
            if let s = drive.seconds {
                stat(Self.average(drive.miles, s), "average mph")
                stat(formatDuration(Double(s)), "time")
            }
            if drive.topMph == nil { Text("Speed not shared").font(.caption).foregroundStyle(.secondary).padding(.top, 8) }
            Spacer(minLength: 0)
        }
    }
    static func average(_ miles: Double, _ seconds: Int) -> String {
        let hours = Double(max(seconds, 1)) / 3600
        return String(format: "%.0f", miles / hours)
    }
    private func stat(_ v: String, _ l: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(v).font(Theme.instrument(21, weight: .bold)).lineLimit(1).minimumScaleFactor(0.7)
            Text(l).font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

struct PostedDriveCard: View {
    let drive: SharedDrive
    let store: DriveStore
    @State private var reporting = false
    @State private var deleting = false
    @State private var blocking = false
    @State private var notice: String?
    @State private var needsProfile = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                HandleMenu(handle: drive.handle, user: drive.author, changed: { Task { await store.reload() } }) {
                    HStack(spacing: 10) {
                        PersonAvatar(handle: drive.handle, key: drive.avatar, size: 36)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(drive.handle).font(.subheadline.weight(.semibold))
                            if let c = drive.car { Text(c).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                        }
                    }
                }
                Spacer()
                Text(feedAge(drive.createdAt)).font(.caption).foregroundStyle(.secondary)
                Menu {
                    if PeopleStore.shared.isMe(drive.author) {
                        Button("Delete from my profile", systemImage: "trash", role: .destructive) { deleting = true }
                    } else {
                        Button("Report road", systemImage: "flag") { reporting = true }
                        Button("Block \(drive.handle)", systemImage: "hand.raised", role: .destructive) { blocking = true }
                    }
                } label: { Image(systemName: "ellipsis").frame(width: 36, height: 36).contentShape(Rectangle()) }
                .accessibilityLabel("Options for this road")
            }
            .padding(.leading, 14).padding(.trailing, 6)

            NavigationLink { PostedDriveDetail(drive: drive, store: store) } label: {
                VStack(alignment: .leading, spacing: 10) {
                    RouteTrace(line: drive.line, speeds: drive.speeds)
                        .frame(height: 210).background(Theme.panel)
                        .overlay(alignment: .bottomTrailing) { if drive.speeds != nil { SpeedKey().padding(10) } }
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(verbatim: drive.title).font(.headline)
                            Spacer()
                            if drive.audience == "friends" { Label("Friends", systemImage: "person.2").font(.caption).foregroundStyle(.secondary) }
                        }
                        DriveNumbers(drive: drive)
                    }
                    .padding(.horizontal, 14)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("drive-\(drive.title)")

            if drive.status != "visible" {
                Label(drive.status == "hidden" ? "Hidden after a report, until we've looked at it" : "Being checked", systemImage: "hourglass")
                    .font(.caption).foregroundStyle(.orange).padding(.horizontal, 14)
            }
            HStack(spacing: 20) {
                Button { act { try await store.like(drive) } } label: {
                    Label("\(drive.likes)", systemImage: drive.liked ? "flame.fill" : "flame").foregroundStyle(drive.liked ? Theme.accent : Color.primary)
                }
                .accessibilityLabel("\(drive.likes) likes\(drive.liked ? ", you like this" : "")")
                NavigationLink { TalkView(ref: drive.ref, title: drive.title, mine: PeopleStore.shared.isMe(drive.author)) { store.commented(drive, count: $0) } } label: {
                    Label("\(drive.comments)", systemImage: "bubble.left")
                }
                .accessibilityLabel("\(drive.comments) comments")
            }
            .buttonStyle(.plain).font(.body.weight(.semibold)).padding(.horizontal, 14)
            if let notice { Text(notice).font(.footnote).foregroundStyle(.orange).padding(.horizontal, 14) }
        }
        .confirmationDialog("What's wrong with this road?", isPresented: $reporting, titleVisibility: .visible) {
            ForEach(Community.reportReasons, id: \.self) { r in Button(reportTitle(r)) { act { try await store.report(drive, r) } } }
        }
        .confirmationDialog("Delete this road from your profile?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { act { try await store.delete(drive) } }
        } message: { Text("The drive stays in your own history on this phone.") }
        .confirmationDialog("Block \(drive.handle)?", isPresented: $blocking, titleVisibility: .visible) {
            Button("Block", role: .destructive) { act { try await store.block(drive) } }
        }
        .sheet(isPresented: $needsProfile) { ProfileSetupSheet(community: .shared) {} }
    }

    private func act(_ f: @escaping () async throws -> Void) {
        Task {
            do {
                notice = nil
                if !PeopleStore.isDemo {
                    try await Community.shared.ensureSignedIn()
                    guard Community.shared.profile != nil else { needsProfile = true; return }
                }
                try await f()
            } catch { notice = feedProblem(error) }
        }
    }
}

/// Cards of posted roads. Goes inside a ScrollView.
struct PostedDriveList: View {
    let author: UUID?
    @State private var store: DriveStore

    init(author: UUID?) {
        self.author = author
        _store = State(initialValue: author == nil ? .shared : DriveStore(author: author))
    }

    var body: some View {
        LazyVStack(spacing: 26) {
            if let p = store.problem { Text(p).font(.subheadline).foregroundStyle(.secondary).padding() }
            ForEach(store.drives) { d in
                PostedDriveCard(drive: d, store: store).task { await store.loadMore(after: d) }
            }
            if store.loading { ProgressView().padding() }
            else if store.loaded && store.drives.isEmpty && store.problem == nil {
                Text(author == nil ? "No roads posted yet. Post one of your drives." : "No roads posted yet.")
                    .font(.subheadline).foregroundStyle(.secondary).padding(40)
            }
        }
        .padding(.vertical, 8)
        .task { await store.reload() }
        .onReceive(NotificationCenter.default.publisher(for: .drivePosted)) { _ in Task { await store.reload() } }
    }
}

extension Notification.Name { static let drivePosted = Notification.Name("CurveCrew.drivePosted") }

/// Social › Roads.
struct RoadsFeedScreen: View {
    @State private var sharing = false
    #if DEBUG
    @State private var demoPost = false
    #endif
    var body: some View {
        NavigationStack {
            FeedAgeGate {
                ScrollView { PostedDriveList(author: nil) }.refreshable { await DriveStore.shared.reload() }
            }
            .appBackground()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) { SocialPicker() }
                ToolbarItem(placement: .topBarLeading) { PeopleButton() }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Post") { sharing = true }.accessibilityLabel("Post a drive").accessibilityIdentifier("roadsPost")
                }
            }
            .sheet(isPresented: $sharing) { PickDriveSheet() }
            #if DEBUG
            .sheet(isPresented: $demoPost) { NavigationStack { PostDriveView(trip: DriveStore.demoTrip) { demoPost = false } } }
            .onAppear { demoPost = UserDefaults.standard.bool(forKey: "SWPostDemo") }
            #endif
        }
    }
}

struct PostedDriveDetail: View {
    let drive: SharedDrive
    let store: DriveStore
    @State private var at: Double?

    private var live: SharedDrive { store.drives.first { $0.id == drive.id } ?? drive }
    private var road: AreaRoad? { drive.roadID.flatMap { BayAreaRoads.shared.road($0) } }
    private var profile: [(mile: Double, mph: Double)] { drive.profile }

    var body: some View {
        List {
            Section {
                Map(initialPosition: .automatic) {
                    ForEach(Array(Self.runs(drive).enumerated()), id: \.offset) { _, r in
                        MapPolyline(coordinates: r.line).stroke(r.color, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                    }
                }
                .frame(height: 300).listRowInsets(EdgeInsets())
                .accessibilityLabel("Map of the road")
                VStack(alignment: .leading, spacing: 10) {
                    HandleMenu(handle: drive.handle, user: drive.author) {
                        HStack(spacing: 9) {
                            PersonAvatar(handle: drive.handle, key: drive.avatar, size: 32)
                            Text(drive.handle).font(.subheadline.weight(.semibold))
                            Text([drive.car, drive.when].compactMap { $0 }.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    DriveNumbers(drive: drive)
                }
            } footer: {
                Text("The start, the end and the areas around places this driver often parks are left out.")
            }
            if profile.count > 3 {
                Section {
                    speedChart
                } header: { Text("Speed along the road") } footer: {
                    Text("Average speed along each short stretch, so it can read lower than the top speed. Not a target: drive to the limit and the conditions.")
                }
            }
            if let road {
                Section { NavigationLink { AreaRoadDetail(road: road) } label: { Label(road.name, systemImage: "road.lanes.curved.right") } }
            }
            Section {
                NavigationLink { TalkView(ref: drive.ref, title: drive.title, mine: PeopleStore.shared.isMe(drive.author)) { store.commented(drive, count: $0) } } label: {
                    Label("\(live.comments) comments", systemImage: "bubble.left")
                }
                NavigationLink { LikersView(ref: drive.ref) } label: { Label("\(live.likes) likes", systemImage: "flame") }
            }
        }
        .appBackground()
        .navigationTitle(drive.title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private var speedChart: some View {
        let pts = profile
        let picked = at.flatMap { m in pts.min { abs($0.mile - m) < abs($1.mile - m) } }
        return VStack(alignment: .leading, spacing: 6) {
            Text(picked.map { String(format: "%.0f mph at mile %.1f", $0.mph, $0.mile) } ?? "Slide along the chart to read the speed")
                .font(.subheadline.weight(.semibold)).monospacedDigit()
            Chart {
                ForEach(Array(pts.enumerated()), id: \.offset) { _, p in
                    LineMark(x: .value("Miles", p.mile), y: .value("mph", p.mph))
                        .foregroundStyle(NavColor.route).interpolationMethod(.monotone)
                }
                if let picked {
                    RuleMark(x: .value("Miles", picked.mile)).foregroundStyle(.secondary)
                    PointMark(x: .value("Miles", picked.mile), y: .value("mph", picked.mph)).foregroundStyle(Theme.accent)
                }
            }
            .chartXSelection(value: $at)
            .chartXAxisLabel("miles").chartYAxisLabel("mph")
            .frame(height: 180)
            .accessibilityLabel("Speed along the road, top \(drive.topMph ?? 0) miles per hour")
        }
        .padding(.vertical, 6)
    }

    /// Stretches of about the same speed, so the map needs few lines.
    static func runs(_ d: SharedDrive) -> [(line: [CLLocationCoordinate2D], color: Color)] {
        let c = d.line.map { CLLocationCoordinate2D(latitude: $0[0], longitude: $0[1]) }
        guard let s = d.speeds, s.count == c.count, let top = s.max(), top > 0 else { return [(c, Theme.accent)] }
        func band(_ i: Int) -> Int { min(5, Int(s[i] / top * 6)) }
        var out: [(line: [CLLocationCoordinate2D], color: Color)] = [], from = 0
        for i in c.indices.dropFirst() where i == c.count - 1 || band(i) != band(from) {
            let mph: Double = (Double(band(from)) + 0.5) / 6 * top
            out.append((line: Array(c[from...i]), color: SpeedColor.color(mph, top: top)))
            from = i
        }
        return out
    }
}

// MARK: - Posting

/// Recent drives to pick from.
struct PickDriveSheet: View {
    var history: HistoryStore = .shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            let trips = history.trips.filter { $0.kind != .aircraft && $0.path.count > 1 && $0.miles >= 2 }.sorted { $0.start > $1.start }.prefix(60)
            List(Array(trips)) { t in
                NavigationLink { PostDriveView(trip: t) { dismiss() } } label: { TripRow(trip: t) }
            }
            .overlay {
                if trips.isEmpty {
                    ContentUnavailableView("No drives to post yet", systemImage: "road.lanes.curved.right",
                                           description: Text("Record a drive of a few miles, then post it here."))
                }
            }
            .appBackground()
            .navigationTitle("Post a drive").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}

/// "Post to my profile" row for a saved drive.
struct PostDriveSection: View {
    let trip: TripRecord
    @State private var open = false
    var body: some View {
        if trip.kind != .aircraft, trip.path.count > 1, trip.miles >= 2, !AgeCheck.shared.isUnder13 {
            Section {
                Button { open = true } label: { Label("Post to my profile", systemImage: "square.and.arrow.up.on.square") }
                    .accessibilityIdentifier("postThisDrive")
                    .sheet(isPresented: $open) {
                        NavigationStack {
                            PostDriveView(trip: trip) { open = false }
                                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { open = false } } }
                        }
                    }
            } footer: { Text("You choose who sees it and whether it shows your speed.") }
        }
    }
}

/// What will be shown, then the notice before every single post.
struct PostDriveView: View {
    let trip: TripRecord
    var done: () -> Void
    @State private var cut: DriveCut.Result?
    @State private var ready = false
    @State private var road: AreaRoad?
    @State private var title = ""
    @State private var friendsOnly = false
    @AppStorage("postDriveSpeed") private var speed = true
    @State private var warning = false
    @State private var posting = false
    @State private var needsProfile = false
    @State private var problem: String?

    private var car: String? { HistoryStore.shared.vehicle(id: trip.vehicleID)?.feedName }
    private var minor: Bool { AgeCheck.shared.isMinor }
    private var top: Int { Int(min(200, max(trip.maxSpeedMph, cut?.speeds?.max() ?? 0)).rounded()) }
    private var showsSpeed: Bool { speed && cut?.speeds != nil }

    var body: some View {
        FeedAgeGate { form }
            .appBackground()
            .navigationTitle("Post this drive")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(posting)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    if posting { ProgressView() } else {
                        Button("Post") { warning = true }.disabled(cut == nil || title.trimmingCharacters(in: .whitespaces).count < 2)
                            .accessibilityIdentifier("driveSend")
                    }
                }
            }
            .task {
                guard !ready else { return }
                let t = trip, all = HistoryStore.shared.trips
                let c = await Task.detached { DriveCut.cut(t, trips: all) }.value
                cut = c
                road = c.flatMap { DriveCut.road($0.line) }
                if title.isEmpty { title = road?.name ?? "\(trip.start.formatted(.dateTime.weekday(.wide))) \(trip.kind.tripNoun)" }
                ready = true
            }
            .alert("Before you post", isPresented: $warning) {
                if showsSpeed {
                    Button("Post with speed") { Task { await post(speed: true) } }
                    Button("Post without speed") { Task { await post(speed: false) } }
                } else {
                    Button("Post") { Task { await post(speed: false) } }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(Self.disclosure(speed: showsSpeed, top: top, friendsOnly: friendsOnly || minor))
            }
            .sheet(isPresented: $needsProfile) { ProfileSetupSheet(community: .shared) { warning = true } }
    }

    /// Shown before every post, never skippable (John, 2026-12-30).
    nonisolated static func disclosure(speed: Bool, top: Int, friendsOnly: Bool) -> String {
        let who = friendsOnly ? "Your friends" : "Everyone in CurveCrew"
        guard speed else {
            return "\(who) can see this road, the date and your car. Speed and time stay off. The start, the end and places you often park are cut out. Anyone who sees it can save it."
        }
        return "\(who) can see this road, the date, your car, your speed along it and your top speed of \(top) mph. Anyone who sees it can save it, and police, insurers or a court could ask for it or use it. CurveCrew doesn't rank speed. Always follow the speed limit."
    }

    @ViewBuilder private var form: some View {
        if !ready { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
        else if let cut {
            Form {
                Section {
                    RouteTrace(line: cut.line, speeds: showsSpeed ? cut.speeds : nil).frame(height: 200).listRowInsets(EdgeInsets())
                    LabeledContent("Distance shown", value: String(format: "%.1f of %.1f mi", cut.miles, trip.miles))
                } footer: {
                    Text("This is what others see. The start, the end and at least half a mile around places you often park are cut out.")
                }
                Section {
                    Toggle("Show my speed", isOn: $speed).disabled(cut.speeds == nil).accessibilityIdentifier("driveSpeed")
                    if showsSpeed {
                        LabeledContent("Top speed", value: "\(top) mph")
                    }
                } footer: {
                    Text(cut.speeds == nil ? "This drive was recorded without times, so there's no speed to show."
                         : "Off: no speed, top speed or drive time is sent at all.")
                }
                Section {
                    TextField("Title", text: $title).accessibilityIdentifier("driveTitle")
                        .onChange(of: title) { _, t in if t.count > 80 { title = String(t.prefix(80)) } }
                    if let car, !car.isEmpty { LabeledContent("Car", value: car) }
                    if minor { LabeledContent("Who can see it", value: "Friends") } else {
                        Picker("Who can see it", selection: $friendsOnly) { Text("Everyone").tag(false); Text("Friends").tag(true) }
                    }
                } footer: { if minor { Text("Under 18, posted drives go to friends only.") } }
                if let problem { Text(problem).foregroundStyle(.orange) }
            }
        } else {
            ContentUnavailableView("Too short to post", systemImage: "scissors",
                                   description: Text("After cutting out the start, the end and places you often park, less than a mile is left. Longer drives work."))
        }
    }

    private func post(speed: Bool) async {
        guard let cut, !posting else { return }
        posting = true; defer { posting = false }
        do {
            if !PeopleStore.isDemo {
                try await Community.shared.ensureSignedIn()
                guard Community.shared.profile != nil else { needsProfile = true; return }
            }
            let d = DriveStore.Draft(trip: trip, cut: cut, title: title.trimmingCharacters(in: .whitespaces), road: road, car: car,
                                     audience: friendsOnly || minor ? "friends" : "everyone")
            if !PeopleStore.isDemo { try await DriveStore.shared.share(d, speed: speed) }
            NotificationCenter.default.post(name: .drivePosted, object: nil)
            done()
        } catch { problem = feedProblem(error) }
    }
}
