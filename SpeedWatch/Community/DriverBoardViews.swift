import SwiftUI

/// Garage > Leaderboard: smoothest drivers, most miles, and your own top drives.
struct DriverBoardScreen: View {
    enum Page: String, CaseIterable, Identifiable {
        case smooth, miles, mine
        var id: Self { self }
        var title: String {
            switch self { case .smooth: "Smoothest"; case .miles: "Most miles"; case .mine: "My drives" }
        }
        var board: DriverBoard.Board? {
            switch self { case .smooth: .smooth; case .miles: .miles; case .mine: nil }
        }
    }

    var history: HistoryStore = .shared
    @State var page: Page = .smooth
    @State private var period: DriverBoard.Period = .thisWeek
    @State private var model = DriverBoard.shared
    @State private var needsProfile = false
    @State private var confirmLeave = false
    @State private var working = false
    @State private var problem: String?

    var body: some View {
        List {
            Section {
                Picker("Leaderboard", selection: $page) {
                    ForEach(Page.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("boardPage")
            }
            .listRowBackground(Color.clear)
            if let board = page.board {
                if !model.joined, !demo { joinSection }
                rankings(board)
                if model.joined {
                    if board == .smooth { myWeek }
                    Section {
                        Button("Leave the leaderboard", role: .destructive) { confirmLeave = true }.disabled(working)
                    } footer: { Text("Deletes your totals from our server.") }
                }
            } else {
                MyDrivingSections(history: history)
                MyTopDrivesSection(history: history)
            }
        }
        .appBackground()
        .navigationTitle("Leaderboard")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: page) { _, _ in period = .thisWeek }
        .task(id: "\(page.rawValue)|\(period.rawValue)") { await refresh() }
        .refreshable { await refresh() }
        .sheet(isPresented: $needsProfile) { ProfileSetupSheet(community: .shared) { Task { await join() } } }
        .confirmationDialog("Leave the leaderboard?", isPresented: $confirmLeave, titleVisibility: .visible) {
            Button("Leave and delete my totals", role: .destructive) { Task { await leave() } }
        } message: {
            Text("Your all-time miles on the board go too. Drives on your phone stay.")
        }
    }

    private var demo: Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: "SWBoardDemo")
        #else
        false
        #endif
    }

    // MARK: Rankings

    @ViewBuilder
    private func rankings(_ board: DriverBoard.Board) -> some View {
        let rows = model.rows[DriverBoard.key(board, period)]
        Section {
            Picker("Period", selection: $period) {
                ForEach(DriverBoard.Period.choices(board)) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            if model.unavailable {
                Text("The leaderboard isn't open yet. Your drives are saved and count once it is.")
                    .font(.footnote).foregroundStyle(.secondary)
            } else if let rows {
                if rows.isEmpty {
                    Text(period == .lastWeek ? "Nobody made the board last week."
                         : "Nobody yet. The top spot is open.").foregroundStyle(.secondary)
                }
                ForEach(rows) { r in
                    DriverBoardRow(row: r, board: board)
                        .reportOrBlock(handle: r.handle, isMe: r.isMe) { await model.load(board, period) }
                }
            } else if model.failed {
                Text("Couldn't load the leaderboard. Pull down to try again.").foregroundStyle(.secondary)
            } else {
                HStack { ProgressView(); Text("Loading…").foregroundStyle(.secondary) }
            }
            if let me = rows?.first(where: \.isMe) { RankShareButton(row: me, board: board, period: period) }
        } header: {
            Text(board == .smooth ? "Smoothest drivers" : "Most miles")
        } footer: {
            Text((board == .smooth
                 ? "Starts over every Monday. Smooth means gentle braking, acceleration and turns, measured by GPS over all your drives that count. Drives with speeding don't count. Never ranked by speed."
                 : period == .allTime ? "Adds up from the week you joined." : "Miles driven since Monday, by car or motorcycle.")
                 + " Touch and hold a name to report or block.")
        }
    }

    private var joinSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Label("See where you rank", systemImage: "trophy.fill").font(.headline)
                Text("Free. Everyone on the board sees your handle, your car if you added one, and your weekly smoothness, miles and number of drives. Never your speed, routes, places or times.")
                    .font(.subheadline).foregroundStyle(.secondary)
                Button { Task { await join() } } label: {
                    Group { if working { ProgressView() } else { Text("Join the leaderboard") } }
                        .font(.headline).frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent).tint(Theme.accent).foregroundStyle(.black)
                .disabled(working)
                .accessibilityIdentifier("joinBoard")
                if let problem { Text(problem).font(.footnote).foregroundStyle(.orange) }
            }
            .padding(.vertical, 4)
        }
    }

    /// How far this week is from showing on the smoothness board.
    private var myWeek: some View {
        let w = DriverBoard.week(history.trips, DriverBoard.recentWeeks()[0])
        return Section {
            LabeledContent("Smoothness", value: w.smooth.map { String(format: "%.1f", $0) } ?? "–")
            LabeledContent("Drives that count", value: "\(w.smoothDrives) of \(DriverBoard.Week.needDrives) needed")
            LabeledContent("Miles that count", value: String(format: "%.1f of %.0f needed", w.smoothMiles, DriverBoard.Week.needMiles))
        } header: { Text("Your week") } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text(w.qualifies ? "You're on the board this week." : "Reach both to show up on the board. A drive counts when it's at least 2 miles with a few turns and no speeding.")
                if let problem { Text(problem).foregroundStyle(.orange) }
            }
        }
    }

    // MARK: Actions

    private func refresh() async {
        guard let b = page.board else { return }
        guard DriverBoard.Period.choices(b).contains(period) else { return }   // the page just changed
        await model.upload(trips: history.trips)
        await model.load(b, period)
    }

    private func join() async {
        working = true; problem = nil
        defer { working = false }
        do { try await Community.shared.ensureSignedIn() } catch {
            problem = "Couldn't reach the server. Try again."
            return
        }
        guard Community.shared.profile != nil else { needsProfile = true; return }
        if await model.join() { await refresh() } else { problem = "Couldn't join. Try again." }
    }

    private func leave() async {
        working = true; problem = nil
        defer { working = false }
        if await model.leave() { await refresh() } else { problem = "Couldn't reach the server, so you're still on the board. Try again." }
    }
}

private struct PlaceNumber: View {
    let place: Int
    var body: some View {
        Text("\(place)").font(Theme.instrument(17, weight: .bold))
            .foregroundStyle(place <= 3 ? Theme.accent : .secondary)
            .lineLimit(1).minimumScaleFactor(0.6)
            .frame(width: 34)
    }
}

/// Touch and hold a name on a public leaderboard to report or block that person.
/// The boards send handles only, so the account is looked up when it's needed.
private struct ReportOrBlock: ViewModifier {
    let handle: String
    let isMe: Bool
    let reload: () async -> Void
    @State private var message: String?

    func body(content: Content) -> some View {
        content
            .contextMenu {
                if !isMe {
                    Button("Report @\(handle)", systemImage: "flag") { Task { await report() } }
                    Button("Block @\(handle)", systemImage: "hand.raised", role: .destructive) { Task { await block() } }
                }
            }
            .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("OK", role: .cancel) {}
            }
    }

    private func report() async {
        do {
            guard let id = try await Community.shared.userID(handle: handle) else { return await reload() }
            try await Community.shared.report(type: "profile", id: id, reason: "other")
            message = "Thanks. Reported."
        } catch { message = "Couldn't send the report. Try again." }
    }

    private func block() async {
        do {
            if let id = try await Community.shared.userID(handle: handle) { try await Community.shared.block(id) }
            await reload()          // the server leaves out people you blocked
        } catch { message = "Couldn't block them. Try again." }
    }
}

extension View {
    func reportOrBlock(handle: String, isMe: Bool, reload: @escaping () async -> Void) -> some View {
        modifier(ReportOrBlock(handle: handle, isMe: isMe, reload: reload))
    }
}

struct DriverBoardRow: View {
    let row: DriverBoard.Row
    let board: DriverBoard.Board

    var body: some View {
        HStack(spacing: 12) {
            PlaceNumber(place: row.place)
            VStack(alignment: .leading, spacing: 1) {
                HandleMenu(handle: row.handle) { Text("@\(row.handle)" + (row.isMe ? " (you)" : "")).font(.subheadline.weight(row.isMe ? .bold : .regular)) }
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Text(value).font(Theme.instrument(18, weight: .bold))
                .foregroundStyle(board == .smooth ? SmoothnessPanel.color(Int(row.score)) : .primary)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Place \(row.place), \(row.handle)\(row.isMe ? ", you" : ""), \(board == .smooth ? "smoothness " : "")\(value), \(detail)")
    }

    private var value: String { DriverBoardRow.value(row.score, board) }
    static func value(_ score: Double, _ b: DriverBoard.Board) -> String {
        b == .smooth ? String(format: "%.1f", score) : String(format: "%.0f mi", score)
    }
    private var detail: String {
        let drives = "\(row.drives) drive\(row.drives == 1 ? "" : "s")"
        let base = board == .smooth ? String(format: "%.0f mi · ", row.miles) + drives : drives
        return base + (row.car.flatMap { $0.isEmpty ? nil : " · \($0)" } ?? "")
    }
}

// MARK: Share card

/// The 9:16 picture of your place on a board. No speed, no map.
struct RankCard: View {
    let row: DriverBoard.Row
    let board: DriverBoard.Board
    let period: DriverBoard.Period
    static let size = CGSize(width: 360, height: 640)

    static func title(_ b: DriverBoard.Board, _ p: DriverBoard.Period) -> String {
        let what = b == .smooth ? "Smoothest driver" : "Most miles"
        switch p { case .thisWeek: return what + " this week"; case .lastWeek: return what + " last week"; case .allTime: return what + ", all time" }
    }

    var body: some View {
        let accent = Color(uiColor: UIColor(Appearance.shared.accent))
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("CURVECREW").font(.system(size: 15, weight: .heavy)).tracking(3)
                Spacer()
                Image(systemName: "trophy.fill").font(.system(size: 20)).foregroundStyle(accent)
            }
            Spacer()
            Text("#\(row.place)")
                .font(.system(size: 150, weight: .heavy).width(.condensed)).foregroundStyle(accent)
                .lineLimit(1).minimumScaleFactor(0.4)
            Text(Self.title(board, period).uppercased())
                .font(.system(size: 30, weight: .heavy).width(.condensed))
                .fixedSize(horizontal: false, vertical: true)
            // "Out of" only reads well once there's a crowd.
            if row.people >= 10 {
                Text("out of \(row.people) drivers").font(.system(size: 15, weight: .medium)).foregroundStyle(.white.opacity(0.6)).padding(.top, 4)
            }
            Spacer()
            HStack(alignment: .top, spacing: 26) {
                if board == .smooth { stat(DriverBoardRow.value(row.score, .smooth), "SMOOTHNESS") }
                stat(String(format: "%.0f", row.miles), "MILES")
                stat("\(row.drives)", "DRIVES")
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("@\(row.handle)").font(.system(size: 20, weight: .bold)).lineLimit(1).minimumScaleFactor(0.6)
                if let car = row.car, !car.isEmpty {
                    Text(car).font(.system(size: 14)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                }
            }
            .padding(.top, 24)
            HStack {
                Text("Smooth beats fast")
                Spacer()
                Text("curvecrew.com")
            }
            .font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.6))
            .padding(.top, 24)
        }
        .padding(28)
        .frame(width: Self.size.width, height: Self.size.height)
        .foregroundStyle(.white)
        .background(LinearGradient(colors: [Color(white: 0.11), .black], startPoint: .top, endPoint: .bottom))
        .environment(\.colorScheme, .dark)
    }

    private func stat(_ v: String, _ l: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(v).font(.system(size: 30, weight: .bold, design: .monospaced))
            Text(l).font(.system(size: 11, weight: .bold).width(.condensed)).tracking(1.2).foregroundStyle(.white.opacity(0.55))
        }
    }

    @MainActor var image: UIImage? {
        let r = ImageRenderer(content: self)
        r.scale = 3
        return r.uiImage
    }
}

private struct RankShareButton: View {
    let row: DriverBoard.Row
    let board: DriverBoard.Board
    let period: DriverBoard.Period

    var body: some View {
        if let ui = RankCard(row: row, board: board, period: period).image {
            let title = "#\(row.place) \(RankCard.title(board, period).lowercased())"
            ShareLink(item: Image(uiImage: ui), preview: SharePreview(title, image: Image(uiImage: ui))) {
                Label("Share my place", systemImage: "square.and.arrow.up").font(.headline)
            }
            .accessibilityIdentifier("shareRank")
        }
    }
}

/// How gently one drive went, and whether it counts for the week.
struct DriveSmoothnessCard: View {
    let trip: TripRecord

    var body: some View {
        if let s = trip.smooth {
            Section {
                HStack(alignment: .firstTextBaseline) {
                    Label("Smoothness", systemImage: "water.waves").font(.headline)
                    Spacer()
                    Text(String(format: "%.0f", s)).font(Theme.instrument(28, weight: .bold))
                        .foregroundStyle(SmoothnessPanel.color(Int(s)))
                }
                .accessibilityElement(children: .combine)
                NavigationLink("Leaderboard") { DriverBoardScreen() }
            } footer: {
                Text("From \(trip.smoothInputs ?? 0) moments of braking, speeding up and turning. Gentler is higher. "
                     + DriverBoard.counts(trip).reason)
            }
        }
    }
}

/// Your own best drives, each with its weather. Tap one for its replay and stats.
struct MyTopDrivesSection: View {
    let history: HistoryStore
    @State private var sort: TopDrives.Sort = .smoothest

    var body: some View {
        let top = TopDrives.top(history.trips, by: sort)
        return Section {
            Picker("Sort", selection: $sort) {
                ForEach(TopDrives.Sort.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            if top.isEmpty {
                Text(sort == .smoothest ? "No scored drives yet. Your next drive of 2 miles or more gets a smoothness score."
                     : "No drives yet.").foregroundStyle(.secondary)
            }
            ForEach(Array(top.enumerated()), id: \.element.id) { i, t in
                NavigationLink { TripDetailView(history: history, id: t.id) } label: {
                    HStack(spacing: 12) {
                        PlaceNumber(place: i + 1)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("\(t.startLabel) → \(t.endLabel)").font(.subheadline).lineLimit(1)
                            Text(t.start.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                            DriveWeatherLabel(weather: t.weather)
                        }
                        Spacer()
                        Text(TopDrives.value(t, sort)).font(Theme.instrument(18, weight: .bold))
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        } header: { Text("Your top drives") } footer: {
            Text("Tap a drive for its weather, replay and stats. " + (sort == .topSpeed
                 ? "Only on this phone unless you post the drive with speed on, and never ranked. A record, not a target: drive within the limit and the conditions."
                 : "Only on this phone. Nobody else sees this list."))
        }
    }
}

/// Screens CI takes pictures of, filled with made-up drivers and drives.
struct DriverBoardDebug: View {
    let which: String
    var body: some View {
        #if DEBUG
        switch which {
        case "mydrives": DriverBoardScreen(history: .boardDemo, page: .mine)
        case "drivedetail": TripDetailView(history: .boardDemo, id: HistoryStore.boardDemo.trips[0].id)
        case "topdrives": List { MyTopDrivesSection(history: .boardDemo) }.appBackground()
        case "drivereplay": DriveReplayScreen(trip: HistoryStore.replayDemo).toolbar(.hidden, for: .navigationBar, .tabBar)
        case "replaynight": DriveReplayScreen(trip: HistoryStore.replayDemo(hour: 21, sky: "Clear"), first: .driver).toolbar(.hidden, for: .navigationBar, .tabBar)
        case "replayrain": DriveReplayScreen(trip: HistoryStore.replayDemo(hour: 13, sky: "Rain")).toolbar(.hidden, for: .navigationBar, .tabBar)
        case "replayroute": DriveReplayScreen(trip: HistoryStore.replayDemo, first: .route)
        case "drivemoments": List { DrivingDetailSections(trip: HistoryStore.boardDemo.trips[0]) { _ in } }.appBackground()
        case "recap": WeeklyRecapScreen(history: .recapDemo, week: HistoryStore.recapDemoWeek, roads: HistoryStore.recapDemoRoads)
        case "recapend": WeeklyRecapScreen(history: .recapDemo, week: HistoryStore.recapDemoWeek, roads: HistoryStore.recapDemoRoads, scrollToEnd: true)
        case "stopsigns": StopSignScreen(history: .boardDemo)
        case "rankcard": ScrollView { RankCard(row: DriverBoard.demoRows(.smooth)[2], board: .smooth, period: .thisWeek).padding(.top) }
        default: DriverBoardScreen()
        }
        #else
        EmptyView()
        #endif
    }
}
