import MapKit
import SwiftUI

struct CoursesDestination: Hashable {}

/// Twisties > Custom drives: make one, your saved ones, and published ones near you.
struct CoursesScreen: View {
    let origin: CLLocationCoordinate2D
    @State private var store = CourseStore.shared
    @State private var boards = CourseBoards.shared
    #if DEBUG
    @State private var debug: String?
    #endif

    var body: some View {
        List {
            Section {
                NavigationLink { MakeCourseGate(origin: origin, hasRoom: hasRoom) } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "plus.circle.fill").font(.title2).foregroundStyle(Theme.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Make a drive").font(.headline)
                            Text("Drop two or more pins on the map.").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if !hasRoom { PremiumCrown() }
                    }
                }
                .accessibilityIdentifier("newCourse")
            } footer: {
                Text("Driving published drives is free. So are your first \(CourseMath.freeDrives) drives, saved and published. Premium adds more.")
            }
            if !store.records.isEmpty {
                Section("Your drives") {
                    ForEach(store.records.sorted { $0.createdAt > $1.createdAt }) { c in
                        NavigationLink { CourseDetailView(source: .saved(c.id), origin: origin) } label: { savedRow(c) }
                    }
                }
            }
            Section {
                if let p = boards.problem {
                    Text(p).font(.footnote).foregroundStyle(.secondary)
                } else if !boards.loaded {
                    HStack { ProgressView(); Text("Loading…").foregroundStyle(.secondary) }
                } else if boards.feed.isEmpty {
                    Text("Nobody has published a drive near you yet. Yours could be the first.").foregroundStyle(.secondary)
                }
                ForEach(boards.feed) { p in
                    NavigationLink { CourseDetailView(source: .published(p), origin: origin) } label: { PublishedCourseRow(course: p) }
                        .accessibilityIdentifier("publishedCourse")
                }
            } header: { Text("Published near you") } footer: {
                Text("A course record goes to the smoothest run, never the fastest. Runs with speeding don't count.")
            }
        }
        .appBackground()
        .navigationTitle("Custom drives")
        .navigationBarTitleDisplayMode(.inline)
        .task { await refresh() }
        .refreshable { await refresh() }
        #if DEBUG
        .navigationDestination(item: $debug) { d in
            if d == "builder" { CourseBuilderScreen(origin: origin) }
            else { CourseDetailView(source: .published(CourseBoards.demoFeed[0]), origin: origin) }
        }
        .onAppear {
            // CI: -SWCourses list | detail | builder
            if let d = UserDefaults.standard.string(forKey: "SWCourses"), d != "list", d != "drive", debug == nil { debug = d }
        }
        // CI: -SWCourses drive guides through the demo drive while the simulator moves along it.
        .task {
            guard UserDefaults.standard.string(forKey: "SWCourses") == "drive", !CourseSession.shared.isOn else { return }
            let c = CourseBoards.demoCourse
            guard let here = await OneShotLocation().fix(), let plan = await CourseRouter.plan(c, from: here.coordinate) else {
                print("SpeedWatch COURSE no plan"); fflush(stdout); return
            }
            print("SpeedWatch COURSE plan legs=\(plan.legs.count) covered=\(plan.covered)"); fflush(stdout)
            CourseSession.shared.drive(c, legs: plan.legs, post: false)
            // The test Macs' simulated graphics give out on a long moving map, which ends
            // the app. So the whole run is driven from another tab, back on the map at the end.
            guard UserDefaults.standard.bool(forKey: "SWCoursesNoMap") else { return }
            Task { @MainActor in
                AppRouter.shared.tab = .garage
                while CourseSession.shared.isOn {
                    if case .done = CourseSession.shared.phase { break }
                    try? await Task.sleep(for: .seconds(1))
                }
                AppRouter.shared.tab = .drive
            }
        }
        #endif
    }

    private var hasRoom: Bool { store.records.count < CourseMath.freeDrives }

    private func refresh() async {
        await boards.send()
        await boards.load(near: origin)
    }

    private func savedRow(_ c: Course) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(c.name).font(.headline)
            Text(String(format: "%.1f mi", c.miles) + " · \(c.pins.count) pins · \(c.serverID == nil ? "only on this phone" : "published")")
                .font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

struct PublishedCourseRow: View {
    let course: PublishedCourse

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(course.name).font(.headline).lineLimit(2)
                Text(String(format: "%.1f mi", course.miles) + " · \(course.corners) corners · " + String(format: "%.0f mi away", course.away))
                    .font(.caption).foregroundStyle(.secondary)
                Text("by @\(course.handle)" + (course.status == "visible" ? "" : " · waiting for review or hidden"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 0) {
                if let r = course.record {
                    Text(String(format: "%.1f", r)).font(Theme.instrument(18, weight: .bold)).foregroundStyle(SmoothnessPanel.color(Int(r)))
                    DashLabel(course.myBest.map { $0 >= r } == true ? "your record" : "record")
                } else {
                    Text("Open").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                    DashLabel("record")
                }
            }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Making one

/// The first few drives are free to make; after that it's Premium. What was
/// true on opening holds, so saving the third one doesn't flash the plans page.
private struct MakeCourseGate: View {
    let origin: CLLocationCoordinate2D
    @State private var allowed: Bool

    init(origin: CLLocationCoordinate2D, hasRoom: Bool) {
        self.origin = origin
        _allowed = State(initialValue: hasRoom)
    }

    var body: some View {
        if allowed || Premium.isActive { CourseBuilderScreen(origin: origin) } else { PaywallView(feature: .courses) }
    }
}

struct CourseBuilderScreen: View {
    let origin: CLLocationCoordinate2D
    var store: CourseStore = .shared
    @State private var builder = CourseBuilder()
    @State private var camera: MapCameraPosition
    @State private var searching = false
    @State private var naming = false
    @State private var name = ""
    @State private var satellite = false
    @Environment(\.dismiss) private var dismiss

    init(origin: CLLocationCoordinate2D, store: CourseStore = .shared) {
        self.origin = origin
        self.store = store
        _camera = State(initialValue: .region(MKCoordinateRegion(center: origin, latitudinalMeters: 24_000, longitudinalMeters: 24_000)))
    }

    var body: some View {
        VStack(spacing: 0) {
            map
            bar
            list
        }
        .appBackground()
        .navigationTitle("Make a drive")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { name = ""; naming = true }
                    .disabled(!builder.isComplete || builder.isRouting)
                    .accessibilityIdentifier("saveCourse")
            }
        }
        .task(id: builder.pins.map(\.id)) { await builder.route() }
        .sheet(isPresented: $searching) { AddStopSheet { stop in Task { await add(stop) } } }
        .alert("Name this drive", isPresented: $naming) {
            TextField("Name", text: $name)
            Button("Save") { save() }
            Button("Cancel", role: .cancel) {}
        }
        #if DEBUG
        .onAppear {
            guard UserDefaults.standard.string(forKey: "SWCourses") == "builder", builder.pins.isEmpty else { return }
            for p in CourseBoards.demoCourse.pins { builder.add(p.coordinate) }
            if let c = builder.pins.dropFirst().first?.coordinate {
                camera = .region(MKCoordinateRegion(center: c, latitudinalMeters: 11_000, longitudinalMeters: 11_000))
            }
        }
        #endif
    }

    private var map: some View {
        MapReader { proxy in
            Map(position: $camera) {
                UserAnnotation()
                ForEach(Array(builder.routed.enumerated()), id: \.offset) { _, leg in
                    MapPolyline(coordinates: leg.points.map { .init(latitude: $0[0], longitude: $0[1]) })
                        .stroke(Theme.accent, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                }
                CoursePins(pins: builder.pins, isLoop: builder.isLoop)
            }
            .mapStyle(satellite ? .hybrid(elevation: .flat) : .standard(elevation: .flat))
            .mapControls { MapUserLocationButton(); MapCompass(); MapScaleView() }
            .onTapGesture { pt in
                guard let c = proxy.convert(pt, from: .local) else { return }
                if builder.add(c) { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
            }
            .accessibilityIdentifier("courseMap")
        }
        .overlay(alignment: .top) {
            if builder.pins.count < 2 {
                Text(builder.pins.isEmpty ? "Tap the map where the drive starts" : "Now tap the next place")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.top, 8)
                    .allowsHitTesting(false)
            }
        }
    }

    private var bar: some View {
        HStack(spacing: 14) {
            if builder.isRouting {
                ProgressView()
                Text("Finding the road…").font(.subheadline).foregroundStyle(.secondary)
            } else if builder.isComplete {
                Text(String(format: "%.1f mi", builder.miles)).font(Theme.instrument(18, weight: .bold))
                Text("about \(formatDuration(builder.seconds))").font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            Button { satellite.toggle() } label: { Image(systemName: satellite ? "map" : "globe.americas") }
                .accessibilityLabel(satellite ? "Show the map" : "Show satellite")
            Button { builder.removeLast() } label: { Image(systemName: "arrow.uturn.backward") }
                .disabled(builder.pins.isEmpty)
                .accessibilityLabel("Remove the last pin")
                .accessibilityIdentifier("undoPin")
        }
        .font(.title3)
        .frame(minHeight: 44)
        .padding(.horizontal)
        .background(Theme.panel)
    }

    private var list: some View {
        List {
            if let p = builder.problem { Text(p).font(.footnote).foregroundStyle(.orange) }
            ForEach(Array(builder.pins.enumerated()), id: \.element.id) { i, p in
                HStack(spacing: 12) {
                    PinBadge(number: i + 1)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(p.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                        Text(CourseMath.pinTitle(i, of: max(2, builder.pins.count))).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            .onDelete { builder.remove(at: $0) }
            .onMove { builder.move(from: $0, to: $1) }
            Button { searching = true } label: { Label("Search for a place", systemImage: "magnifyingglass") }
                .accessibilityIdentifier("searchPin")
            if builder.pins.count >= 2, !builder.isLoop {
                Button { builder.closeLoop() } label: { Label("Finish back at the start", systemImage: "arrow.triangle.2.circlepath") }
            }
        }
        .listStyle(.plain)
        .frame(height: 230)
    }

    private func add(_ s: TripStop) async {
        var c = s.coordinate
        if s.kind == .here {
            guard let here = await OneShotLocation().fix()?.coordinate else { return }
            c = here
        }
        builder.add(c, name: s.name)
        camera = .region(MKCoordinateRegion(center: c, latitudinalMeters: 12_000, longitudinalMeters: 12_000))
    }

    private func save() {
        let typed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let c = builder.course(named: typed.isEmpty ? "My drive" : String(typed.prefix(60))) else { return }
        store.upsert(c)
        dismiss()
    }
}

struct PinBadge: View {
    let number: Int
    var loop = false
    var body: some View {
        Text(loop ? "1 · \(number)" : "\(number)")
            .font(.caption.bold()).foregroundStyle(.black)
            .padding(.horizontal, loop ? 7 : 0)
            .frame(minWidth: 26, minHeight: 26)
            .background(Theme.accent, in: Capsule())
            .overlay(Capsule().stroke(.black.opacity(0.6), lineWidth: 1))
    }
}

/// Numbered pins on a map. A loop's first and last pin share one badge.
struct CoursePins: MapContent {
    let pins: [CoursePin]
    let isLoop: Bool

    var body: some MapContent {
        ForEach(Array((isLoop ? Array(pins.dropLast()) : pins).enumerated()), id: \.element.id) { i, p in
            Annotation(p.name, coordinate: p.coordinate, anchor: .center) {
                PinBadge(number: isLoop && i == 0 ? pins.count : i + 1, loop: isLoop && i == 0)
            }
            .annotationTitles(.hidden)
        }
    }
}

// MARK: - One drive

struct CourseDetailView: View {
    enum Source: Hashable { case saved(UUID), published(PublishedCourse) }

    let source: Source
    let origin: CLLocationCoordinate2D
    @State private var store = CourseStore.shared
    @State private var boards = CourseBoards.shared
    @State private var fetched: Course?
    @State private var failed = false
    @State private var starting = false
    @State private var message: String?
    @State private var detour: CourseRouter.Plan?
    @State private var publishing = false
    @State private var needsProfile = false
    @State private var confirmDelete = false
    @State private var confirmUnpublish = false
    @State private var reporting = false
    @State private var renaming = false
    @State private var name = ""
    @AppStorage("courseScoresPosted") private var post = true
    @Environment(\.dismiss) private var dismiss

    private var course: Course? {
        if case .saved(let id) = source { return store.course(id) }
        return fetched
    }
    private var published: PublishedCourse? {
        switch source {
        case .published(let p): return boards.feed.first { $0.id == p.id } ?? p
        case .saved: return boards.feed.first { $0.id == course?.serverID }
        }
    }
    private var serverID: UUID? {
        if case .published(let p) = source { return p.id }
        return course?.serverID
    }
    /// Your own drive keeps its video when you publish it.
    private var videoKey: String {
        switch source {
        case .saved(let id): "course:" + id.uuidString
        case .published(let p): "course:" + (store.records.first { $0.serverID == p.id }?.id ?? p.id).uuidString
        }
    }
    private var isMine: Bool {
        if case .saved = source { return true }
        return published?.author.uuidString.lowercased() == Community.shared.api.session?.userID.lowercased()
    }

    var body: some View {
        List {
            if let c = course {
                overview(c)
                driveSection(c)
                RoadVideoSection(key: videoKey, name: c.name)
                if let id = serverID { boardSection(id) } else { publishSection(c) }
                runsSection(c)
            } else if failed {
                ContentUnavailableView("Couldn't load this drive", systemImage: "wifi.slash",
                                       description: Text("Check your connection, then go back and open it again."))
            } else {
                HStack { ProgressView(); Text("Loading…").foregroundStyle(.secondary) }
            }
        }
        .appBackground()
        .navigationTitle(course?.name ?? published?.name ?? "Drive")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { options } }
        .task { await load() }
        .refreshable { await load() }
        .sheet(isPresented: $publishing) {
            if let c = course { PublishCourseSheet(course: c) { Task { await boards.load(near: origin); await load() } } }
        }
        .sheet(isPresented: $needsProfile) { ProfileSetupSheet(community: .shared) { Task { await start() } } }
        .alert("Apple Maps goes another way", isPresented: Binding(get: { detour != nil }, set: { if !$0 { detour = nil } })) {
            Button("Drive it anyway") { if let d = detour { go(d) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Part of this drive may be closed right now. If you can't follow the whole road, the run won't be scored.")
        }
        .alert("Rename this drive", isPresented: $renaming) {
            TextField("Name", text: $name)
            Button("Save") {
                let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
                if var c = course, !n.isEmpty { c.name = String(n.prefix(60)); store.upsert(c) }
            }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete this drive?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { if let c = course { RoadVideoStore.shared.delete(videoKey); store.delete(id: c.id); dismiss() } }
        }
        .confirmationDialog("Stop publishing?", isPresented: $confirmUnpublish, titleVisibility: .visible) {
            Button("Stop publishing", role: .destructive) { Task { await unpublish() } }
        } message: { Text("Its leaderboard is deleted for everyone.") }
        .confirmationDialog("Why are you reporting this drive?", isPresented: $reporting, titleVisibility: .visible) {
            ForEach(Community.reportReasons, id: \.self) { r in
                Button(r.capitalized) { Task { await report("course", serverID, r) } }
            }
        }
    }

    @ViewBuilder private var options: some View {
        Menu {
            if case .saved = source {
                if serverID == nil {
                    Button("Rename", systemImage: "pencil") { name = course?.name ?? ""; renaming = true }
                    Button("Delete", systemImage: "trash", role: .destructive) { confirmDelete = true }
                }
            }
            if serverID != nil {
                if isMine {
                    Button("Stop publishing", systemImage: "eye.slash", role: .destructive) { confirmUnpublish = true }
                } else if let p = published {
                    Button("Report this drive", systemImage: "flag") { reporting = true }
                    Button("Block @\(p.handle)", systemImage: "hand.raised", role: .destructive) {
                        Task { await block(p.author); dismiss() }
                    }
                }
            }
        } label: { Image(systemName: "ellipsis.circle") }
        .accessibilityLabel("Options")
        .accessibilityIdentifier("courseOptions")
    }

    // MARK: Sections

    private func overview(_ c: Course) -> some View {
        let loop = c.pins.count > 2 && RouteProgress.metres([c.pins[0].lat, c.pins[0].lng], [c.pins[c.pins.count - 1].lat, c.pins[c.pins.count - 1].lng]) < 30
        return Section {
            Map(initialPosition: .automatic, interactionModes: [.pan, .zoom]) {
                MapPolyline(coordinates: c.coordinates)
                    .stroke(Theme.accent, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                CoursePins(pins: c.pins, isLoop: loop)
            }
            .mapStyle(.standard(elevation: .flat, emphasis: .muted))
            .frame(height: 260)
            .listRowInsets(EdgeInsets())
            HStack {
                stat(String(format: "%.1f", c.miles), "miles")
                stat("\(c.corners)", "corners")
                stat(formatDuration(c.expectedSeconds), "usual time")
            }
            if let p = published {
                VStack(alignment: .leading, spacing: 4) {
                    if let b = p.blurb { Text(b).font(.subheadline) }
                    HandleMenu(handle: p.handle) {
                        Text(isMine ? "Published by you" : "Published by @\(p.handle)").font(.caption).foregroundStyle(.secondary)
                    }
                    if p.status == "pending" {
                        Label("Waiting for review. Only you can see it.", systemImage: "hourglass").font(.caption).foregroundStyle(.orange)
                    } else if p.status == "hidden" {
                        Label("Hidden after reports. Only you can see it.", systemImage: "eye.slash").font(.caption).foregroundStyle(.orange)
                    }
                }
            }
        }
    }

    private func stat(_ v: String, _ l: String) -> some View {
        VStack(spacing: 0) {
            Text(v).font(Theme.instrument(18, weight: .bold)).lineLimit(1).minimumScaleFactor(0.6)
            DashLabel(l)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private func driveSection(_ c: Course) -> some View {
        Section {
            if serverID != nil {
                Toggle("Put my score on the leaderboard", isOn: $post).accessibilityIdentifier("postScore")
            }
            Button { Task { await start() } } label: {
                Group {
                    if starting { ProgressView() } else { Label("Drive it", systemImage: "location.north.line.fill") }
                }
                .font(.headline).frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent).tint(Theme.accent).foregroundStyle(.black)
            .disabled(starting)
            .accessibilityIdentifier("driveCourse")
            if let message { Text(message).font(.footnote).foregroundStyle(.orange) }
        } footer: {
            Text((serverID == nil ? "" : "Others see your handle, your car if you added one, your best smoothness and its date. Never your speed or time. ")
                 + "Take as long as you like: stops don't hurt your score. Obey posted limits.")
        }
    }

    private func publishSection(_ c: Course) -> some View {
        Section {
            if let p = CourseMath.publishProblem(c) {
                Text(p.text).font(.footnote).foregroundStyle(.secondary)
            } else {
                Button { publishing = true } label: { Label("Publish for a course record", systemImage: "trophy.fill").font(.headline) }
                    .accessibilityIdentifier("publishCourse")
            }
        } header: { Text("Course record") } footer: {
            Text("Only on this phone until you publish it.")
        }
    }

    @ViewBuilder
    private func boardSection(_ id: UUID) -> some View {
        let rows = boards.boards[id]
        Section {
            if let rows {
                if rows.isEmpty { Text("Nobody has set a record yet. The first counted run holds it.").foregroundStyle(.secondary) }
                ForEach(rows) { r in
                    CourseBoardRowView(row: r)
                        .contextMenu {
                            if !r.isMe {
                                Button("Report @\(r.handle)", systemImage: "flag") { Task { await report("profile", r.userID, "other") } }
                                Button("Block @\(r.handle)", systemImage: "hand.raised", role: .destructive) { Task { await block(r.userID) } }
                            }
                        }
                }
                if rows.contains(where: \.isMe) {
                    Button("Take my score off", role: .destructive) {
                        Task {
                            do { try await boards.removeMyScore(id) } catch { message = "Couldn't reach the server. Try again." }
                        }
                    }
                }
            } else {
                HStack { ProgressView(); Text("Loading…").foregroundStyle(.secondary) }
            }
        } header: { Text("Course record") } footer: {
            Text("Ranked by smoothness, never by speed or time. A tie stays with whoever got there first. Touch and hold a name to report or block.")
        }
    }

    @ViewBuilder
    private func runsSection(_ c: Course) -> some View {
        let runs = boards.runs(for: c)
        if !runs.isEmpty {
            Section {
                ForEach(runs.prefix(20)) { r in
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(r.finishedAt.formatted(date: .abbreviated, time: .shortened)).font(.subheadline)
                            Text("\(formatDuration(r.movingSeconds)) driving · top \(Int(r.maxMph.rounded())) mph")
                                .font(.caption).foregroundStyle(.secondary)
                            if r.counts != .yes { Text(r.counts.reason).font(.caption).foregroundStyle(.orange) }
                            else if r.syncState == .pendingUpload { Text("Goes on the leaderboard once you're online.").font(.caption).foregroundStyle(.secondary) }
                        }
                        Spacer()
                        Text(r.smooth.map { String(format: "%.1f", $0) } ?? "–").font(Theme.instrument(18, weight: .bold))
                    }
                    .accessibilityElement(children: .combine)
                }
            } header: { Text("Your runs") } footer: {
                Text("This page's time and top speed aren't sent, and CurveCrew never ranks them. Others see speed only if you post the drive with speed on.")
            }
        }
    }

    // MARK: Actions

    private func load() async {
        if case .published(let p) = source, fetched == nil {
            fetched = await boards.course(for: p)
            failed = fetched == nil
        }
        await boards.send()
        if let id = serverID { await boards.loadBoard(id) }
    }

    private func start() async {
        guard let c = course, !starting else { return }
        starting = true; message = nil
        defer { starting = false }
        if serverID != nil, post {
            try? await Community.shared.ensureSignedIn()
            // Offline: go anyway, the score waits on the phone.
            if Community.shared.profileChecked, Community.shared.profile == nil { needsProfile = true; return }
        }
        let trip = AppModel.shared.trip
        guard trip.location.auth != .denied else {
            message = "CurveCrew needs your location to guide you. Turn it on in Settings › Privacy & Security › Location Services."
            return
        }
        let recent = trip.location.fix.flatMap { -$0.timestamp.timeIntervalSinceNow < 60 ? $0 : nil }
        var here = recent
        if here == nil { here = await OneShotLocation().fix() }
        guard let plan = await CourseRouter.plan(c, from: here?.coordinate) else {
            message = "Couldn't get directions. Check your connection and try again."
            return
        }
        if plan.covered < 0.95 { detour = plan } else { go(plan) }
    }

    private func go(_ plan: CourseRouter.Plan) {
        guard var c = course else { return }
        c.serverID = serverID
        let begin = { CourseSession.shared.drive(c, legs: plan.legs, post: post) }
        if AppModel.shared.trip.isActive { begin() } else { CrashDetector.shared.beforeDrive(begin) }
    }

    private func unpublish() async {
        guard let id = serverID else { return }
        do {
            try await boards.unpublish(id)
            if case .published = source { dismiss() }
        } catch { message = "Couldn't reach the server, so it's still published. Try again." }
    }

    private func report(_ type: String, _ id: UUID?, _ reason: String) async {
        guard let id else { return }
        do {
            try await Community.shared.report(type: type, id: id, reason: reason)
            message = "Thanks. Reported."
        } catch { message = "Couldn't send the report. Try again." }
    }

    private func block(_ user: UUID) async {
        do {
            try await Community.shared.block(user)
            await boards.load(near: origin)
            if let id = serverID { await boards.loadBoard(id) }
        } catch { message = "Couldn't block them. Try again." }
    }
}

struct CourseBoardRowView: View {
    let row: CourseBoardRow

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if row.place == 1 { Image(systemName: "crown.fill").foregroundStyle(Theme.accent) }
                else { Text("\(row.place)").font(Theme.instrument(17, weight: .bold)).foregroundStyle(row.place <= 3 ? Theme.accent : .secondary) }
            }
            .frame(width: 34)
            VStack(alignment: .leading, spacing: 1) {
                HandleMenu(handle: row.handle) { Text("@\(row.handle)" + (row.isMe ? " (you)" : "")).font(.subheadline.weight(row.isMe ? .bold : .regular)) }
                Text([row.car, date].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Text(String(format: "%.1f", row.best)).font(Theme.instrument(18, weight: .bold)).foregroundStyle(SmoothnessPanel.color(Int(row.best)))
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(row.place == 1 ? "Course record" : "Place \(row.place)"), \(row.handle)\(row.isMe ? ", you" : ""), smoothness \(String(format: "%.1f", row.best))")
    }

    private var date: String? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.date(from: row.bestOn)?.formatted(date: .abbreviated, time: .omitted)
    }
}

// MARK: - Publishing

struct PublishCourseSheet: View {
    let course: Course
    var history: HistoryStore = .shared
    var done: () -> Void
    @State private var name: String
    @State private var blurb = ""
    @State private var publicPlaces = false
    @State private var working = false
    @State private var problem: String?
    @State private var needsProfile = false
    @State private var quota: CourseBoards.Quota?
    @State private var showPlans = false
    @Environment(\.dismiss) private var dismiss

    init(course: Course, history: HistoryStore = .shared, done: @escaping () -> Void) {
        self.course = course
        self.history = history
        self.done = done
        _name = State(initialValue: course.name)
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        let risky = CourseMath.pinsNearHome(course.pins, trips: history.trips)
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name).accessibilityIdentifier("publishName")
                    TextField("What's good about it? (optional)", text: $blurb, axis: .vertical).lineLimit(2...4)
                } footer: {
                    Text("Everyone sees the name, this note, your handle, the road and the pins. Your names for the pins aren't shared.")
                }
                Section {
                    if !risky.isEmpty {
                        Label("\(risky.map { CourseMath.pinTitle($0, of: course.pins.count) }.formatted(.list(type: .and))) \(risky.count == 1 ? "is" : "are") near a place you often park. If that's your home or work, go back and make the drive again with the pin at least half a mile away.",
                              systemImage: "house.fill")
                            .font(.subheadline).foregroundStyle(.orange)
                    }
                    Toggle("Every pin is a public place, not anyone's home or work", isOn: $publicPlaces)
                        .accessibilityIdentifier("publicPlaces")
                } header: { Text("Keep homes private") }
                if case .left(let n) = quota, !Premium.isActive {
                    Section {
                        if n > 0 {
                            Text("This uses 1 of your \(n) free published drive\(n == 1 ? "" : "s") left. Taking it down later doesn't give it back.")
                                .font(.subheadline)
                        } else {
                            Text("You've used your \(CourseMath.freeDrives) free published drives.").font(.subheadline)
                            Button { showPlans = true } label: { Label("Publish more with Premium", systemImage: "crown.fill") }
                        }
                    }
                }
                Section {
                    Button { Task { await publish() } } label: {
                        Group { if working { ProgressView() } else { Text("Publish") } }.font(.headline).frame(maxWidth: .infinity)
                    }
                    .disabled(working || !publicPlaces || (quota == .left(0) && !Premium.isActive) || !(3...60).contains(trimmed.count))
                    .accessibilityIdentifier("confirmPublish")
                    if let problem { Text(problem).font(.footnote).foregroundStyle(.orange) }
                } footer: {
                    Text("Public roads only. No racing, no takeovers. The record goes to the smoothest run. You can stop publishing at any time.")
                }
            }
            .navigationTitle("Publish this drive")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .sheet(isPresented: $needsProfile) { ProfileSetupSheet(community: .shared) { Task { await publish() } } }
            .sheet(isPresented: $showPlans) { PaywallSheet(feature: .courses) }
            .task { quota = await CourseBoards.shared.quota() }
        }
    }

    private func publish() async {
        working = true; problem = nil
        defer { working = false }
        do {
            try await Community.shared.ensureSignedIn()
            guard Community.shared.profile != nil else { needsProfile = true; return }
            var c = course
            c.name = trimmed
            try await CourseBoards.shared.publish(c, blurb: blurb)
            if trimmed != course.name, var saved = CourseStore.shared.course(course.id) { saved.name = trimmed; CourseStore.shared.upsert(saved) }
            done()
            dismiss()
        } catch SupabaseError.http(let code, _) where code == 404 {
            problem = "Publishing isn't open yet. Your drive is saved on this phone."
        } catch SupabaseError.http(let code, let msg) where code == 400 {
            problem = msg.prefix(1).uppercased() + msg.dropFirst() + (msg.hasSuffix(".") ? "" : ".")
        } catch {
            problem = "Couldn't reach the server. Try again."
        }
    }
}

// MARK: - While driving

/// Under the turn banner on a custom drive: how far along you are, and the
/// result at the end. No live score, so there's nothing to watch.
struct CourseRunBanner: View {
    let nav: NavigationModel
    @State private var session = CourseSession.shared
    @State private var boards = CourseBoards.shared

    var body: some View {
        if let c = session.course {
            HStack(spacing: 12) {
                Image(systemName: icon).foregroundStyle(Theme.accent).font(.title3)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title(c)).font(.subheadline.weight(.semibold)).lineLimit(2)
                    if let d = detail { Text(d).font(.caption).foregroundStyle(.secondary) }
                    if session.phase == .running { ProgressView(value: session.fraction).tint(Theme.accent) }
                }
                Spacer(minLength: 0)
                if nav.phase == .navigating, !nav.upcoming.isEmpty, session.phase != .heading {
                    Button("Skip pin") { nav.skipPin() }
                        .font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                        .accessibilityHint("Goes on to the next pin")
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(.regularMaterial, in: .rect(cornerRadius: 14))
            .padding(.horizontal)
            .accessibilityIdentifier("courseBanner")
        }
    }

    private var icon: String {
        switch session.phase {
        case .heading: "flag.fill"
        case .running: "water.waves"
        case .left: "arrow.uturn.left"
        case .done: "flag.checkered"
        }
    }

    private func title(_ c: Course) -> String {
        switch session.phase {
        case .heading: return "\(c.name): head to the start"
        case .running: return c.name
        case .left: return "You left the drive. This run won't be scored."
        case .done(let r):
            if boards.standings[r.id]?.record == true { return "New course record: \(score(r))" }
            return r.counts == .yes ? "Smoothness \(score(r))" : r.counts.reason
        }
    }

    private var detail: String? {
        guard case .done(let r) = session.phase, r.counts == .yes else { return nil }
        if let s = boards.standings[r.id], let p = s.place, let n = s.people { return "You're #\(p) of \(n) on this drive." }
        return boards.runs.first { $0.id == r.id }?.syncState == .pendingUpload ? "Goes on the leaderboard once you're online." : nil
    }

    private func score(_ r: CourseRun) -> String { r.smooth.map { String(format: "%.1f", $0) } ?? "–" }
}
