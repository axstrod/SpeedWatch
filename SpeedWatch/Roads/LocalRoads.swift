import CoreLocation
import MapKit
import Observation
import SwiftUI

/// A local hill-road area (Milpitas hills first): every public backroad in it,
/// measured from map lines, with a traffic estimate and what riders and
/// drivers say about it online. Bundled as milpitas.roads.json + milpitas.geometry.json.
struct LocalRoad: Codable, Identifiable, Hashable {
    struct Say: Codable, Hashable {
        var text: String
        var src: String
    }
    let id: String
    var name: String
    var segment: String
    var types: [DriveType]
    /// 1 = almost nobody, 5 = busy (cars, bikes, people on foot).
    var traffic: Int
    var trafficNote: String
    var notes: String
    var cautions: [String]
    var says: [Say]
    var pullouts: [DriveEntry.Pullout]
    var accessPointsPerMi: Double
    /// A whole road or loop made of other entries; drawn on the map only when picked.
    var combo: Bool? = false

    /// The same road as a catalogue entry, so the shared drive card can show it.
    var entry: DriveEntry {
        DriveEntry(id: id, name: name, segment: segment, survey: id, types: types, pullouts: pullouts,
                   notes: notes, cautions: cautions, verified: "measured", sources: [])
    }
}

enum LocalSort: String, CaseIterable, Identifiable {
    case longest, quiet, twisty, straight, technical, climb, steep
    var id: Self { self }

    var title: String {
        switch self {
        case .longest: "Longest"
        case .quiet: "Least traffic"
        case .twisty: "Twistiest"
        case .straight: "Straightest"
        case .technical: "Most technical"
        case .climb: "Biggest climb"
        case .steep: "Steepest"
        }
    }

    var icon: String {
        switch self {
        case .longest: "ruler"
        case .quiet: "car.side"
        case .twisty: "point.topleft.down.to.point.bottomright.curvepath.fill"
        case .straight: "arrow.up"
        case .technical: "exclamationmark.triangle"
        case .climb: "mountain.2.fill"
        case .steep: "chart.line.uptrend.xyaxis"
        }
    }

    var basis: String {
        switch self {
        case .longest: "Measured length of the stretch."
        case .quiet: "Fewest cars, bikes and people on foot. Based on driveways and side streets per mile, plus what locals report about commuters and cyclists."
        case .twisty: "Corners per mile."
        case .straight: "Fewest corners per mile."
        case .technical: "Tight corners (hairpins and slow bends) per mile."
        case .climb: "Height gained from the lowest point to the highest."
        case .steep: "Average grade of the climb."
        }
    }
}

@MainActor
@Observable
final class LocalRoads {
    static let milpitas = LocalRoads(resource: "milpitas")

    struct File: Codable {
        var asOf: String
        var name: String
        var center: [Double]
        var roads: [LocalRoad]
        var status: String
        var notIncluded: [String]
    }

    private(set) var name = ""
    private(set) var roads: [LocalRoad] = []
    private(set) var status = ""
    private(set) var notIncluded: [String] = []
    private(set) var asOf = ""
    private(set) var center = CLLocationCoordinate2D(latitude: 37.45, longitude: -121.84)
    private(set) var geometry: [String: RoadGeometry] = [:]
    private(set) var shapes: [String: DriveShape] = [:]

    init(resource: String, bundle: Bundle = .main) {
        let dec = RoadStore.decoder
        if let url = bundle.url(forResource: "\(resource).roads", withExtension: "json"),
           let data = try? Data(contentsOf: url) {
            do {
                let f = try dec.decode(File.self, from: data)
                name = f.name; roads = f.roads; status = f.status; notIncluded = f.notIncluded; asOf = f.asOf
                if f.center.count == 2 { center = .init(latitude: f.center[0], longitude: f.center[1]) }
            } catch { print("SpeedWatch: \(resource).roads.json failed: \(error)"); fflush(stdout) }
        }
        if let url = bundle.url(forResource: "\(resource).geometry", withExtension: "json"),
           let data = try? Data(contentsOf: url) {
            do {
                geometry = try dec.decode(RoadStore.GeometryFile.self, from: data).roads
                    .mapValues { g in var g = g; g.elevations = LocalRoads.denoised(g.elevations); return g }
            }
            catch { print("SpeedWatch: \(resource).geometry.json failed: \(error)"); fflush(stdout) }
        }
        for r in roads {
            guard let g = geometry[r.id], g.points.count > 2 else { continue }
            var shape = DriveShape(geometry: g)
            // "Climb" here is bottom to top, so it doesn't depend on which end you start from.
            if let lo = g.elevations.min(), let hi = g.elevations.max() { shape.climbFt = (hi - lo) * 3.28084 }
            shapes[r.id] = shape
        }
    }

    func line(_ r: LocalRoad) -> [CLLocationCoordinate2D] { geometry[r.id]?.coordinates ?? [] }
    func road(_ id: String) -> LocalRoad? { roads.first { $0.id == id } }

    /// Average grade in percent: bottom-to-top rise over the length.
    func gradePct(_ r: LocalRoad) -> Double? {
        guard let s = shapes[r.id], s.lengthMi > 0, let e = geometry[r.id]?.elevations, let lo = e.min(), let hi = e.max() else { return nil }
        return (hi - lo) * 3.28084 / (s.lengthMi * 5280) * 100
    }

    /// The elevation model (90 m grid) wobbles a few metres from sample to
    /// sample, which adds up to fake climbing on long roads. Hold the last
    /// value until the road really moves more than 6 m up or down.
    nonisolated static func denoised(_ e: [Double], step: Double = 6) -> [Double] {
        // A 5-sample median first knocks out single-cell spikes off the hillside.
        // The two samples at each end are kept as they are.
        let med = e.indices.map { i -> Double in
            guard i >= 2, i + 2 < e.count else { return e[i] }
            return e[(i - 2)...(i + 2)].sorted()[2]
        }
        guard var held = med.first else { return e }
        return med.map { v in
            if abs(v - held) > step { held = v }
            return held
        }
    }

    /// Sort key, bigger first.
    func value(_ r: LocalRoad, _ sort: LocalSort) -> Double {
        let s = shapes[r.id]
        switch sort {
        case .longest: return s?.lengthMi ?? 0
        case .quiet: return -(Double(r.traffic) * 10 + r.accessPointsPerMi)
        case .twisty: return s?.cornersPerMile ?? 0
        case .straight: return -(s?.cornersPerMile ?? 99)
        case .technical: return s?.tightPerMile ?? 0
        case .climb: return s?.climbFt ?? 0
        case .steep: return gradePct(r) ?? 0
        }
    }

    func ranked(_ sort: LocalSort) -> [LocalRoad] {
        roads.sorted { value($0, sort) > value($1, sort) }
    }

    /// What the row shows for a sort.
    func label(_ r: LocalRoad, _ sort: LocalSort) -> String {
        let s = shapes[r.id]
        switch sort {
        case .longest: return s.map { String(format: "%.1f mi", $0.lengthMi) } ?? "--"
        case .quiet: return LocalRoads.trafficWord(r.traffic)
        case .twisty, .straight: return s.map { String(format: "%.0f crn/mi", $0.cornersPerMile) } ?? "--"
        case .technical: return s.map { String(format: "%.1f tight/mi", $0.tightPerMile) } ?? "--"
        case .climb: return s?.climbFt.map { String(format: "%.0f ft", $0) } ?? "--"
        case .steep: return gradePct(r).map { String(format: "%.1f%%", $0) } ?? "--"
        }
    }

    static func trafficWord(_ t: Int) -> String {
        switch t {
        case ...1: "Very quiet"
        case 2: "Quiet"
        case 3: "Some traffic"
        case 4: "Busy"
        default: "Very busy"
        }
    }

    static func trafficColor(_ t: Int) -> Color {
        switch t {
        case ...1: .green
        case 2: .mint
        case 3: .yellow
        case 4: .orange
        default: .red
        }
    }
}

/// Drive tab › Backroads: a map of every Milpitas hill road and rankings.
struct LocalRoadsScreen: View {
    var area = LocalRoads.milpitas
    var onRoute: (CLLocationCoordinate2D, String) -> Void
    @Environment(\.dismiss) private var dismiss
    @AppStorage("localRoadsSort") private var sortRaw = LocalSort.longest.rawValue
    @State private var path: [String] = []
    @State private var focus: String?
    @State private var position: MapCameraPosition = .region(MKCoordinateRegion(
        center: .init(latitude: 37.47, longitude: -121.825), span: .init(latitudeDelta: 0.2, longitudeDelta: 0.15)))

    private var sort: LocalSort { LocalSort(rawValue: sortRaw) ?? .longest }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    // The map is dropped while a road page is open (keeps memory down on device).
                    if path.isEmpty { map } else { Color.clear.frame(height: 280) }
                    sortChips
                } footer: {
                    Text(sort.basis)
                }
                Section {
                    ForEach(Array(area.ranked(sort).enumerated()), id: \.element.id) { i, r in
                        NavigationLink(value: r.id) { row(r, rank: i + 1) }
                            .accessibilityIdentifier("localRoad-\(r.id)")
                    }
                } header: {
                    Text("\(area.roads.count) roads · ranked by \(sort.title.lowercased())")
                }
                Section {
                    Label(area.status, systemImage: "exclamationmark.triangle").font(.footnote)
                    if !area.notIncluded.isEmpty {
                        Text("Left out: " + area.notIncluded.joined(separator: "; ") + ".")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Text("Lines and corners measured from map data on \(area.asOf). Traffic is an estimate. Stick to the limit: these are shared roads with blind corners.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .appBackground()
            .navigationTitle(area.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .navigationDestination(for: String.self) { id in
                if let r = area.road(id) {
                    LocalRoadDetail(area: area, road: r, onRoute: { c, n in dismiss(); onRoute(c, n) })
                }
            }
            #if DEBUG
            .task {
                let d = UserDefaults.standard
                if let s = d.string(forKey: "SWBackroadsSort"), LocalSort(rawValue: s) != nil { sortRaw = s }
                if let id = d.string(forKey: "SWBackroad"), area.road(id) != nil, path.isEmpty { path = [id] }
                print("SpeedWatch BACKROADS \(area.roads.count) roads, \(area.shapes.count) measured, sort \(sort.rawValue): "
                      + area.ranked(sort).map { "\($0.id)=\(area.label($0, sort))" }.joined(separator: ", "))
                fflush(stdout)
            }
            #endif
        }
    }

    private var map: some View {
        let ranked = area.ranked(sort)
        return Map(position: $position) {
            UserAnnotation()
            ForEach(Array(ranked.enumerated()), id: \.element.id) { i, r in
                let line = area.line(r)
                if line.count > 1, r.combo != true || focus == r.id {
                    MapPolyline(coordinates: line)
                        .stroke(color(rank: i, id: r.id), style: StrokeStyle(lineWidth: focus == r.id ? 7 : 5, lineCap: .round, lineJoin: .round))
                    Annotation("", coordinate: line[line.count / 2]) {
                        Text("\(i + 1)")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.black)
                            .frame(width: 22, height: 22)
                            .background(color(rank: i, id: r.id), in: Circle())
                            .overlay(Circle().stroke(.white, lineWidth: 1.5))
                            .onTapGesture { focus = r.id; frame(r) }
                    }
                }
            }
        }
        .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
        .frame(height: 280)
        .listRowInsets(EdgeInsets())
        .accessibilityLabel("Map of \(area.roads.count) Milpitas hill roads")
    }

    private func color(rank i: Int, id: String) -> Color {
        if let focus { return focus == id ? Theme.accent : .gray.opacity(0.45) }
        return i < 3 ? Theme.accent : (i < 6 ? Theme.accent.opacity(0.55) : .gray.opacity(0.6))
    }

    private var sortChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(LocalSort.allCases) { s in
                    Button { sortRaw = s.rawValue; focus = nil } label: {
                        Label(s.title, systemImage: s.icon)
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 10).padding(.vertical, 7)
                            .foregroundStyle(s == sort ? .black : .primary)
                            .background(s == sort ? Theme.accent : Color.secondary.opacity(0.15), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(s == sort ? .isSelected : [])
                }
            }
            .padding(.vertical, 2)
        }
        .accessibilityIdentifier("backroadsSort")
    }

    private func row(_ r: LocalRoad, rank: Int) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(rank)").font(Theme.instrument(18, weight: .bold)).foregroundStyle(Theme.accent).frame(minWidth: 22)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(r.name).font(.headline)
                    if r.combo == true {
                        Text(r.id == "mp-loop" ? "LOOP" : "FULL RUN").font(.caption2.weight(.bold))
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(Theme.accent.opacity(0.25), in: Capsule())
                    }
                }
                Text(r.segment).font(.caption).foregroundStyle(.secondary)
                HStack(spacing: 6) {
                    Circle().fill(LocalRoads.trafficColor(r.traffic)).frame(width: 8, height: 8)
                    Text(LocalRoads.trafficWord(r.traffic)).font(.caption2).foregroundStyle(.secondary)
                    if let s = area.shapes[r.id] {
                        Text(String(format: "· %.1f mi · %.0f crn/mi", s.lengthMi, s.cornersPerMile)).font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
            Spacer()
            Text(area.label(r, sort)).font(Theme.instrument(13, weight: .bold))
        }
        .accessibilityElement(children: .combine)
    }

    private func frame(_ r: LocalRoad) {
        let line = area.line(r)
        guard !line.isEmpty else { return }
        let lats = line.map(\.latitude), lngs = line.map(\.longitude)
        withAnimation {
            position = .region(MKCoordinateRegion(
                center: .init(latitude: (lats.max()! + lats.min()!) / 2, longitude: (lngs.max()! + lngs.min()!) / 2),
                span: .init(latitudeDelta: max(0.015, (lats.max()! - lats.min()!) * 1.5), longitudeDelta: max(0.015, (lngs.max()! - lngs.min()!) * 1.5))))
        }
    }
}

/// One backroad: measured shape, traffic, what people say, route to the start.
struct LocalRoadDetail: View {
    let area: LocalRoads
    let road: LocalRoad
    var onRoute: (CLLocationCoordinate2D, String) -> Void

    var body: some View {
        List {
            Section {
                DriveCard(entry: road.entry, shape: area.shapes[road.id], distanceMi: nil, rank: rank,
                          onFocus: {}, onRoute: onRoute, start: area.line(road).first, line: area.line(road))
            }
            Section("Rankings") {
                ForEach(LocalSort.allCases) { s in
                    let pos = (area.ranked(s).firstIndex(of: road) ?? 0) + 1
                    LabeledContent {
                        Text("#\(pos) of \(area.roads.count) · \(area.label(road, s))").font(Theme.instrument(13))
                    } label: {
                        Label(s.title, systemImage: s.icon)
                    }
                }
            }
            Section("Traffic") {
                HStack {
                    Circle().fill(LocalRoads.trafficColor(road.traffic)).frame(width: 12, height: 12)
                    Text(LocalRoads.trafficWord(road.traffic)).font(.headline)
                }
                Text(road.trafficNote).font(.subheadline)
                Text(String(format: "%.0f driveways and side streets per mile", road.accessPointsPerMi))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if !road.says.isEmpty {
                Section("What people say") {
                    ForEach(road.says, id: \.self) { s in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(s.text).font(.subheadline)
                            Text("Paraphrased from \(s.src)").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .appBackground()
        .navigationTitle(road.name)
        .navigationBarTitleDisplayMode(.inline)
    }

    private var rank: Int { (area.ranked(.longest).firstIndex(of: road) ?? 0) + 1 }
}
