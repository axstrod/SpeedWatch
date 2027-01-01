import CoreLocation
import MapKit
import SwiftUI

/// Twisties tab: split map and sortable road index.
struct RoadsScreen: View {
    var store: RoadStore = .shared
    var location: LocationService? = AppModel.shared.trip.location
    var routes: RouteStore = .shared
    var coverage: CoverageStore = .shared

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
    @State private var showPicker = false
    @State private var previewing: SavedRoute?
    @State private var watching: RoadVideo?
    @State private var videos = RoadVideoStore.shared
    @AppStorage("roadsMapStyle") private var mapStyle: BaseMap = .standard
    @AppStorage("roadsListCollapsed") private var listCollapsed = false

    private var previewMode: FlyoverPlayer.Mode {
        #if DEBUG
        if let m = UserDefaults.standard.string(forKey: "SWPreviewMode").flatMap(FlyoverPlayer.Mode.init(rawValue:)) { return m }
        #endif
        return .chase
    }

    private var origin: CLLocationCoordinate2D {
        location?.fix?.coordinate ?? .init(latitude: 37.3382, longitude: -121.8863)
    }

    private func distanceMi(_ r: Road) -> Double? {
        guard let s = r.start else { return nil }
        return CLLocation(latitude: s.latitude, longitude: s.longitude)
            .distance(from: CLLocation(latitude: origin.latitude, longitude: origin.longitude)) / 1609.344
    }

    private var goldenCaption: String {
        guard let w = GoldenHour.next(after: Date(), lat: origin.latitude, lng: origin.longitude) else {
            return "Pull-offs and high points for car photos."
        }
        return w.start <= Date() ? "Golden hour now, until \(w.end.formatted(date: .omitted, time: .shortened))"
            : "Next golden hour \(w.start.formatted(date: .omitted, time: .shortened)) · pull-offs and high points"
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
                    .frame(maxHeight: listCollapsed ? .infinity : 260)
                    .overlay(alignment: .topTrailing) { mapStyleMenu }
                panelHeader
                if !listCollapsed {
                    list.transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .appBackground()
            .navigationTitle(SectionName.title)
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: String.self) { id in
                if let r = store.road(id: id) { RoadDetailView(road: r) }
            }
            .navigationDestination(for: SavedRoute.self) { r in BriefingView(route: r) }
            .navigationDestination(for: CoverageDestination.self) { _ in CoverageScreen() }
            .navigationDestination(for: GoldenHourDestination.self) { _ in GoldenHourScreen() }
            .navigationDestination(for: TripsDestination.self) { _ in PremiumGate(.trips) { TripsScreen() } }
            .navigationDestination(for: CoursesDestination.self) { _ in CoursesScreen(origin: origin) }
            .navigationDestination(for: BayAreaDestination.self) { _ in BayAreaRoadsScreen(origin: origin) }
            .navigationDestination(for: AreaRoadDestination.self) { d in
                if let r = BayAreaRoads.shared.road(d.id) {
                    if BayAreaRoads.shared.isFree(r, near: BayAreaRoads.shared.lookingFrom ?? origin) {
                        AreaRoadDetail(road: r, origin: origin)
                    } else {
                        PremiumGate(.moods) { AreaRoadDetail(road: r, origin: origin) }
                    }
                }
            }
            .navigationDestination(for: MoodPremiumDestination.self) { _ in PremiumGate(.moods) { BayAreaRoadsScreen(origin: origin) } }
            .navigationDestination(for: RoadAskDestination.self) { _ in PremiumGate(.ask) { RoadAskScreen(origin: origin) } }
            .fullScreenCover(item: $previewing) { r in
                RoutePreviewScreen(route: r, initialMode: previewMode)
            }
            .fullScreenCover(item: $watching) { RoadVideoScreen(video: $0) }
            .sheet(isPresented: $showPicker) {
                if Premium.isActive {
                    DrivePickerView(origin: origin) { c, name in AppRouter.shared.drive(to: c, name: name) }
                } else {
                    PaywallSheet(feature: .picker)
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showPicker = true } label: { Label("What kind of drive?", systemImage: "wand.and.stars") }
                        .accessibilityIdentifier("drivePickerButton")
                }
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
                if d.bool(forKey: "SWCoverage"), path.isEmpty { path.append(CoverageDestination()) }
                if d.bool(forKey: "SWGolden"), path.isEmpty { path.append(GoldenHourDestination()) }
                if d.bool(forKey: "SWTripDemo"), path.isEmpty { path.append(TripsDestination()) }
                if d.string(forKey: "SWCourses") != nil, path.isEmpty { path.append(CoursesDestination()) }
                if d.string(forKey: "SWBayArea") != nil, path.isEmpty { path.append(BayAreaDestination()) }
                if d.string(forKey: "SWRoadAsk") != nil, path.isEmpty { path.append(RoadAskDestination()) }
                if let id = d.string(forKey: "SWAreaRoad"), path.isEmpty { path.append(AreaRoadDestination(id: id)) }
                if d.string(forKey: "SWDriveType") != nil { showPicker = true }
                if let t = d.string(forKey: "SWPreviewRoute"), let r = RouteTemplates.all.first(where: { $0.templateID == t }) { previewing = r }
                if let t = d.string(forKey: "SWRunTemplate"), path.isEmpty,
                   let r = RouteTemplates.all.first(where: { $0.templateID == t }) { path.append(r) }
            }
            #endif
            .onChange(of: AppRouter.shared.openBayArea, initial: true) { _, open in
                guard open else { return }
                AppRouter.shared.openBayArea = false
                path = NavigationPath()
                path.append(BayAreaDestination())
            }
            .task { await coverage.refresh() }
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
        .mapStyle(roadsStyle)
        .mapControls { MapUserLocationButton(); MapCompass() }
    }

    private var roadsStyle: MapStyle {
        switch mapStyle {
        case .standard: .standard(elevation: .realistic, emphasis: .muted, pointsOfInterest: .excludingAll)
        case .satellite: .imagery(elevation: .realistic)
        case .hybrid: .hybrid(elevation: .realistic, pointsOfInterest: .excludingAll)
        }
    }

    /// Map / Satellite / Hybrid for the Twisties map.
    private var mapStyleMenu: some View {
        Menu {
            Picker("Map style", selection: $mapStyle) {
                ForEach(BaseMap.allCases) { Label($0.title, systemImage: $0.icon).tag($0) }
            }
        } label: {
            Image(systemName: mapStyle.icon)
                .font(.system(size: 17, weight: .semibold))
                .frame(width: 44, height: 44)
                .dashPanel(radius: 10)
        }
        .padding(.top, 8).padding(.trailing, 8)
        .padding(.top, 48)          // below the location and compass buttons
        .accessibilityLabel("Map style, \(mapStyle.title)")
        .accessibilityIdentifier("roadsMapStyle")
    }

    /// Top edge of the road panel, with the arrow that hides it to show more map.
    private var panelHeader: some View {
        Button {
            withAnimation(.snappy) { listCollapsed.toggle() }
        } label: {
            HStack {
                Text(listCollapsed ? "Roads by mood · runs · drive picker" : "Roads and runs")
                    .font(Theme.label(.subheadline)).foregroundStyle(Theme.dim)
                Spacer()
                Image(systemName: listCollapsed ? "chevron.up" : "chevron.down")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 36, height: 36)
                    .background(Theme.panel, in: .circle)
                    .overlay(Circle().stroke(Theme.panelStroke))
            }
            .padding(.horizontal, 14).padding(.vertical, 6)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .background(Theme.panel)
        .overlay(alignment: .top) { Rectangle().fill(Theme.panelStroke).frame(height: 1) }
        .accessibilityLabel(listCollapsed ? "Show roads list" : "Hide roads list to see more map")
        .accessibilityIdentifier("roadsPanelToggle")
    }

    private var previewLabel: some View {
        Label("Preview", systemImage: "play.circle.fill")
            .font(.subheadline.weight(.semibold))
            .frame(maxWidth: .infinity)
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
                NavigationLink(value: BayAreaDestination()) {
                    HStack(spacing: 12) {
                        Image(systemName: "map").font(.title2).foregroundStyle(Theme.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Roads near you by mood").font(.headline)
                            Text("Backroads and loops anywhere in the US. Calm and scenic, mountain views, twisty, coast, quiet and more.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .accessibilityIdentifier("bayAreaLink")
                NavigationLink(value: RoadAskDestination()) {
                    HStack(spacing: 12) {
                        Image(systemName: "text.bubble.fill").font(.title2).foregroundStyle(Theme.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Describe the drive you want").font(.headline)
                            Text("Say what you're after and when. Get roads that fit, checked against the forecast.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        PremiumCrown()
                    }
                }
                .accessibilityIdentifier("roadsAsk")
                NavigationLink(value: CoursesDestination()) {
                    HStack(spacing: 12) {
                        Image(systemName: "mappin.and.ellipse").font(.title2).foregroundStyle(Theme.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Custom drives and course records").font(.headline)
                            Text("Pin your own drive, publish it, and go for the smoothest run on other people's.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .accessibilityIdentifier("coursesLink")
                Button { showPicker = true } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "wand.and.stars").font(.title2).foregroundStyle(Theme.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("What kind of drive?").font(.headline).foregroundStyle(.primary)
                            Text("Tight and technical, flowing, sweepers, climbs or a cruise. Get roads near you that fit.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        PremiumCrown()
                    }
                    .padding(12)
                    .dashPanel(radius: 14)
                }
                .buttonStyle(.plain)
                .listRowSeparator(.hidden)
                NavigationLink { ApexScreen() } label: { ApexCard() }
                    .accessibilityIdentifier("roadsApex")
                NavigationLink(value: TripsDestination()) {
                    HStack(spacing: 12) {
                        Image(systemName: "map.fill").font(.title2).foregroundStyle(Theme.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Road trip planner").font(.headline)
                            Text("Anywhere in California: stops, twisty detours, gas and food along the way.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        PremiumCrown()
                    }
                }
                .accessibilityIdentifier("roadsTrips")
                NavigationLink(value: CoverageDestination()) {
                    HStack(spacing: 12) {
                        Image(systemName: "flag.checkered").font(.title2).foregroundStyle(Theme.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Conquer the map").font(.headline)
                            Text(coverage.lastComputed == nil
                                 ? "See which roads you've driven and earn badges."
                                 : "\(coverage.conquered.count) of \(coverage.traced.count) roads conquered · \(coverage.badges.filter(\.earned).count) badges")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .accessibilityIdentifier("coverageLink")
                .listRowSeparator(.hidden)
                NavigationLink(value: GoldenHourDestination()) {
                    HStack(spacing: 12) {
                        Image(systemName: "sun.horizon.fill").font(.title2).foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Golden-hour photo spots").font(.headline)
                            Text(goldenCaption).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .accessibilityIdentifier("goldenLink")
                .listRowSeparator(.hidden)
            }
            Section {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(routes.records + RouteTemplates.all) { t in
                            VStack(spacing: 6) {
                                NavigationLink(value: t) { RouteTile(route: t, roads: store) }
                                    .buttonStyle(.plain)
                                    .accessibilityIdentifier("routeTemplate")
                                Group {
                                    if let v = videos.videos[RoadVideo.key(t)] {
                                        Menu {
                                            Button("Your video", systemImage: "video") { watching = v }
                                            Button("3D preview", systemImage: "view.3d") { previewing = t }
                                        } label: { previewLabel }
                                    } else {
                                        Button { previewing = t } label: { previewLabel }
                                    }
                                }
                                .buttonStyle(.bordered)
                                .accessibilityLabel("Preview \(t.name)")
                                .accessibilityIdentifier("previewRoute")
                            }
                            .frame(width: 170)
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
            Section { CreditBar() }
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
