import CoreLocation
import MapKit
import Observation
import SwiftUI

/// Conquer the map: how much of each catalogue road you've driven, from your
/// own drive history and runs (on this phone only), plus badges.
enum RoadCoverage {
    static let sampleM = 50.0          // check the road every 50 m
    static let toleranceM = 35.0       // a recorded point this close counts
    static let conqueredAt = 0.85      // share of samples driven to "conquer" a road

    /// Share (0…1) of the road line that lies near any recorded path.
    static func fraction(line: [[Double]], paths: [[[Double]]]) -> Double {
        let samples = resample(line)
        guard !samples.isEmpty else { return 0 }
        let grid = PointGrid(paths.flatMap { $0 })
        let hit = samples.filter { grid.hasPoint(near: $0, within: toleranceM) }.count
        return Double(hit) / Double(samples.count)
    }

    static func resample(_ line: [[Double]]) -> [[Double]] {
        guard let first = line.first.map({ Array($0.prefix(2)) }), first.count == 2 else { return [] }
        var out = [first]
        var carry = 0.0
        for i in 1..<line.count {
            let a = line[i - 1], b = line[i]
            let seg = metres(a, b)
            guard seg > 0 else { continue }
            var d = sampleM - carry
            while d <= seg {
                let t = d / seg
                out.append([a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t])
                d += sampleM
            }
            carry = seg - (d - sampleM)
        }
        return out
    }

    static func metres(_ a: [Double], _ b: [Double]) -> Double {
        let kx = 111_320 * cos(a[0] * .pi / 180)
        return hypot((b[1] - a[1]) * kx, (b[0] - a[0]) * 110_540)
    }

    /// Recorded points bucketed into ~110 m cells, so checks stay fast with
    /// thousands of points.
    struct PointGrid {
        static let cell = 0.001
        private var cells: [Int64: [[Double]]] = [:]

        init(_ points: [[Double]]) {
            for p in points where p.count >= 2 { cells[Self.key(p[0], p[1]), default: []].append(Array(p.prefix(2))) }
        }

        static func key(_ lat: Double, _ lng: Double) -> Int64 {
            Int64((lat / cell).rounded(.down)) &* 1_000_003 &+ Int64((lng / cell).rounded(.down))
        }

        func hasPoint(near p: [Double], within m: Double) -> Bool {
            for dy in -1...1 {
                for dx in -1...1 {
                    let k = Self.key(p[0] + Double(dy) * Self.cell, p[1] + Double(dx) * Self.cell)
                    if cells[k]?.contains(where: { RoadCoverage.metres(p, $0) <= m }) ?? false { return true }
                }
            }
            return false
        }
    }
}

/// An achievement for conquering roads.
struct CoverageBadge: Identifiable, Hashable {
    let id: String
    let title: String
    let detail: String
    let icon: String
    let earned: Bool
    /// 0…1 toward earning it.
    let progress: Double

    /// Badges from the conquered roads. Pure, so it's unit-tested.
    static func all(conquered: [DriveEntry], stats: [String: DriveShape]) -> [CoverageBadge] {
        let n = conquered.count
        func count(_ goal: Int, id: String, title: String, icon: String) -> CoverageBadge {
            CoverageBadge(id: id, title: title, detail: "Conquer \(goal) road\(goal == 1 ? "" : "s")", icon: icon,
                          earned: n >= goal, progress: min(1, Double(n) / Double(goal)))
        }
        func type(_ t: DriveType, id: String, title: String) -> CoverageBadge {
            let has = conquered.contains { $0.types.contains(t) }
            return CoverageBadge(id: id, title: title, detail: "Conquer a \(t.title.lowercased()) road", icon: t.icon,
                                 earned: has, progress: has ? 1 : 0)
        }
        let corners = conquered.reduce(0.0) { sum, d in
            sum + (stats[d.id].map { $0.cornersPerMile * $0.lengthMi } ?? 0)
        }
        let miles = conquered.reduce(0.0) { $0 + (stats[$1.id]?.lengthMi ?? 0) }
        let typesDone = DriveType.allCases.filter { t in conquered.contains { $0.types.contains(t) } }.count
        return [
            count(1, id: "first", title: "First Conquest", icon: "flag.fill"),
            count(5, id: "five", title: "Local", icon: "map.fill"),
            count(10, id: "ten", title: "Regular", icon: "star.fill"),
            count(25, id: "twentyfive", title: "Cartographer", icon: "globe.americas.fill"),
            type(.tight, id: "tight", title: "Hairpin Hunter"),
            type(.flowing, id: "flowing", title: "Flow State"),
            type(.sweepers, id: "sweepers", title: "Sweeper"),
            type(.climb, id: "climb", title: "Summit"),
            type(.cruise, id: "cruise", title: "Sunday Cruiser"),
            CoverageBadge(id: "fullset", title: "Full Set", detail: "Conquer one road of every kind", icon: "square.grid.3x3.fill",
                          earned: typesDone == DriveType.allCases.count,
                          progress: Double(typesDone) / Double(DriveType.allCases.count)),
            CoverageBadge(id: "corners500", title: "500 Corners", detail: "500 corners across conquered roads", icon: "arrow.triangle.turn.up.right.diamond.fill",
                          earned: corners >= 500, progress: min(1, corners / 500)),
            CoverageBadge(id: "miles50", title: "50 Twisty Miles", detail: "50 miles of conquered road", icon: "road.lanes",
                          earned: miles >= 50, progress: min(1, miles / 50)),
        ]
    }
}

/// Coverage for every traced catalogue road, recomputed off the main thread.
@MainActor
@Observable
final class CoverageStore {
    static let shared = CoverageStore()

    private(set) var fractions: [String: Double] = [:]
    private(set) var isComputing = false
    private(set) var lastComputed: Date?

    var catalog: DriveCatalog { .shared }
    var traced: [DriveEntry] { catalog.drives.filter { !catalog.line($0).isEmpty } }
    var conquered: [DriveEntry] { traced.filter { (fractions[$0.id] ?? 0) >= RoadCoverage.conqueredAt } }
    var badges: [CoverageBadge] { CoverageBadge.all(conquered: conquered, stats: catalog.stats) }

    func refresh() async {
        guard !isComputing else { return }
        isComputing = true
        defer { isComputing = false }
        var paths = HistoryStore.shared.trips.map(\.path)
        paths += RunStore.shared.records.map(\.path)
        paths = paths.filter { $0.count > 1 }
        #if DEBUG
        // CI: pretend the SJ Special was driven so the screen has something to show.
        if UserDefaults.standard.bool(forKey: "SWCoverageDemo"), let g = catalog.geometry["sv-hicks"] { paths.append(g.points) }
        #endif
        let lines = traced.map { ($0.id, catalog.geometry[$0.survey]?.points ?? []) }
        let recorded = paths
        let result = await Task.detached(priority: .utility) {
            var out: [String: Double] = [:]
            for (id, line) in lines { out[id] = RoadCoverage.fraction(line: line, paths: recorded) }
            return out
        }.value
        fractions = result
        lastComputed = Date()
        print("SpeedWatch COVERAGE conquered=\(conquered.count)/\(traced.count) started=\(result.values.filter { $0 > 0 }.count)"); fflush(stdout)
    }
}

/// Navigation value for the coverage screen.
struct CoverageDestination: Hashable {}

/// Twisties > Conquer the map.
struct CoverageScreen: View {
    var store: CoverageStore = .shared
    @State private var position: MapCameraPosition = .region(
        MKCoordinateRegion(center: .init(latitude: 37.22, longitude: -121.98),
                           span: .init(latitudeDelta: 0.7, longitudeDelta: 0.7)))

    private func color(_ f: Double) -> Color {
        f >= RoadCoverage.conqueredAt ? .green : f > 0.05 ? .orange : .gray.opacity(0.7)
    }

    var body: some View {
        List {
            Section {
                Map(position: $position) {
                    UserAnnotation()
                    ForEach(store.traced) { d in
                        MapPolyline(coordinates: store.catalog.line(d))
                            .stroke(color(store.fractions[d.id] ?? 0), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    }
                }
                .mapStyle(.standard(elevation: .realistic, pointsOfInterest: .excludingAll))
                .frame(height: 280)
                .listRowInsets(EdgeInsets())
                HStack(spacing: 14) {
                    legend(.green, "Conquered")
                    legend(.orange, "Started")
                    legend(.gray, "Not yet")
                }
                .font(.caption)
            }
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text("\(store.conquered.count) of \(store.traced.count) roads conquered")
                        .font(.headline)
                    ProgressView(value: Double(store.conquered.count), total: Double(max(store.traced.count, 1)))
                        .tint(Theme.accent)
                    Text("Drive at least 85% of a road to conquer it. Counted from your drives and runs on this phone.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .accessibilityIdentifier("coverageSummary")
            }
            Section("Badges") {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 12)], spacing: 12) {
                    ForEach(store.badges) { b in BadgeTile(badge: b) }
                }
                .padding(.vertical, 6)
            }
            Section("Roads") {
                ForEach(store.traced.sorted { (store.fractions[$0.id] ?? 0) > (store.fractions[$1.id] ?? 0) }) { d in
                    let f = store.fractions[d.id] ?? 0
                    HStack {
                        Image(systemName: f >= RoadCoverage.conqueredAt ? "flag.checkered" : "circle.dashed")
                            .foregroundStyle(color(f))
                        VStack(alignment: .leading) {
                            Text(d.name)
                            Text(d.segment).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text("\(Int((f * 100).rounded()))%").monospacedDigit().foregroundStyle(.secondary)
                    }
                }
            }
        }
        .appBackground()
        .navigationTitle("Conquer the map")
        .navigationBarTitleDisplayMode(.inline)
        .overlay { if store.isComputing && store.lastComputed == nil { ProgressView() } }
        .task { await store.refresh() }
    }

    private func legend(_ c: Color, _ t: String) -> some View {
        HStack(spacing: 4) { Capsule().fill(c).frame(width: 16, height: 4); Text(t) }
    }
}

struct BadgeTile: View {
    let badge: CoverageBadge

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                Circle().fill(badge.earned ? Theme.accent.opacity(0.25) : Color.gray.opacity(0.15))
                Circle().trim(from: 0, to: badge.progress)
                    .stroke(badge.earned ? Theme.accent : .gray, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Image(systemName: badge.icon).font(.title3)
                    .foregroundStyle(badge.earned ? Theme.accent : .secondary)
            }
            .frame(width: 54, height: 54)
            Text(badge.title).font(.caption.weight(.semibold)).multilineTextAlignment(.center)
            Text(badge.detail).font(.caption2).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .opacity(badge.earned ? 1 : 0.75)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(badge.title), \(badge.earned ? "earned" : "not earned yet"). \(badge.detail)")
    }
}
