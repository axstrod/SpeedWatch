import CoreLocation
import MapKit
import SwiftUI

/// Twisties tab: split map and sortable road index.
struct RoadsScreen: View {
    var store: RoadStore = .shared
    var location: LocationService? = AppModel.shared.trip.location
    var routes: RouteStore = .shared

    enum Sort: String, CaseIterable, Identifiable {
        case distance = "Distance", technical = "Technical", corners = "Corner density",
             climb = "Elevation gain", clean = "Clean-run odds"
        var id: Self { self }
    }
    @AppStorage("roadSort") private var sort: Sort = .distance
    @State private var position: MapCameraPosition = .region(
        MKCoordinateRegion(center: .init(latitude: 37.25, longitude: -122.05),
                           span: .init(latitudeDelta: 0.75, longitudeDelta: 0.75)))
    @State private var path = NavigationPath()

    private var origin: CLLocationCoordinate2D {
        location?.fix?.coordinate ?? .init(latitude: 37.3382, longitude: -121.8863)
    }

    private func distanceMi(_ r: Road) -> Double? {
        guard let s = r.start else { return nil }
        return CLLocation(latitude: s.latitude, longitude: s.longitude)
            .distance(from: CLLocation(latitude: origin.latitude, longitude: origin.longitude)) / 1609.344
    }

    private var sorted: [Road] {
        store.roads.sorted { a, b in
            switch sort {
            case .distance: (distanceMi(a) ?? .infinity) < (distanceMi(b) ?? .infinity)
            case .technical: (a.scores.technical, a.scores.punishment) > (b.scores.technical, b.scores.punishment)
            case .corners: (a.metrics?.cornersPerMile ?? 0) > (b.metrics?.cornersPerMile ?? 0)
            case .climb: (a.metrics?.elevationGainM ?? 0) > (b.metrics?.elevationGainM ?? 0)
            case .clean: a.scores.cleanRun > b.scores.cleanRun
            }
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
            VStack(spacing: 0) {
                map
                    .frame(height: 260)
                list
            }
            .appBackground()
            .navigationTitle(SectionName.title)
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: String.self) { id in
                if let r = store.road(id: id) { RoadDetailView(road: r) }
            }
            .navigationDestination(for: SavedRoute.self) { r in BriefingView(route: r) }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Picker("Sort by", selection: $sort) {
                            ForEach(Sort.allCases) { Text($0.rawValue).tag($0) }
                        }
                    } label: {
                        Label("Sort", systemImage: "arrow.up.arrow.down")
                    }
                    .accessibilityIdentifier("roadSort")
                }
            }
            #if DEBUG
            .onAppear {
                let d = UserDefaults.standard
                if let id = d.string(forKey: "SWRoad"), path.isEmpty { path.append(id) }
                if let t = d.string(forKey: "SWRunTemplate"), path.isEmpty,
                   let r = RouteTemplates.all.first(where: { $0.templateID == t }) { path.append(r) }
            }
            #endif
            .task { if !store.missingGeometry.isEmpty || store.roads.contains(where: { $0.geometry?.elevations.isEmpty ?? true }) { await store.deriveMissing() } }
        }
    }

    private var map: some View {
        Map(position: $position) {
            UserAnnotation()
            ForEach(store.roads) { r in
                if let g = r.geometry {
                    MapPolyline(coordinates: g.coordinates)
                        .stroke(DifficultyColor.color(r.scores.technical), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                }
                if let s = r.start {
                    Annotation(r.name, coordinate: s, anchor: .center) {
                        Button { path.append(r.id) } label: {
                            Text(r.seed.aliases?.first ?? String(r.name.prefix(1)))
                                .font(Theme.instrument(10, weight: .bold))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 5).frame(minWidth: 22, minHeight: 22)
                                .background(DifficultyColor.color(r.scores.technical), in: Capsule())
                        }
                        .accessibilityLabel(r.name)
                    }
                    .annotationTitles(.hidden)
                }
            }
        }
        .mapStyle(.standard(elevation: .realistic, emphasis: .muted, pointsOfInterest: .excludingAll))
        .mapControls { MapUserLocationButton() }
    }

    private var list: some View {
        List {
            if store.isDeriving {
                Label("Loading road lines and elevation…", systemImage: "arrow.triangle.2.circlepath")
                    .font(.footnote).foregroundStyle(.secondary)
            } else if let e = store.lastError, !store.missingGeometry.isEmpty {
                Label(e, systemImage: "wifi.slash").font(.footnote).foregroundStyle(.secondary)
            }
            Section {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(routes.records + RouteTemplates.all) { t in
                            NavigationLink(value: t) { RouteTile(route: t, roads: store) }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("routeTemplate")
                        }
                    }
                    .padding(.horizontal)
                }
                .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
            } header: {
                Text("Runs: ready to go")
            }
            Section {
                ForEach(sorted) { r in
                    NavigationLink(value: r.id) { RoadRow(road: r, distanceMi: distanceMi(r)) }
                        .accessibilityIdentifier("roadRow")
                }
            } header: {
                Text("\(store.roads.count) roads · sorted by \(sort.rawValue.lowercased())")
            } footer: {
                Text("Spirited driving, not racing. Conditions change; posted limits govern.")
            }
        }
        .listStyle(.plain)
    }
}

/// A route template or saved route as a tile.
struct RouteTile: View {
    let route: SavedRoute
    let roads: RoadStore

    var body: some View {
        let rs = route.roadIDs.compactMap { roads.road(id: $0) }
        VStack(alignment: .leading, spacing: 6) {
            Text(route.kind.title.uppercased()).font(Theme.label(.caption2)).foregroundStyle(Theme.accent)
            Text(route.name).font(.headline).lineLimit(2).multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            HStack(spacing: 10) {
                ScoreMeter(label: "Tech", value: rs.map(\.scores.technical).max() ?? 3)
                VStack(alignment: .leading, spacing: 0) {
                    Text("\(route.targetMinutes)").font(Theme.instrument(14, weight: .bold))
                    DashLabel("min")
                }
            }
        }
        .padding(12)
        .frame(width: 170, height: 130, alignment: .topLeading)
        .dashPanel(radius: 14)
    }
}

/// One road in the index: name, both difficulty axes, shape numbers.
struct RoadRow: View {
    let road: Road
    var distanceMi: Double?

    var body: some View {
        let s = road.scores
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(road.name).font(.headline)
                if !road.subtitle.isEmpty {
                    Text(road.subtitle).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if let d = distanceMi {
                    Text(String(format: "%.0f mi", d)).font(Theme.instrument(12)).foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 14) {
                ScoreMeter(label: "Tech", value: s.technical, estimated: !s.derived)
                ScoreMeter(label: "Car", value: s.punishment)
                instrument(String(format: "%.1f", (road.metrics?.lengthM).map { $0 / 1609.344 } ?? road.seed.lengthMi), "mi")
                instrument(road.metrics.map { String(format: "%.0f", $0.cornersPerMile) } ?? "--", "crn/mi")
                instrument("\(s.cleanRun)", "clean")
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private func instrument(_ v: String, _ unit: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(v).font(Theme.instrument(15, weight: .bold))
            DashLabel(unit)
        }
    }
}

/// Five-segment bar for a 1–5 score.
struct ScoreMeter: View {
    let label: String
    let value: Int
    var estimated = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 2) {
                ForEach(1...5, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(i <= value ? DifficultyColor.color(value) : Color.white.opacity(0.12))
                        .frame(width: 7, height: 12)
                }
            }
            DashLabel(estimated ? "\(label) est." : label)
        }
        .accessibilityElement()
        .accessibilityLabel("\(label) \(value) of 5\(estimated ? ", estimated" : "")")
    }
}

enum DifficultyColor {
    static func color(_ v: Int) -> Color {
        switch v {
        case ...2: Color(red: 0.35, green: 0.8, blue: 0.45)
        case 3: Theme.accent
        case 4: Color(red: 1.0, green: 0.42, blue: 0.2)
        default: Color(red: 0.95, green: 0.25, blue: 0.3)
        }
    }
}
