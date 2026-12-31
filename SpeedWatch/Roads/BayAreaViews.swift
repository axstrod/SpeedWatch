import CoreLocation
import MapKit
import SwiftUI

struct BayAreaDestination: Hashable {}
struct MoodPremiumDestination: Hashable {}
struct AreaRoadDestination: Hashable { let id: String }
struct RoadAskDestination: Hashable {}

/// Twisties › "Roads by mood": pick what you're in the mood for, get the
/// best roads near you for it on a map and in a ranked list. Without Premium
/// each mood shows five roads, with no sorting, distance or places.
struct BayAreaRoadsScreen: View {
    var catalog: BayAreaRoads = .shared
    var origin: CLLocationCoordinate2D
    @AppStorage("bayMood") private var mood: RoadMood = .calm
    @AppStorage("bayRegion") private var region = ""
    @AppStorage("bayNearest") private var nearest = false
    @AppStorage("bayRadius") private var radius = 50.0
    @AppStorage("bayUnpaved") private var unpaved = false
    @State private var place: (name: String, at: CLLocationCoordinate2D)?
    @State private var choosingPlace = false
    @State private var showAll = false
    @State private var position: MapCameraPosition = .automatic

    private var regionFilter: String? { region.isEmpty ? nil : region }

    /// The spot the list is about: a chosen place, or where the phone is.
    private var center: CLLocationCoordinate2D {
        if let place { return place.at }
        #if DEBUG
        if let p = UserDefaults.standard.string(forKey: "SWOrigin")?.split(separator: ",").compactMap({ Double($0) }), p.count == 2 {
            return .init(latitude: p[0], longitude: p[1])
        }
        #endif
        return origin
    }

    private var nearby: BayAreaRoads.Nearby {
        guard Premium.isActive else {
            let five = catalog.free(for: mood, near: center)
            return .init(roads: five, total: five.count, radiusMi: 50)
        }
        var n = catalog.nearby(mood, from: center, radiusMi: radius, region: regionFilter, unpaved: unpaved, all: showAll)
        if nearest {
            n.roads.sort { (catalog.distanceMi($0, from: center) ?? .infinity) < (catalog.distanceMi($1, from: center) ?? .infinity) }
        }
        return n
    }

    private var title: String {
        if let place { return "Roads near \(place.name)" }
        return AppModel.shared.trip.location.fix == nil ? "Roads near San Jose" : "Roads near you"
    }

    /// Hand-rated roads (the Bay Area) can also be narrowed by area.
    private var hasAreas: Bool {
        catalog.roads.contains { $0.found == nil && (catalog.distanceMi($0, from: center) ?? .infinity) <= radius }
    }

    var body: some View {
        let shown = nearby
        let list = shown.roads
        VStack(spacing: 0) {
            moodBar
            map(list).frame(height: 230)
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
                            AreaRoadRow(rank: i + 1, road: r, shape: catalog.shapes[r.id], distanceMi: catalog.distanceMi(r, from: center))
                        }
                        .accessibilityIdentifier("areaRoadRow")
                    }
                    if catalog.loading {
                        HStack(spacing: 8) { ProgressView(); Text("Finding roads nearby…").font(.subheadline).foregroundStyle(.secondary) }
                    } else if catalog.loadFailed {
                        Button { Task { await catalog.load(for: mood, near: center, radiusMi: radius); fit() } } label: {
                            Label("Couldn't load every road nearby. Try again", systemImage: "arrow.clockwise").font(.subheadline)
                        }
                        .accessibilityIdentifier("roadsRetry")
                    } else if catalog.loadLimited {
                        Text("You've looked at a lot of new places today. Roads you've already loaded still work, and new places open up again tomorrow.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    } else if list.isEmpty {
                        Text("No roads for this mood within \(Int(shown.radiusMi)) miles. Try another mood or place.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    if !catalog.loading, Premium.isActive, region.isEmpty, shown.total < 10 {
                        ForEach(catalog.betterMoods(than: mood, near: center), id: \.mood) { b in
                            Button { mood = b.mood } label: {
                                Label("Try \(b.mood.title): \(b.count) roads within 50 miles", systemImage: b.mood.icon).font(.subheadline)
                            }
                            .accessibilityIdentifier("betterMood")
                        }
                    }
                    let total = shown.total
                    if !Premium.isActive {
                        NavigationLink(value: MoodPremiumDestination()) {
                            HStack(spacing: 12) {
                                Image(systemName: "crown.fill").foregroundStyle(Theme.accent).frame(width: 24)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Unlock every road for every mood").font(.headline)
                                    Text("These are a preview. Premium shows every road we have near you or anywhere in the US, sorted by mood and distance.")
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
                    Text((shown.radiusMi > radius && !list.isEmpty ? "Few roads fit within \(Int(radius)) miles, so this looks out to \(Int(shown.radiusMi)). " : "")
                        + "Roads marked Estimated were found and rated from map data, and nobody at CurveCrew has checked them. Some may be unpaved, private or gated. Obey gates and signs. Conditions change. Posted limits govern.")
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
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: mood) { showAll = false; fit() }
        .onChange(of: region) { showAll = false; fit() }
        .onChange(of: Premium.isActive) { showAll = false; fit() }
        .onChange(of: radius) { showAll = false; fit() }
        .onChange(of: unpaved) { showAll = false; fit() }
        .onChange(of: place?.name) { region = ""; showAll = false }
        .sheet(isPresented: $choosingPlace) {
            PlacePicker { name, at in place = (name, at) }
        }
        .task(id: "\(center.latitude.rounded()) \(center.longitude.rounded()) \(place?.name ?? "") \(mood.rawValue) \(radius)") {
            catalog.lookingFrom = place == nil && center.latitude == origin.latitude ? nil : center
            await catalog.load(for: mood, near: center, radiusMi: radius)
            guard !Task.isCancelled else { return }
            if !hasAreas { region = "" }
            fit()
            print("SpeedWatch NEARBY mood=\(mood.rawValue) showing=\(nearby.roads.count) total=\(nearby.total) first=\(nearby.roads.first?.name ?? "-")"); fflush(stdout)
        }
        .onAppear {
            #if DEBUG
            if let m = UserDefaults.standard.string(forKey: "SWBayArea").flatMap(RoadMood.init(rawValue:)) { mood = m }
            #endif
            fit()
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
            Picker("Distance", selection: $radius) {
                ForEach(BayAreaRoads.radii, id: \.self) { Text("Within \(Int($0)) miles").tag($0) }
            }
            Button { choosingPlace = true } label: { Label("Look somewhere else", systemImage: "magnifyingglass") }
            if place != nil {
                Button { place = nil } label: { Label("Back to my location", systemImage: "location") }
            }
            if hasAreas {
                Picker("Bay Area", selection: $region) {
                    Text("All areas").tag("")
                    ForEach(catalog.regions, id: \.self) { Text($0).tag($0) }
                }
                .pickerStyle(.menu)
            }
            Toggle("Include unpaved roads", isOn: $unpaved)
            Picker("Order", selection: $nearest) {
                Text("Best match").tag(false)
                Text("Nearest first").tag(true)
            }
        } label: {
            Label(region.isEmpty ? "\(Int(radius)) mi" : region, systemImage: "line.3.horizontal.decrease.circle")
                .font(.subheadline)
        }
        .accessibilityIdentifier("bayFilters")
    }

    private func map(_ list: [AreaRoad]) -> some View {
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
        let pts = nearby.roads.flatMap { catalog.line($0) }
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
                if let f = road.found {
                    Text("Estimated from map data" + (["unpaved": " · Unpaved", "part": " · Partly unpaved", "unknown": " · Surface unknown"][f.surface] ?? ""))
                        .font(.caption2).foregroundStyle(.secondary)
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

/// Everything about one road: the line, measured shape, ratings,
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
                               watchID: "area:" + road.id, watchName: road.name, california: road.inCalifornia)
            }
            RoadVideoSection(key: "area:" + road.id, name: road.name)
            Section {
                HStack(spacing: 16) {
                    RatingBar(label: "Twisty", value: road.twisty)
                    RatingBar(label: "Flow", value: road.flow)
                    RatingBar(label: "Views", value: road.views)
                }
                HStack(spacing: 16) {
                    RatingBar(label: "Traffic", value: road.traffic, lowIsGood: true)
                    if road.found == nil {
                        RatingBar(label: "People", value: road.peds, lowIsGood: true)
                        RatingBar(label: "Cyclists", value: road.bikes, lowIsGood: true)
                    }
                }
                if !road.best.isEmpty { LabeledContent("Best time", value: road.best) }
                Label(road.nightText, systemImage: road.night == .gated ? "lock.fill" : "moon.fill").font(.subheadline)
                if road.remote >= 4 { Label("Remote: little or no cell service", systemImage: "antenna.radiowaves.left.and.right.slash").font(.subheadline) }
            } header: {
                Text(road.found == nil ? "What it's like" : "Estimated from map data")
            } footer: {
                if road.found != nil {
                    Text("Found and rated from the road's shape, the land around it and its type, not from anyone driving it. The map can be wrong about closed or private roads. Turn back at any gate or No Trespassing sign.")
                }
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
