import Charts
import MapKit
import SwiftUI

extension CornerCoachNote.Verdict: CaseIterable {
    static var allCases: [Self] { [.good, .lateBrake, .earlyThrottle, .coasting] }

    var short: String {
        switch self {
        case .good: "Clean"
        case .lateBrake: "Late brake"
        case .earlyThrottle: "Early throttle"
        case .coasting: "Coasting"
        }
    }
}

/// Big ring: share of clean corners.
struct CoachRing: View {
    let percent: Int
    var size: CGFloat = 120
    var label = "clean"

    var body: some View {
        ZStack {
            Circle().stroke(Color.primary.opacity(0.1), lineWidth: size * 0.11)
            Circle()
                .trim(from: 0, to: CGFloat(percent) / 100)
                .stroke(AngularGradient(colors: [.orange, .yellow, .green], center: .center),
                        style: StrokeStyle(lineWidth: size * 0.11, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.spring(duration: 0.8), value: percent)
            VStack(spacing: 0) {
                Text("\(percent)%").font(.system(size: size * 0.26, weight: .bold, design: .rounded))
                Text(label).font(.system(size: size * 0.1, weight: .semibold)).foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(percent) percent of corners \(label)")
    }
}

/// Tappable habit counters; tapping one filters the corners.
struct HabitChips: View {
    let notes: [CornerCoachNote]
    @Binding var filter: CornerCoachNote.Verdict?

    var body: some View {
        HStack(spacing: 8) {
            ForEach(CornerCoachNote.Verdict.allCases, id: \.self) { v in
                let n = notes.filter { $0.verdict == v }.count
                let on = filter == v
                Button {
                    withAnimation(.snappy) { filter = on ? nil : v }
                } label: {
                    VStack(spacing: 2) {
                        Text("\(n)").font(.system(.title2, design: .rounded).weight(.bold))
                        Text(v.short).font(.caption2.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity, minHeight: 58)
                    .foregroundStyle(on ? .black : sample(v).color)
                    .background(on ? sample(v).color : sample(v).color.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }

    private func sample(_ v: CornerCoachNote.Verdict) -> CornerCoachNote {
        CornerCoachNote(index: 0, label: "", lat: 0, lng: 0, verdict: v, minMph: 0)
    }
}

/// Speed through one corner, with the turn-in point and apex marked.
struct CornerSpeedChart: View {
    let note: CornerCoachNote

    var body: some View {
        if let p = note.profile, p.count >= 3 {
            Chart {
                RectangleMark(xStart: .value("Turn-in", -CornerCoach.turnIn), xEnd: .value("Apex", 0))
                    .foregroundStyle(Color.orange.opacity(0.10))
                ForEach(Array(p.enumerated()), id: \.offset) { _, pt in
                    AreaMark(x: .value("Metres", pt[0]), y: .value("mph", pt[1]))
                        .foregroundStyle(LinearGradient(colors: [note.color.opacity(0.35), .clear], startPoint: .top, endPoint: .bottom))
                        .interpolationMethod(.catmullRom)
                    LineMark(x: .value("Metres", pt[0]), y: .value("mph", pt[1]))
                        .foregroundStyle(note.color)
                        .lineStyle(StrokeStyle(lineWidth: 3))
                        .interpolationMethod(.catmullRom)
                }
                RuleMark(x: .value("Turn-in", -CornerCoach.turnIn))
                    .foregroundStyle(.secondary)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    .annotation(position: .top, alignment: .leading) { Text("turn-in").font(.caption2).foregroundStyle(.secondary) }
                RuleMark(x: .value("Apex", 0))
                    .foregroundStyle(.primary.opacity(0.6))
                    .annotation(position: .top, alignment: .trailing) { Text("apex").font(.caption2.weight(.bold)) }
            }
            .chartXAxisLabel("feet to apex")
            .chartXAxis {
                AxisMarks(values: [-120, -60, 0, 60]) { v in
                    AxisGridLine()
                    AxisValueLabel { if let m = v.as(Double.self) { Text("\(Int(m * 3.28084))") } }
                }
            }
            .chartYAxisLabel("mph")
            .frame(height: 170)
        } else {
            Text("Speed trace is saved for runs from this version on.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// One corner as a big swipeable card.
struct CornerCard: View {
    let note: CornerCoachNote

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(note.index)")
                    .font(.system(size: 34, weight: .heavy, design: .rounded))
                    .foregroundStyle(note.color)
                VStack(alignment: .leading, spacing: 0) {
                    Text(note.label.capitalized).font(.headline)
                    Text("\(Int(note.minMph.rounded())) mph slowest").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Label(note.verdict.short, systemImage: note.icon)
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .background(note.color.opacity(0.2), in: Capsule())
                    .foregroundStyle(note.color)
            }
            CornerSpeedChart(note: note)
            Text(note.title).font(.subheadline.weight(.semibold))
            Text(note.tip).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .dashPanel(radius: 18)
    }
}

/// The interactive coach for one run: ring, habits, a map with every corner
/// coloured by how it went, and a swipeable card per corner. Tap a pin or a
/// habit to jump; swipe the cards to step through.
struct CoachDashboard: View {
    let notes: [CornerCoachNote]
    var title: String? = nil
    @State private var filter: CornerCoachNote.Verdict?
    @State private var selected: Int?
    @State private var position: MapCameraPosition = .automatic

    private var shown: [CornerCoachNote] { filter.map { f in notes.filter { $0.verdict == f } } ?? notes }

    var body: some View {
        VStack(spacing: 16) {
            HStack(spacing: 18) {
                CoachRing(percent: CornerCoach.cleanPercent(notes))
                VStack(alignment: .leading, spacing: 6) {
                    if let title { Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary) }
                    Text(CornerCoach.headline(notes) ?? "").font(.headline).fixedSize(horizontal: false, vertical: true)
                    Text("\(notes.count) corners read").font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            HabitChips(notes: notes, filter: $filter)

            Map(position: $position, selection: $selected) {
                ForEach(notes) { n in
                    Annotation("", coordinate: .init(latitude: n.lat, longitude: n.lng)) {
                        Text("\(n.index)")
                            .font(.system(size: selected == n.index ? 14 : 10, weight: .heavy, design: .rounded))
                            .foregroundStyle(.black)
                            .frame(width: selected == n.index ? 30 : 20, height: selected == n.index ? 30 : 20)
                            .background(n.color, in: Circle())
                            .overlay(Circle().stroke(.white, lineWidth: selected == n.index ? 3 : 1))
                            .opacity(filter == nil || filter == n.verdict ? 1 : 0.25)
                            .onTapGesture { withAnimation(.snappy) { selected = n.index } }
                    }
                    .tag(n.index)
                }
            }
            .mapStyle(.hybrid(elevation: .realistic, pointsOfInterest: .excludingAll))
            .frame(height: 240)
            .clipShape(RoundedRectangle(cornerRadius: 18))

            if shown.isEmpty {
                Text("No corners in this group.").font(.subheadline).foregroundStyle(.secondary)
            } else {
                TabView(selection: Binding(get: { selected ?? shown.first?.index ?? 0 },
                                           set: { v in withAnimation(.snappy) { selected = v } })) {
                    ForEach(shown) { n in
                        CornerCard(note: n).padding(.horizontal, 2).tag(n.index)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .frame(height: 380)
                Text("Swipe for the next corner · \(indexInShown(selected)) of \(shown.count)")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
        .onChange(of: selected) { _, v in
            guard let v, let n = notes.first(where: { $0.index == v }) else { return }
            withAnimation(.easeInOut) {
                position = .camera(MapCamera(centerCoordinate: .init(latitude: n.lat, longitude: n.lng), distance: 900, pitch: 50))
            }
        }
        .onChange(of: filter) { _, _ in selected = shown.first?.index }
    }

    private func indexInShown(_ index: Int?) -> Int {
        guard let index, let i = shown.firstIndex(where: { $0.index == index }) else { return 1 }
        return i + 1
    }
}

/// Post-run: compact ring and headline, opens the full coach.
struct CoachPanel: View {
    let notes: [CornerCoachNote]
    var title: String? = nil

    var body: some View {
        NavigationLink {
            PremiumGate(.coach) {
                ScrollView { CoachDashboard(notes: notes, title: title).padding() }
                    .appBackground()
            }
                .navigationTitle("Cornering coach")
                .navigationBarTitleDisplayMode(.inline)
        } label: {
            HStack(spacing: 14) {
                if Premium.isActive {
                    CoachRing(percent: CornerCoach.cleanPercent(notes), size: 72)
                } else {
                    PremiumCrown().font(.largeTitle).frame(width: 72, height: 72)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Label("Cornering coach", systemImage: "gauge.with.dots.needle.67percent").font(.headline)
                    Text(Premium.isActive ? CornerCoach.headline(notes) ?? "" : "All \(notes.count) corners of this run are graded and ready.").font(.subheadline).foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                    Text(Premium.isActive ? "Tap to replay every corner" : "See them with Premium").font(.caption.weight(.semibold)).foregroundStyle(Theme.accent)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").foregroundStyle(.secondary)
            }
            .padding()
            .dashPanel()
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("coachPanel")
    }
}

/// Drive details: the coach's take on each backroad of that drive.
struct TripCoachSection: View {
    let tripID: UUID
    var store: CoachedRoadStore = .shared

    var body: some View {
        let roads = store.roads(trip: tripID)
        if !roads.isEmpty {
            Section("Cornering coach") {
                ForEach(roads) { r in
                    NavigationLink {
                        PremiumGate(.coach) {
                            ScrollView { CoachDashboard(notes: r.notes, title: r.title).padding() }
                                .appBackground()
                        }
                        .navigationTitle("Cornering coach")
                        .navigationBarTitleDisplayMode(.inline)
                    } label: { row(r) }
                    .accessibilityIdentifier("tripCoach")
                }
            }
            .task { await store.nameMissing() }
        }
    }

    private func row(_ r: CoachedRoad) -> some View {
        HStack(spacing: 12) {
            if Premium.isActive {
                CoachRing(percent: CornerCoach.cleanPercent(r.notes), size: 52)
            } else {
                PremiumCrown().font(.title2).frame(width: 52, height: 52)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(r.title).font(.headline)
                Text(String(format: "%d corners · %.1f mi", r.notes.count, r.miles))
                    .font(.caption).foregroundStyle(.secondary)
                Text(Premium.isActive ? CornerCoach.headline(r.notes) ?? "" : "Graded and ready. See them with Premium.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// Garage card: your cornering at a glance.
struct CoachGarageCard: View {
    var runs: RunStore = .shared
    var roads: CoachedRoadStore = .shared

    var body: some View {
        let recent: [CornerCoachNote] = !Premium.isActive ? [] : CoachSession.all(runs: runs.records, roads: roads.records).prefix(10).flatMap(\.notes)
        HStack(spacing: 16) {
            CoachRing(percent: CornerCoach.cleanPercent(recent), size: 84)
            VStack(alignment: .leading, spacing: 6) {
                HStack { Text("Cornering coach").font(.title3.bold()); PremiumCrown().font(.caption) }
                if recent.isEmpty {
                    Text("Drive any mountain road or backroad and every corner gets graded.").font(.subheadline).foregroundStyle(.secondary)
                } else {
                    HStack(spacing: 12) {
                        mini(recent.filter { $0.verdict == .lateBrake }.count, "late brake", .orange)
                        mini(recent.filter { $0.verdict == .earlyThrottle }.count, "early gas", .yellow)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 6)
    }

    private func mini(_ n: Int, _ label: String, _ c: Color) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("\(n)").font(.system(.title3, design: .rounded).weight(.bold)).foregroundStyle(c)
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
    }
}

/// Garage > Cornering coach: the latest run or backroad in full, trends across recent ones.
struct CornerCoachIntro: View {
    var runs: RunStore = .shared
    var roads: CoachedRoadStore = .shared
    @State private var pick = 0

    private var coached: [CoachSession] {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "SWCoachDemo") {
            return CoachSession.all(runs: [CoachDemo.record()], roads: [])
        }
        #endif
        return CoachSession.all(runs: runs.records, roads: roads.records)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if coached.isEmpty {
                    ContentUnavailableView {
                        Label("No corners yet", systemImage: "road.lanes.curved.right")
                    } description: {
                        Text("Drive any mountain road or backroad, with or without a route, while your drive is recording. The coach finds the winding parts and reads your speed through every corner: brake before turn-in, power after the apex. No lap times. Posted limits govern.")
                    }
                } else {
                    if coached.count > 1 {
                        Picker("Drive", selection: $pick) {
                            ForEach(Array(coached.prefix(10).enumerated()), id: \.offset) { i, r in
                                Text("\(r.name) · \(r.start.formatted(date: .abbreviated, time: .omitted))").tag(i)
                            }
                        }
                        .pickerStyle(.menu)
                        trend
                    }
                    let r = coached[min(pick, coached.count - 1)]
                    CoachDashboard(notes: r.notes, title: "\(r.name) · \(r.start.formatted(date: .abbreviated, time: .shortened))")
                        .id(r.id)
                }
            }
            .padding()
        }
        .appBackground()
        .navigationTitle("Cornering coach")
        .task { await roads.nameMissing() }
    }

    /// Clean-corner % per run or backroad, oldest to newest.
    private var trend: some View {
        let pts = Array(coached.prefix(10).reversed().enumerated()).map { ($0.offset + 1, CornerCoach.cleanPercent($0.element.notes)) }
        return VStack(alignment: .leading, spacing: 6) {
            Text("Clean corners, last \(pts.count) drives").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Chart(pts, id: \.0) { p in
                BarMark(x: .value("Drive", p.0), y: .value("Clean %", p.1))
                    .foregroundStyle(p.1 >= 70 ? Color.green : p.1 >= 40 ? .yellow : .orange)
                    .cornerRadius(4)
            }
            .chartYScale(domain: 0...100)
            .chartXAxis(.hidden)
            .frame(height: 90)
        }
        .padding()
        .dashPanel()
    }
}

#if DEBUG
/// Screenshot data: a plausible Hicks Rd run.
@MainActor
enum CoachDemo {
    static func record() -> RunRecord {
        let real = RoadStore.shared.road(id: "rd-hicks")?.corners.prefix(14).map { ($0.callout, $0.coordinate.latitude, $0.coordinate.longitude, Double($0.grade)) } ?? []
        // Fallback when the road store hasn't loaded yet: points along Hicks Rd (Camden → Viewpoint → Alamitos).
        let corners: [(String, Double, Double, Double)] = !real.isEmpty ? Array(real) : (0..<14).map { i in
            let t = Double(i) / 13
            let (a, b, u) = t < 0.5 ? ((37.226472, -121.904222), (37.19562, -121.876335), t * 2) : ((37.19562, -121.876335), (37.160992, -121.842929), (t - 0.5) * 2)
            let wiggle = (i % 2 == 0 ? 1.0 : -1.0) * 0.0012
            return ("\(["Left", "Right"][i % 2]) \(2 + i % 4)", a.0 + (b.0 - a.0) * u + wiggle, a.1 + (b.1 - a.1) * u - wiggle, Double(2 + i % 4))
        }
        let verdicts: [CornerCoachNote.Verdict] = [.good, .good, .lateBrake, .good, .earlyThrottle, .good, .good, .lateBrake, .good, .coasting, .good, .earlyThrottle, .good, .good]
        var notes: [CornerCoachNote] = []
        for (i, c) in corners.enumerated() {
            let v = verdicts[i % verdicts.count]
            let base = 18.0 + c.3 * 4
            let profile: [[Double]] = stride(from: -120.0, through: 60, by: 10).map { d in
                let slow: Double
                switch v {
                case .lateBrake: slow = d < -10 ? base + 12 : base + max(0, d) * 0.15
                case .earlyThrottle: slow = d < -60 ? base + 10 + d * 0.05 : base + (d + 60) * 0.08
                case .coasting: slow = base + 2
                case .good: slow = d < -30 ? base + min(12, (-30 - d) * 0.15) : base + max(0, d) * 0.2
                }
                return [d, (slow * 10).rounded() / 10]
            }
            notes.append(.init(index: i + 1, label: c.0, lat: c.1, lng: c.2,
                               verdict: v, minMph: base, profile: profile))
        }
        var r = RunRecord(routeName: "Hicks Rd", start: Date().addingTimeInterval(-3600), end: Date(), miles: 7.8, maxMph: 41,
                          corners: notes.count, camerasPassed: 0, missedTurns: 0, overLimitAlerts: 0, signalLosses: 0, cleanRunScore: 96)
        r.coaching = notes
        return r
    }
}
#endif
