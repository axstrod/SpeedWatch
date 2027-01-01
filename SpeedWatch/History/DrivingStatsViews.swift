import Charts
import MapKit
import SwiftUI

extension DriveDetail.Kind {
    var color: Color {
        switch self { case .brake: .red; case .launch: .orange; case .corner: .purple; case .stopSign: .pink }
    }
    var icon: String {
        switch self {
        case .brake: "exclamationmark.brakesignal"; case .launch: "bolt.fill"
        case .corner: "arrow.turn.up.right"; case .stopSign: "hand.raised.fill"
        }
    }
    var one: String {
        switch self {
        case .brake: "Hard brake"; case .launch: "Hard launch"; case .corner: "Hard corner"; case .stopSign: "Possible missed stop"
        }
    }
    var many: String {
        switch self {
        case .brake: "Hard brakes"; case .launch: "Hard launches"; case .corner: "Hard corners"; case .stopSign: "Possible missed stops"
        }
    }
    var label: some View { Label { Text(many) } icon: { Image(systemName: icon).foregroundStyle(color) } }
    /// "your braking", for what pulled smoothness down.
    var habit: String {
        switch self { case .brake: "braking"; case .launch: "speeding up"; case .corner: "cornering"; case .stopSign: "stop signs" }
    }
}

enum DrivingText {
    static let privacy = "Worked out on this phone. Only you see this page. Posting a drive shares its smoothness, and its speed and time if you leave speed on."

    static func g(_ v: Double) -> String { String(format: "%.2f g", v) }
    /// 0.35 g is about 8 mph lost or gained every second.
    static func perSecond(_ g: Double) -> String { String(format: "%.0f mph per second", g * 9.80665 * 2.236936) }

    static func value(_ e: DriveDetail.Event) -> String {
        switch e.kind {
        case .brake, .launch: "\(g(e.value)), about \(perSecond(e.value))"
        case .corner: g(e.value)
        case .stopSign: String(format: "Slowest %.0f mph", e.value)
        }
    }

    static func stops(_ d: DriveDetail) -> String {
        d.stopSigns == 0 ? "No known signs" : "\(d.count(.stopSign)) of \(d.stopSigns) known"
    }

    static func worst(_ d: DriveDetail) -> String? {
        d.worst.map { "Mostly \($0.kind.habit) (\(Int(($0.share * 100).rounded()))%)" }
    }

    static let limits = "Hard means over \(g(DriveDetail.limits[.brake]!)) braking (about \(perSecond(DriveDetail.limits[.brake]!))), \(g(DriveDetail.limits[.launch]!)) speeding up or \(g(DriveDetail.limits[.corner]!)) cornering, from GPS."
    static let stopNote = "A possible missed stop means GPS never saw you under 10 mph at a stop sign on our map. The map is missing many signs and GPS can be wrong, so this isn't proof either way. It never affects your score."
}

/// The counts, for one drive or a whole period.
private struct DetailRows: View {
    let detail: DriveDetail
    var miles: Double?

    var body: some View {
        ForEach([DriveDetail.Kind.brake, .launch, .corner], id: \.self) { k in
            LabeledContent {
                VStack(alignment: .trailing, spacing: 1) {
                    Text("\(detail.count(k))").font(.body.weight(.semibold)).monospacedDigit()
                    let peak = k == .brake ? detail.peakBrake : k == .launch ? detail.peakLaunch : detail.peakCorner
                    if peak > 0 {
                        Text((k == .brake ? "Hardest stop " : "Hardest ") + DrivingText.g(peak)).font(.caption).foregroundStyle(.secondary)
                    }
                }
            } label: { k.label }
            .accessibilityElement(children: .combine)
        }
        if let miles, miles >= 20 {
            LabeledContent("Hard brakes per 100 miles", value: String(format: "%.1f", Double(detail.count(.brake)) / miles * 100))
        }
        LabeledContent { Text(DrivingText.stops(detail)) } label: {
            DriveDetail.Kind.stopSign.label
        }
        LabeledContent { Text("\(detail.lights.count)") } label: { Label("Traffic lights passed", systemImage: "light.beacon.max") }
        if !detail.lights.isEmpty {
            LabeledContent("Lights you waited at", value: "\(detail.lightsStopped)")
            LabeledContent("Time waiting at lights", value: TripClusterStats.clock(detail.lightWait))
        }
        if let w = DrivingText.worst(detail) {
            LabeledContent("What lowered smoothness", value: w)
        }
    }
}

// MARK: One drive

/// Speed chart, hard moments and possible missed stops of one drive. `remove` drops a wrong one.
struct DrivingDetailSections: View {
    let trip: TripRecord
    let remove: (UUID) -> Void

    var body: some View {
        let speed = SpeedTrace.points(trip)
        if speed.count > 3 {
            Section {
                Chart {
                    ForEach(speed) { p in
                        LineMark(x: .value("Minutes", p.t / 60), y: .value("mph", p.mph))
                            .foregroundStyle(NavColor.route)
                            .interpolationMethod(.monotone)
                    }
                    ForEach(trip.detail?.events ?? []) { e in
                        RuleMark(x: .value("Minutes", e.t / 60)).foregroundStyle(e.kind.color.opacity(0.55)).lineStyle(.init(lineWidth: 1.5))
                    }
                }
                .chartXAxisLabel("minutes")
                .chartYAxisLabel("mph")
                .frame(height: 170)
                .accessibilityLabel("Speed through the drive, top \(Int(trip.maxSpeedMph)) mph")
            } header: { Text("Speed") } footer: {
                Text("Average speed along each stretch, so short peaks look lower than your top speed. Colored lines are the moments below.")
            }
        }
        if let d = trip.detail {
            Section {
                DetailRows(detail: d)
            } header: { Text("How you drove") } footer: { Text("\(DrivingText.privacy) \(DrivingText.limits)") }
            if !d.events.isEmpty {
                Section {
                    ForEach(d.events) { e in row(e) }
                } header: { Text("Moments") } footer: {
                    if d.count(.stopSign) > 0 { Text(DrivingText.stopNote) }
                }
            }
        } else if trip.kind.roadAlerts {
            Section("How you drove") {
                Text("This drive was recorded before hard braking, corners and stop signs were measured. New drives have them.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private func row(_ e: DriveDetail.Event) -> some View {
        HStack(spacing: 12) {
            Image(systemName: e.kind.icon).foregroundStyle(e.kind.color).frame(width: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(e.kind.one).font(.subheadline)
                Text("\(DrivingText.value(e)) · \(trip.start.addingTimeInterval(e.t).formatted(date: .omitted, time: .shortened))")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            Spacer()
            Menu {
                if let s = e.stopSign {
                    Button("I stopped", systemImage: "checkmark") { remove(e.id) }
                    Button("There's no stop sign here", systemImage: "xmark") { StopSignMap.shared.markNotThere(s); remove(e.id) }
                } else {
                    Button("Remove, this is wrong", systemImage: "trash", role: .destructive) { remove(e.id) }
                }
            } label: { Image(systemName: "ellipsis.circle").frame(minWidth: 44, minHeight: 36) }
            .accessibilityLabel("Fix this")
        }
    }
}

extension HistoryStore {
    /// Takes a wrong hard brake or missed stop off a drive. The smoothness score stays as it was.
    func removeEvent(_ event: UUID, from id: UUID) {
        guard var t = trip(id: id) else { return }
        t.detail?.events.removeAll { $0.id == event }
        update(t)
    }
}

/// Marks for a drive's map.
struct DriveMomentMarks: MapContent {
    let detail: DriveDetail?
    var body: some MapContent {
        ForEach(Array((detail?.lights ?? []).prefix(150).enumerated()), id: \.offset) { _, l in
            Annotation("", coordinate: .init(latitude: l.lat, longitude: l.lng)) {
                Circle().fill(l.wait > 0 ? Color.yellow : Color.green).stroke(.black, lineWidth: 1).frame(width: 8, height: 8)
                    .accessibilityLabel(l.wait > 0 ? "Traffic light, waited" : "Traffic light")
            }
        }
        ForEach((detail?.events ?? []).prefix(80)) { e in
            Annotation("", coordinate: .init(latitude: e.lat, longitude: e.lng)) {
                Image(systemName: e.kind.icon).font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                    .padding(5).background(e.kind.color, in: Circle())
                    .accessibilityLabel(e.kind.one)
            }
        }
    }
}

// MARK: Over time

/// The top of Leaderboard > My drives: everything about your own driving.
struct MyDrivingSections: View {
    let history: HistoryStore
    @State private var period: DriveStats.Period = .week
    private let cal = Calendar.current

    var body: some View {
        let trips = history.trips
        let s = DrivingSummary(DriveStats.trips(trips, in: DriveStats.interval(period, now: .now, calendar: cal)))
        let trend = DrivingSummary.trend(trips)
        Section {
            Picker("Period", selection: $period) {
                ForEach(DriveStats.Period.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("myDrivingPeriod")
            if s.drives == 0 {
                Text(period == .all ? "No drives yet." : "No drives this \(period.rawValue).").foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 14) {
                    big(s.smooth.map { String(format: "%.0f", $0) } ?? "–", "smoothness")
                    big(String(format: "%.0f", s.topMph), "top mph")
                    big(s.averageMph.map { String(format: "%.0f", $0) } ?? "–", "average mph")
                    big(String(format: s.miles < 100 ? "%.1f" : "%.0f", s.miles), "miles")
                    big(formatDuration(s.seconds), "driving")
                    big(TripClusterStats.clock(s.stoppedSeconds), "stopped")
                }
                .padding(.vertical, 6)
                LabeledContent("Drives", value: "\(s.drives)")
                LabeledContent("Cameras passed", value: "\(s.cameras)")
                LabeledContent("Over-limit warnings", value: "\(s.overLimit)")
            }
        } header: { Text("Your driving") } footer: { Text(DrivingText.privacy) }
        .task { await DriveWeatherService.shared.fill(history) }

        if s.detailed > 0 {
            Section {
                DetailRows(detail: s.detail, miles: s.detailedMiles)
            } header: { Text("How you drove") } footer: {
                Text((s.detailed < s.drives ? "From \(s.detailed) of \(s.drives) drives; older ones don't have these. " : "") + DrivingText.limits)
            }
        } else if s.drives > 0 {
            Section("How you drove") {
                Text("Hard braking, launches, corners, stop signs and traffic lights show up here after your next recorded drive.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }

        Section {
            NavigationLink { WeeklyRecapScreen(history: history) } label: { Label("Weekly recap", systemImage: "calendar") }
                .accessibilityIdentifier("weeklyRecap")
            NavigationLink { StopSignScreen(history: history) } label: { Label("Stop signs and lights map", systemImage: "map") }
                .accessibilityIdentifier("stopSignMap")
        } footer: { Text(DrivingText.stopNote) }

        if trend.count >= 2 {
            Section("Getting smoother?") {
                if let t = DrivingSummary.trendText(trend) { Text(t).font(.subheadline.weight(.semibold)) }
                Chart(trend) { w in
                    LineMark(x: .value("Week", w.start), y: .value("Smoothness", w.smooth)).foregroundStyle(Theme.accent)
                    PointMark(x: .value("Week", w.start), y: .value("Smoothness", w.smooth)).foregroundStyle(Theme.accent)
                }
                .chartYScale(domain: 0...100)
                .frame(height: 150)
                .accessibilityLabel("Average smoothness each week")
            }
        }
    }

    private func big(_ v: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(v).font(.title3.weight(.bold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

/// Every stop sign and traffic light on the app's map, plus your own possible missed stops.
struct StopSignScreen: View {
    let history: HistoryStore
    @State private var signs: [StopSign] = []
    @State private var lights: [StopSign] = []
    @State private var tooWide = false
    @State private var camera: MapCameraPosition = .userLocation(
        fallback: .region(.init(center: .init(latitude: 37.3382, longitude: -121.8863), latitudinalMeters: 1500, longitudinalMeters: 1500)))
    /// Its own setting: this map and the Drive map can look different.
    @AppStorage("signMapStyle") private var style: BaseMap = .standard
    private static let most = 250

    private var missed: [DriveDetail.Event] {
        Array(history.trips.lazy.flatMap { $0.detail?.events ?? [] }.filter { $0.kind == .stopSign }.prefix(100))
    }

    var body: some View {
        Map(position: $camera) {
            UserAnnotation()
            ForEach(lights) { l in
                Annotation("", coordinate: .init(latitude: l.lat, longitude: l.lng)) {
                    Image(uiImage: TrafficSignArt.image(.light)).accessibilityLabel("Traffic light")
                }
            }
            ForEach(signs) { s in
                Annotation("", coordinate: .init(latitude: s.lat, longitude: s.lng)) {
                    Image(uiImage: TrafficSignArt.image(.stop)).accessibilityLabel("Stop sign")
                }
            }
            ForEach(missed) { e in
                Annotation("Possible missed stop", coordinate: .init(latitude: e.lat, longitude: e.lng)) {
                    Image(systemName: e.kind.icon).font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
                        .padding(6).background(e.kind.color, in: Circle())
                }
            }
        }
        .onMapCameraChange(frequency: .onEnd) { load($0.region) }
        .mapStyle(style.style(placeNames: false))
        .safeAreaInset(edge: .top) {
            Picker("Map style", selection: $style) {
                ForEach(BaseMap.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal).padding(.vertical, 6)
            .background(.thinMaterial)
            .accessibilityIdentifier("signMapStyle")
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 8) {
                Text(tooWide ? "Zoom in to see stop signs and lights." : "The map is missing many signs. Always follow the real ones.")
                    .font(.caption).multilineTextAlignment(.center)
                CreditBar()
            }
            .padding(10).frame(maxWidth: .infinity).background(.thinMaterial)
        }
        .navigationTitle("Stop signs and lights")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("stopSignScreen")
    }

    private func load(_ r: MKCoordinateRegion) {
        let lat = (r.center.latitude - r.span.latitudeDelta / 2)...(r.center.latitude + r.span.latitudeDelta / 2)
        let lng = (r.center.longitude - r.span.longitudeDelta / 2)...(r.center.longitude + r.span.longitudeDelta / 2)
        guard r.span.latitudeDelta < 0.15, let s = StopSignMap.shared.signs(lat: lat, lng: lng, limit: Self.most),
              let l = SignalMap.shared.lights(lat: lat, lng: lng, limit: Self.most) else {
            signs = []; lights = []; tooWide = true
            return
        }
        signs = s; lights = l; tooWide = false
    }
}
