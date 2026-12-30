import CoreLocation
import MapKit
import SwiftUI

struct BayAreaDestination: Hashable {}
struct MoodPremiumDestination: Hashable {}
struct AreaRoadDestination: Hashable { let id: String }
struct RoadAskDestination: Hashable {}

/// Twisties › "Roads by mood": pick what you're in the mood for, get the
/// 10–20 best Bay Area roads for it on a map and in a ranked list. Without
/// Premium each mood shows the same five roads, with no sorting or areas.
struct BayAreaRoadsScreen: View {
    var catalog: BayAreaRoads = .shared
    var origin: CLLocationCoordinate2D
    @AppStorage("bayMood") private var mood: RoadMood = .calm
    @AppStorage("bayRegion") private var region = ""
    @AppStorage("bayNearest") private var nearest = false
    @State private var showAll = false
    @State private var position: MapCameraPosition = .automatic

    private var regionFilter: String? { region.isEmpty ? nil : region }

    private var list: [AreaRoad] {
        guard Premium.isActive else { return catalog.preview(for: mood) }
        let base = catalog.roads(for: mood, region: regionFilter, all: showAll)
        guard nearest else { return base }
        return base.sorted { (catalog.distanceMi($0, from: origin) ?? .infinity) < (catalog.distanceMi($1, from: origin) ?? .infinity) }
    }

    var body: some View {
        VStack(spacing: 0) {
            moodBar
            map.frame(height: 230)
            List {
                Section {
                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(mood.title).font(.headline)
                            Text(mood.blurb).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if Premium.isActive { filters }
                    }
                    .listRowBackground(Color.clear)
                    ForEach(Array(list.enumerated()), id: \.element.id) { i, r in
                        NavigationLink(value: AreaRoadDestination(id: r.id)) {
                            AreaRoadRow(rank: i + 1, road: r, shape: catalog.shapes[r.id], distanceMi: catalog.distanceMi(r, from: origin))
                        }
                        .accessibilityIdentifier("areaRoadRow")
                    }
                    let total = catalog.count(mood, region: regionFilter)
                    if !Premium.isActive {
                        NavigationLink(value: MoodPremiumDestination()) {
                            HStack(spacing: 12) {
                                Image(systemName: "crown.fill").foregroundStyle(Theme.accent).frame(width: 24)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Unlock every road for every mood").font(.headline)
                                    Text("These five are a preview. Premium has \(catalog.roads.count) Bay Area roads to sort by mood, area and distance.")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .accessibilityIdentifier("moodUnlock")
                    } else if total > BayAreaRoads.perMood {
                        Button(showAll ? "Show the top \(BayAreaRoads.perMood)" : "Show all \(total)") { withAnimation { showAll.toggle() } }
                            .font(.subheadline.weight(.semibold))
                    }
                } footer: {
                    Text("Ratings are CurveCrew's own, from maps, road data and local knowledge. Conditions change. Posted limits govern.")
                }
                Section {
                    NavigationLink(value: RoadAskDestination()) {
                        HStack(spacing: 12) {
                            Image(systemName: "text.bubble.fill").font(.title2).foregroundStyle(Theme.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Describe the drive you want").font(.headline)
                                Text("\"Twisty, hardly any traffic, at night.\" Get roads that fit, checked against the forecast.")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            PremiumCrown()
                        }
                    }
                    .accessibilityIdentifier("roadAskLink")
                }
                Section { CreditBar() }
            }
            .listStyle(.plain)
        }
        .appBackground()
        .navigationTitle("Bay Area roads")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: mood) { showAll = false; fit() }
        .onChange(of: region) { showAll = false; fit() }
        .onChange(of: Premium.isActive) { showAll = false; fit() }
        .onAppear {
            #if DEBUG
            if let m = UserDefaults.standard.string(forKey: "SWBayArea").flatMap(RoadMood.init(rawValue:)) { mood = m }
            #endif
            fit()
            print("SpeedWatch BAYAREA mood=\(mood.rawValue) showing=\(list.count) total=\(catalog.count(mood))"); fflush(stdout)
        }
    }

    private var moodBar: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(RoadMood.allCases) { m in
                        Button { mood = m } label: {
                            Label(m.title, systemImage: m.icon)
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 12).padding(.vertical, 8)
                                .foregroundStyle(m == mood ? Color.black : Color.primary)
                                .background(m == mood ? Theme.accent : Theme.panel, in: Capsule())
                                .overlay(Capsule().stroke(Theme.panelStroke))
                        }
                        .buttonStyle(.plain)
                        .id(m)
                        .accessibilityIdentifier("mood-\(m.rawValue)")
                        .accessibilityAddTraits(m == mood ? .isSelected : [])
                    }
                }
                .padding(.horizontal).padding(.vertical, 8)
            }
            .onAppear { proxy.scrollTo(mood, anchor: .center) }
        }
        .background(Theme.panel)
    }

    private var filters: some View {
        Menu {
            Picker("Area", selection: $region) {
                Text("All Bay Area").tag("")
                ForEach(catalog.regions, id: \.self) { Text($0).tag($0) }
            }
            Picker("Order", selection: $nearest) {
                Text("Best match").tag(false)
                Text("Nearest first").tag(true)
            }
        } label: {
            Label(region.isEmpty ? "All areas" : region, systemImage: "line.3.horizontal.decrease.circle")
                .font(.subheadline)
        }
        .accessibilityIdentifier("bayFilters")
    }

    private var map: some View {
        Map(position: $position) {
            UserAnnotation()
            ForEach(Array(list.enumerated()), id: \.element.id) { i, r in
                let pts = catalog.line(r)
                if pts.count > 1 {
                    MapPolyline(coordinates: pts)
                        .stroke(Theme.accent, style: StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round))
                }
                if let s = pts.first {
                    Annotation(r.name, coordinate: s, anchor: .center) {
                        NavigationLink(value: AreaRoadDestination(id: r.id)) {
                            Text("\(i + 1)").font(Theme.instrument(11, weight: .bold)).foregroundStyle(.black)
                                .frame(minWidth: 22, minHeight: 22).background(Theme.accent, in: Circle())
                                .overlay(Circle().stroke(.black.opacity(0.4)))
                        }
                        .accessibilityLabel("\(i + 1). \(r.name)")
                    }
                    .annotationTitles(.hidden)
                }
            }
        }
        .mapStyle(.standard(elevation: .realistic, emphasis: .muted, pointsOfInterest: .excludingAll))
        .mapControls { MapUserLocationButton() }
    }

    private func fit() {
        let pts = list.flatMap { catalog.line($0) }
        guard !pts.isEmpty else { return }
        var r = MKMapRect.null
        for p in pts { r = r.union(MKMapRect(origin: MKMapPoint(p), size: .init(width: 1, height: 1))) }
        let pad = max(r.size.width, r.size.height) * 0.12
        withAnimation { position = .rect(r.insetBy(dx: -pad, dy: -pad)) }
    }
}

/// One ranked road: name, where, length, and the two ratings people ask about most.
struct AreaRoadRow: View {
    let rank: Int
    let road: AreaRoad
    var shape: DriveShape?
    var distanceMi: Double?

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text("\(rank)").font(Theme.instrument(15, weight: .bold)).foregroundStyle(Theme.accent).frame(width: 24, alignment: .trailing)
            VStack(alignment: .leading, spacing: 5) {
                Text(road.name).font(.headline)
                Text("\(road.segment) · \(road.region)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                HStack(spacing: 14) {
                    stat(String(format: "%.1f", shape?.lengthMi ?? road.lengthMi), "mi")
                    if let c = shape?.cornersPerMile { stat(String(format: "%.0f", c), "crn/mi") }
                    if let d = distanceMi { stat(String(format: "%.0f", d), "mi away") }
                    RatingBar(label: "Traffic", value: road.traffic, lowIsGood: true)
                }
            }
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
    }

    private func stat(_ v: String, _ unit: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(v).font(Theme.instrument(14, weight: .bold))
            DashLabel(unit)
        }
    }
}

/// Five short bars for a 1–5 rating. Green-to-red when low is good (traffic, people).
struct RatingBar: View {
    let label: String
    let value: Int
    var lowIsGood = false

    private var color: Color {
        guard lowIsGood else { return Theme.accent }
        switch value { case ...2: return Color(red: 0.35, green: 0.8, blue: 0.45); case 3: return Theme.accent; default: return Color(red: 1.0, green: 0.42, blue: 0.2) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 2) {
                ForEach(1...5, id: \.self) { i in
                    RoundedRectangle(cornerRadius: 1.5).fill(i <= value ? color : Color.primary.opacity(0.12)).frame(width: 7, height: 11)
                }
            }
            DashLabel(label)
        }
        .accessibilityElement()
        .accessibilityLabel("\(label) \(value) of 5")
    }
}

/// Everything about one Bay Area road: the line, measured shape, ratings,
/// live conditions, and a route to the start.
struct AreaRoadDetail: View {
    var catalog: BayAreaRoads = .shared
    let road: AreaRoad
    var origin: CLLocationCoordinate2D?
    /// Set when opened from a car's road list: how this road suits that car.
    var carFit: CarRoadFit?
    var carName = ""

    var body: some View {
        let line = catalog.line(road)
        let shape = catalog.shapes[road.id]
        List {
            if let carFit {
                Section { CarFitCard(fit: carFit, carName: carName) }
            }
            Section {
                if line.count > 1 {
                    Map(initialPosition: .rect(rect(line))) {
                        MapPolyline(coordinates: line).stroke(Theme.accent, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                        if let s = line.first { Marker("Start", systemImage: "flag.fill", coordinate: s).tint(.green) }
                    }
                    .mapStyle(.hybrid(elevation: .realistic, pointsOfInterest: .excludingAll))
                    .frame(height: 220)
                    .clipShape(.rect(cornerRadius: 12))
                    .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(road.segment).font(.subheadline).foregroundStyle(.secondary)
                    Text(road.note).font(.body)
                }
                HStack(spacing: 18) {
                    stat(String(format: "%.1f", shape?.lengthMi ?? road.lengthMi), "miles")
                    if let c = shape?.cornersPerMile { stat(String(format: "%.0f", c), "corners/mi") }
                    if let f = shape?.climbFt, f > 50 { stat(String(format: "%.0f", f), "ft climb") }
                    if let t = shape?.topFt, t > 50 { stat(String(format: "%.0f", t), "ft top") }
                }
            }
            Section("Right now") {
                ConditionsCard(line: line, cyclists: road.bikes >= 4 ? "high" : nil,
                               isStateHighway: road.name.contains("CA-") || road.name.contains("Hwy") || road.name.contains("Highway"),
                               watchID: "area:" + road.id, watchName: road.name)
            }
            Section("What it's like") {
                HStack(spacing: 16) {
                    RatingBar(label: "Twisty", value: road.twisty)
                    RatingBar(label: "Flow", value: road.flow)
                    RatingBar(label: "Views", value: road.views)
                }
                HStack(spacing: 16) {
                    RatingBar(label: "Traffic", value: road.traffic, lowIsGood: true)
                    RatingBar(label: "People", value: road.peds, lowIsGood: true)
                    RatingBar(label: "Cyclists", value: road.bikes, lowIsGood: true)
                }
                LabeledContent("Best time", value: road.best)
                Label(road.nightText, systemImage: road.night == .gated ? "lock.fill" : "moon.fill").font(.subheadline)
                if road.remote >= 4 { Label("Remote: little or no cell service", systemImage: "antenna.radiowaves.left.and.right.slash").font(.subheadline) }
            }
            if !road.cautions.isEmpty {
                Section("Watch for") {
                    ForEach(road.cautions, id: \.self) { Label($0, systemImage: "exclamationmark.triangle").font(.subheadline) }
                }
            }
            Section {
                Button {
                    if let s = line.first { AppRouter.shared.drive(to: s, name: "\(road.name) start") }
                } label: {
                    Label("Directions to the start", systemImage: "arrow.triangle.turn.up.right.diamond.fill")
                        .font(.headline).frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(line.isEmpty)
                .listRowBackground(Color.clear)
                .accessibilityIdentifier("areaRoadDrive")
            } footer: {
                Text("Moods: " + road.moods.map(\.title).joined(separator: ", ") + ". Spirited driving, not racing: posted limits govern.")
            }
        }
        .appBackground()
        .navigationTitle(road.name)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func stat(_ v: String, _ unit: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(v).font(Theme.instrument(17, weight: .bold))
            DashLabel(unit)
        }
    }

    private func rect(_ pts: [CLLocationCoordinate2D]) -> MKMapRect {
        var r = MKMapRect.null
        for p in pts { r = r.union(MKMapRect(origin: MKMapPoint(p), size: .init(width: 1, height: 1))) }
        let pad = max(r.size.width, r.size.height) * 0.15 + 300
        return r.insetBy(dx: -pad, dy: -pad)
    }
}
