import Charts
import MapKit
import SwiftUI
import UserNotifications

/// Weekly recap: Garage, Leaderboard > My drives, or the Sunday notification.
struct WeeklyRecapScreen: View {
    let history: HistoryStore
    @State private var week: DateInterval
    @State private var fresh: NewRoads?
    @State private var denied = false
    @AppStorage(RecapReminder.defaultsKey) private var remind = true
    /// Named roads to look for (nil: the ones in the app).
    private let roads: [NewRoads.Line]?
    private let scrollToEnd: Bool

    @MainActor
    init(history: HistoryStore = .shared, week: DateInterval? = nil, roads: [NewRoads.Line]? = nil, scrollToEnd: Bool = false) {
        self.history = history
        self.roads = roads
        self.scrollToEnd = scrollToEnd
        _week = State(initialValue: week ?? WeeklyRecap.latest(now: .now))
    }

    private struct Job: Equatable { var start: Date; var trips: Int; var newest: Date? }

    var body: some View {
        let recap = WeeklyRecap(history.trips, week: week)
        ScrollViewReader { scroll in
            List {
                weekPicker
                if recap.summary.drives == 0 {
                    Section {
                        ContentUnavailableView("No drives this week", systemImage: "car",
                                               description: Text("Record a drive and your recap fills in."))
                    }
                } else {
                    numbers(recap)
                    smoothness(recap)
                    if let b = recap.best { best(b, recap.bestReason) }
                    newRoads
                    work(recap.tip).id("tip")
                }
                reminder.id("end")
            }
            .task(id: fresh) {
                guard scrollToEnd, fresh != nil else { return }
                try? await Task.sleep(for: .seconds(1))
                scroll.scrollTo("end", anchor: .bottom)
            }
        }
        .appBackground()
        .navigationTitle("Weekly recap")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("weeklyRecapScreen")
        .task(id: Job(start: week.start, trips: history.trips.count, newest: history.trips.first?.end)) { await findNewRoads() }
        .task(id: remind) { await checkPermission() }
        .onChange(of: remind) { _, _ in
            RecapReminder.refresh(trips: history.trips, driving: AppModel.shared.trip.isActive)
        }
    }

    // MARK: Which week

    private var weekPicker: some View {
        let this = WeeklyRecap.week(containing: .now)
        let first = history.trips.last { WeeklyRecap.road($0) }?.start ?? .now
        return Section {
            HStack {
                step("chevron.left", "Earlier week", enabled: week.start > first) { week = WeeklyRecap.earlier(week) }
                Spacer()
                VStack(spacing: 2) {
                    Text(Self.range(week)).font(.headline)
                    if week.start >= this.start { Text("This week so far").font(.caption).foregroundStyle(.secondary) }
                }
                .accessibilityElement(children: .combine)
                Spacer()
                step("chevron.right", "Later week", enabled: week.start < this.start) { week = WeeklyRecap.later(week) }
            }
            .buttonStyle(.borderless)
        }
    }

    private func step(_ icon: String, _ label: String, enabled: Bool, _ go: @escaping () -> Void) -> some View {
        Button { fresh = nil; go() } label: { Image(systemName: icon).frame(minWidth: 44, minHeight: 44) }
            .disabled(!enabled).accessibilityLabel(label)
    }

    /// "Dec 28 – Jan 3"
    static func range(_ w: DateInterval) -> String {
        let f = Date.FormatStyle.dateTime.month(.abbreviated).day()
        return "\(w.start.formatted(f)) – \(w.end.addingTimeInterval(-3600).formatted(f))"
    }

    // MARK: Numbers

    private func numbers(_ r: WeeklyRecap) -> some View {
        Section {
            HStack {
                big(r.summary.smooth.map { String(format: "%.0f", $0) } ?? "–", "smoothness")
                big(String(format: r.summary.miles < 100 ? "%.1f" : "%.0f", r.summary.miles), "miles")
                big("\(r.summary.drives)", r.summary.drives == 1 ? "drive" : "drives")
                big(formatDuration(r.summary.seconds), "driving")
            }
            .padding(.vertical, 4)
        }
    }

    private func big(_ v: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(v).font(.title3.weight(.bold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
            Text(label).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func smoothness(_ r: WeeklyRecap) -> some View {
        if r.trend.count >= 2 {
            Section("Smoothness") {
                if let t = r.trendText { Text(t).font(.subheadline.weight(.semibold)) }
                Chart(r.trend) { w in
                    LineMark(x: .value("Week", w.start), y: .value("Smoothness", w.smooth)).foregroundStyle(Theme.accent)
                    PointMark(x: .value("Week", w.start), y: .value("Smoothness", w.smooth))
                        .foregroundStyle(Theme.accent)
                        .symbolSize(w.start == r.week.start ? 130 : 30)
                }
                .chartYScale(domain: 0...100)
                .chartXScale(range: .plotDimension(padding: 18))
                .chartXAxis {
                    // Mondays with a score, every other one counting back from the newest.
                    AxisMarks(values: r.trend.reversed().enumerated().filter { $0.offset % 2 == 0 }.map(\.element.start)) { _ in
                        AxisGridLine()
                        AxisValueLabel(format: .dateTime.month(.abbreviated).day(), anchor: .top)
                    }
                }
                .frame(height: 130)
                .accessibilityLabel("Average smoothness each week")
            }
        } else if r.summary.smooth != nil {
            Section("Smoothness") {
                Text("Your trend starts here. It needs a second week with scored drives.").font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Best drive

    private func best(_ t: TripRecord, _ reason: WeeklyRecap.BestReason) -> some View {
        Section {
            driveLink(t, value: reason == .smoothest ? String(format: "%.0f", t.smooth ?? 0) : String(format: "%.1f mi", t.miles))
        } header: { Text(reason == .smoothest ? "Best drive" : "Longest drive") } footer: {
            Text(reason == .smoothest ? "Your smoothest drive of 2 miles or more, with a few turns and no speeding."
                 : "No drive this week had enough turns to score, so this is your longest one without speeding.")
        }
    }

    private func driveLink(_ t: TripRecord, value: String) -> some View {
        NavigationLink { TripDetailView(history: history, id: t.id) } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(t.startLabel) → \(t.endLabel)").font(.subheadline).lineLimit(2)
                    Text(t.start.formatted(.dateTime.weekday(.wide).hour().minute())).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text(value).font(Theme.instrument(18, weight: .bold))
            }
            .accessibilityElement(children: .combine)
        }
    }

    // MARK: New roads

    private var newRoads: some View {
        Section {
            if let f = fresh {
                if !f.hasHistory {
                    Text("This is your first week, so every road is new. Next week shows what you added.").font(.subheadline).foregroundStyle(.secondary)
                } else if f.miles < 0.1 {
                    Text("No new roads this week.").foregroundStyle(.secondary)
                } else {
                    LabeledContent("New to you") { Text(WeeklyRecap.miles(f.miles)).font(Theme.instrument(18, weight: .bold)) }
                    NewRoadsMap(stretches: f.stretches).id(week.start).frame(height: 190).listRowInsets(EdgeInsets())
                    ForEach(f.named.prefix(5)) { r in
                        LabeledContent { Text(WeeklyRecap.miles(r.miles)) } label: { Label(r.name, systemImage: "flag.checkered") }
                    }
                    if let d = f.drives.first, let t = history.trip(id: d.id) {
                        driveLink(t, value: "+" + String(format: "%.1f mi", d.miles))
                    }
                }
            } else {
                HStack { ProgressView(); Text("Comparing with your earlier drives…").foregroundStyle(.secondary) }
            }
        } header: { Text("New roads") } footer: {
            Text("Roads you hadn't driven before in any car or motorcycle drive saved on this phone.")
        }
    }

    private func findNewRoads() async {
        let w = week, all = history.trips
        let lines = roads ?? Self.knownRoads()
        let found = await Task.detached(priority: .userInitiated) {
            NewRoads.find(week: WeeklyRecap.trips(all, in: w), earlier: all.filter { $0.start < w.start }, roads: lines)
        }.value
        if !Task.isCancelled { fresh = found }
    }

    /// Every road in the app with a name and a traced line.
    static func knownRoads() -> [NewRoads.Line] {
        let a = DriveCatalog.shared, b = BayAreaRoads.shared, c = LocalRoads.milpitas
        return a.drives.compactMap { d in a.geometry[d.survey].map { .init(name: d.name, points: $0.points) } }
            + b.roads.compactMap { r in b.geometry[r.line].map { .init(name: r.name, points: $0.points) } }
            + c.roads.compactMap { r in c.geometry[r.id].map { .init(name: r.name, points: $0.points) } }
    }

    // MARK: One thing to work on

    private func work(_ t: WeeklyRecap.Tip) -> some View {
        Section("One thing to work on") {
            VStack(alignment: .leading, spacing: 6) {
                Label { Text(t.title) } icon: { Image(systemName: icon(t.kind)).foregroundStyle(Theme.accent) }.font(.headline)
                Text(t.why).font(.subheadline).foregroundStyle(.secondary)
                Text(t.how).font(.subheadline)
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("recapTip")
            if let id = t.drive, let d = history.trip(id: id) {
                NavigationLink { TripDetailView(history: history, id: id) } label: {
                    Text("See \(d.start.formatted(.dateTime.weekday(.wide)))'s drive, where it showed most").font(.subheadline)
                }
            }
        }
    }

    private func icon(_ k: WeeklyRecap.Tip.Kind) -> String {
        switch k {
        case .overLimit: "speedometer"
        case .stopSigns: DriveDetail.Kind.stopSign.icon
        case .braking: DriveDetail.Kind.brake.icon
        case .launching: DriveDetail.Kind.launch.icon
        case .cornering: DriveDetail.Kind.corner.icon
        case .nothing: "checkmark.seal.fill"
        case .notEnough: "hourglass"
        }
    }

    // MARK: Reminder

    private var reminder: some View {
        Section {
            Toggle("Sunday evening reminder", isOn: $remind).accessibilityIdentifier("recapReminder")
            if remind, denied {
                Text("Notifications are off for CurveCrew. Turn them on in iPhone Settings › CurveCrew › Notifications.")
                    .font(.footnote).foregroundStyle(.orange)
            }
        } footer: {
            Text("Sundays at 6 PM in weeks you drove, and never during a drive. \(DrivingText.privacy)")
        }
    }

    private func checkPermission() async {
        #if DEBUG
        if scrollToEnd || roads != nil { return }        // pictures: no permission question
        #endif
        guard remind else { denied = false; return }
        let center = UNUserNotificationCenter.current()
        if await center.notificationSettings().authorizationStatus == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
            RecapReminder.refresh(trips: history.trips, driving: AppModel.shared.trip.isActive)
        }
        denied = await center.notificationSettings().authorizationStatus == .denied
    }
}

/// Only the new stretches, longest first when there are too many to draw.
private struct NewRoadsMap: View {
    let stretches: [[[Double]]]
    var body: some View {
        Map(initialPosition: .automatic, interactionModes: [.pan, .zoom]) {
            ForEach(Array(stretches.sorted { $0.count > $1.count }.prefix(60).enumerated()), id: \.offset) { _, s in
                MapPolyline(coordinates: s.map { .init(latitude: $0[0], longitude: $0[1]) })
                    .stroke(Theme.accent, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
            }
        }
        .accessibilityLabel("Map of the roads that were new this week")
    }
}

/// The recap as a popup, opened from its notification.
struct WeeklyRecapSheet: View {
    let history: HistoryStore
    let week: DateInterval?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            WeeklyRecapScreen(history: history, week: week)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

#if DEBUG
extension HistoryStore {
    static let recapDemoWeek = WeeklyRecap.earlier(WeeklyRecap.week(containing: .now))
    /// A made-up road line for the picture, and the drives that covered it.
    static let recapDemoRoads = [NewRoads.Line(name: "Sample Canyon Road", points: demoLine(37.24, -121.96, 90))]

    private static func demoLine(_ lat: Double, _ lng: Double, _ n: Int) -> [[Double]] {
        (0..<n).map { i in let k = Double(i); return [lat - k * 0.0006, lng + 0.003 * sin(k / 7) + k * 0.0004, k * 6] }
    }

    /// Made-up weeks for the recap's picture. Kept in memory.
    static let recapDemo: HistoryStore = {
        let h = HistoryStore(url: nil)
        let commute = demoLine(37.33, -121.89, 60), canyon = demoLine(37.24, -121.96, 90)
        func trip(_ from: String, _ to: String, _ start: Date, _ mi: Double, _ s: Double, _ path: [[Double]], brakes: Int) -> TripRecord {
            var d = DriveDetail(peakBrake: 0.42, peakLaunch: 0.27, peakCorner: 0.36, lostBrake: 420, lostLaunch: 120, lostCorner: 210, stopSigns: 6)
            d.events = (0..<brakes).map { .init(kind: .brake, t: Double($0 * 60 + 30), lat: path[$0 * 5 + 5][0], lng: path[$0 * 5 + 5][1], value: 0.4) }
            return TripRecord(start: start, end: start + mi * 110, miles: mi, startLat: path[0][0], startLng: path[0][1],
                              endLat: path.last![0], endLng: path.last![1], startAddress: from, endAddress: to, maxSpeedMph: 56, path: path,
                              movingSeconds: mi * 96, stoppedSeconds: mi * 14, smooth: s, smoothInputs: 60, turns: 12, detail: d)
        }
        var all: [TripRecord] = [], w = recapDemoWeek
        for (i, s) in [84.0, 79, 80, 74, 76, 71].enumerated() {
            all.append(trip("Willow Glen", "Downtown San José", w.start + 8.5 * 3600, 12.4, s - 2, commute, brakes: i == 0 ? 3 : 4))
            all.append(trip("Downtown San José", "Willow Glen", w.start + 65 * 3600, 12.1, s, commute, brakes: 1))
            if i == 0 { all.append(trip("Los Gatos", "Santa Cruz Mountains", w.start + 130 * 3600, 21.6, 91, canyon, brakes: 0)) }
            w = WeeklyRecap.earlier(w)
        }
        h.setDemo(all.sorted { $0.start > $1.start })
        return h
    }()
}
#endif
