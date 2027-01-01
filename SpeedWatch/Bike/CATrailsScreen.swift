import Charts
import MapKit
import SwiftUI

/// The Bike tab: trails across California, or UCSC's own detailed map.
struct BikeScreen: View {
    @AppStorage("bikeAtUCSC") private var atUCSC = false

    var body: some View {
        if atUCSC || Self.debugWantsUCSC { UCSCTrailsScreen(leave: { atUCSC = false }) } else { CATrailsScreen(openUCSC: { atUCSC = true }) }
    }

    private static var debugWantsUCSC: Bool {
        #if DEBUG
        ["SWBikeView", "SWBikeTrail", "SWBikeRideDemo"].contains { UserDefaults.standard.string(forKey: $0) != nil }
        #else
        false
        #endif
    }
}

/// Where the list is centred.
struct TrailOrigin: Equatable {
    var name: String
    var lat: Double
    var lng: Double
    var isHere = false
    var coordinate: CLLocationCoordinate2D { .init(latitude: lat, longitude: lng) }

    /// Riding towns to jump to. Chico leads.
    static let towns: [TrailOrigin] = [
        .init(name: "Chico", lat: 39.7285, lng: -121.8375),
        .init(name: "Santa Cruz", lat: 36.9741, lng: -122.0308),
        .init(name: "San Jose", lat: 37.3382, lng: -121.8863),
        .init(name: "Marin", lat: 37.9871, lng: -122.5889),
        .init(name: "Oakland", lat: 37.8044, lng: -122.2712),
        .init(name: "Auburn", lat: 38.8966, lng: -121.0769),
        .init(name: "Downieville", lat: 39.5594, lng: -120.8269),
        .init(name: "Truckee and Tahoe", lat: 39.3280, lng: -120.1833),
        .init(name: "Redding", lat: 40.5865, lng: -122.3917),
        .init(name: "Mammoth Lakes", lat: 37.6485, lng: -118.9721),
        .init(name: "San Luis Obispo", lat: 35.2828, lng: -120.6596),
        .init(name: "Santa Barbara", lat: 34.4208, lng: -119.6982),
        .init(name: "Kernville", lat: 35.7547, lng: -118.4254),
        .init(name: "Los Angeles", lat: 34.1478, lng: -118.1445),
        .init(name: "Big Bear", lat: 34.2439, lng: -116.9114),
        .init(name: "Laguna Beach", lat: 33.5427, lng: -117.7854),
        .init(name: "San Diego", lat: 32.7157, lng: -117.1611),
    ]
    static let chico = towns[0]

    static func inCalifornia(_ c: CLLocationCoordinate2D) -> Bool {
        (32.4...42.1).contains(c.latitude) && (-124.6 ... -114.0).contains(c.longitude)
    }
}

struct CATrailsScreen: View {
    var openUCSC: () -> Void

    enum Mode: String, CaseIterable, Identifiable {
        case list = "Trails", map = "Map", parks = "Bike parks"
        var id: Self { self }
        func title(_ k: RideKind) -> String { self == .parks && k == .dirt ? "Tracks" : rawValue }
    }
    enum Place: Hashable { case park(BikePark), dirt(DirtSpot), info }

    @State private var store = CATrailStore.shared
    @State private var recorder = BikeRecorder.shared
    @State private var mode: Mode = .list
    @State private var path = NavigationPath()
    @State private var query = TrailQuery()
    @State private var origin = TrailOrigin.chico
    @State private var results: [CATrailStore.Entry] = []
    @State private var picking = false
    @State private var paywall = false
    @State private var shown = 60
    @State private var camera: MapCameraPosition = .automatic
    @State private var selected: String?
    @AppStorage("bikeRideKind") private var kind: RideKind = .mtb

    private var here: CLLocationCoordinate2D? { AppModel.shared.trip.location.fix?.coordinate }

    var body: some View {
        NavigationStack(path: $path) {
            VStack(spacing: 0) {
                controls
                switch mode {
                case .list: list
                case .map:
                    // The map goes away while a page is open: a live map behind it ran phones out of memory.
                    if path.isEmpty {
                        CATrailMap(entries: results, kind: kind, camera: $camera, selected: $selected) { path.append($0) }
                    } else { Color.clear }
                case .parks: places
                }
            }
            .appBackground()
            .navigationTitle(origin.isHere ? "Trails near me" : "\(origin.name) trails")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { placeMenu }
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink(value: Place.info) { Image(systemName: "info.circle") }.accessibilityLabel("About these trails")
                }
            }
            .navigationDestination(for: CATrail.self) { CATrailDetail(trail: $0, kind: $0.allows(kind) ? kind : ($0.hasBikes ? .mtb : .dirt)) }
            .navigationDestination(for: Place.self) { p in
                switch p {
                case .park(let b): BikeParkDetail(park: b)
                case .dirt(let s): DirtSpotDetail(spot: s)
                case .info: CATrailsInfo(openUCSC: openUCSC)
                }
            }
            .sheet(isPresented: $picking) { PlacePicker { name, c in go(.init(name: name, lat: c.latitude, lng: c.longitude)) } }
            .sheet(isPresented: $paywall) { NavigationStack { PaywallView(feature: .bikes) } }
            .sheet(item: $recorder.finished) { RideReviewSheet(ride: $0) }
        }
        .task {
            #if DEBUG
            applyDebug()
            #endif
            await store.load()
            refresh()
            frame()
            #if DEBUG
            if let id = UserDefaults.standard.string(forKey: "SWTrail"), path.isEmpty,
               let e = store.entries.first(where: { $0.id == id || $0.trail.name == id }) { path.append(e.trail) }
            #endif
        }
        .onChange(of: kind) { _, k in
            if let s = query.style, !TrailStyle.all(for: k).contains(s) { query.style = nil }
            selected = nil
            refresh()
            frame()
        }
        .onChange(of: query.style) { refresh() }
        .onChange(of: query.sort) { refresh() }
        .onChange(of: query.within) { refresh() }
        .onChange(of: query.text) { refresh() }
    }

    private func refresh() {
        query.kind = kind
        query.origin = origin.coordinate
        results = query.run(store.entries)
        shown = 60
    }

    /// Opens the map wide enough to show the nearest few trails: dirt bike trails can start 20 miles out of town.
    private func frame() {
        let far = results.map { $0.miles(from: origin.coordinate) }.sorted().prefix(8).last ?? 0
        let meters = min(120, max(20, far * 2.4)) * 1609.344
        camera = .region(MKCoordinateRegion(center: origin.coordinate, latitudinalMeters: meters, longitudinalMeters: meters))
    }

    private func go(_ o: TrailOrigin) {
        origin = o
        selected = nil
        refresh()
        frame()
    }

    // MARK: Controls

    private var placeMenu: some View {
        Menu {
            Button { if let h = here { go(.init(name: "Near me", lat: h.latitude, lng: h.longitude, isHere: true)) } } label: {
                Label(here == nil ? "Near me (location is off)" : "Near me", systemImage: "location.fill")
            }
            .disabled(here == nil)
            Button { picking = true } label: { Label("Pick a place", systemImage: "magnifyingglass") }
            Button(action: openUCSC) { Label("UCSC detailed map", systemImage: "map") }
            Section("Riding towns") {
                ForEach(TrailOrigin.towns, id: \.name) { t in Button(t.name) { go(t) } }
            }
        } label: {
            Label("Place", systemImage: "mappin.and.ellipse").labelStyle(.titleAndIcon).font(.subheadline.weight(.semibold))
        }
        .accessibilityIdentifier("trailPlace")
    }

    private var controls: some View {
        VStack(spacing: 8) {
            Picker("Riding", selection: $kind) { ForEach(RideKind.allCases) { Text($0.title).tag($0) } }
                .pickerStyle(.segmented).accessibilityIdentifier("rideKind")
            Picker("View", selection: $mode) { ForEach(Mode.allCases) { Text($0.title(kind)).tag($0) } }
                .pickerStyle(.segmented).accessibilityIdentifier("trailMode")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    chip(nil)
                    ForEach(TrailStyle.all(for: kind)) { chip($0) }
                }
                .padding(.horizontal)
            }
            .padding(.horizontal, -16)
        }
        .padding(.horizontal).padding(.vertical, 8)
    }

    private func chip(_ s: TrailStyle?) -> some View {
        let on = query.style == s
        return Button { query.style = s } label: {
            Label(s?.title ?? "All", systemImage: s?.icon ?? "square.grid.2x2").font(.caption.weight(.semibold))
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(on ? Theme.accent : Color.secondary.opacity(0.2), in: Capsule())
                .foregroundStyle(on ? Color.black : Color.primary)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("style-\(s?.rawValue ?? "all")")
    }

    // MARK: List

    private var list: some View {
        List {
            // Legal dirt bike jumps are at tracks and riding areas, so that is what the filter finds.
            if kind == .dirt && query.style == .jumps { dirtPlaces }
            else { trailSection }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .searchable(text: $query.text, prompt: "Trail, park or town in California")
    }

    private var trailSection: some View {
        Section {
            if !store.loaded {
                ProgressView("Loading trails").frame(maxWidth: .infinity)
            } else if results.isEmpty {
                ContentUnavailableView("No trails match", systemImage: "bicycle",
                                       description: Text(query.style == nil ? "Look farther out, or pick another place." : "Look farther out, or tap All."))
            }
            ForEach(results.prefix(shown)) { e in
                NavigationLink(value: e.trail) { CATrailRow(entry: e, kind: kind, sort: query.sort, from: origin.coordinate) }
            }
            if results.count > shown {
                Button("Show more") { shown += 100 }.accessibilityIdentifier("trailsMore")
            }
        } header: {
            HStack {
                Text("\(results.count) trails").accessibilityIdentifier("trailCount")
                Spacer()
                sortMenu
                distanceMenu
            }
            .textCase(nil)
        } footer: {
            if let s = query.style { Text(s.basis) }
        }
    }

    private var sortMenu: some View {
        Menu {
            ForEach(TrailSort.allCases) { s in
                Button {
                    if s.isPremium && !Premium.isActive { paywall = true } else { query.sort = s }
                } label: {
                    if query.sort == s { Label(s.title, systemImage: "checkmark") }
                    else if s.isPremium && !Premium.isActive { Label(s.title, systemImage: "lock.fill") }
                    else { Text(s.title) }
                }
            }
        } label: { Label(query.sort.title, systemImage: "arrow.up.arrow.down").font(.caption.weight(.semibold)) }
            .accessibilityIdentifier("trailSort")
    }

    private var distanceMenu: some View {
        Menu {
            ForEach([10.0, 25, 50, 100], id: \.self) { m in Button("Within \(Int(m)) mi") { query.within = m } }
            Button("All of California") { query.within = nil }
        } label: { Label(query.within.map { "\(Int($0)) mi" } ?? "California", systemImage: "circle.dashed").font(.caption.weight(.semibold)) }
            .accessibilityIdentifier("trailDistance")
    }

    // MARK: Bike parks and dirt tracks

    private func away(_ c: CLLocationCoordinate2D) -> Double {
        CLLocation(latitude: c.latitude, longitude: c.longitude).distance(from: CLLocation(latitude: origin.lat, longitude: origin.lng))
    }

    private var places: some View {
        List {
            if kind == .mtb {
                let ps = store.parks.filter { query.style != .jumps || $0.kinds.contains { ["jumps", "bmx", "resort"].contains($0) } }
                    .sorted { away($0.coordinate) < away($1.coordinate) }
                Section {
                    ForEach(ps) { p in
                        NavigationLink(value: Place.park(p)) {
                            placeRow(p.name, p.kinds.map(BikePark.kindLabel).joined(separator: " · ") + " · " + p.town, away(p.coordinate), soon: p.soon == true)
                        }
                    }
                } header: { Text("\(ps.count) bike parks and pump tracks, nearest first") }
            } else {
                dirtPlaces
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
    }

    private var dirtPlaces: some View {
        let ds = DirtCatalog.filter(DirtCatalog.all, vehicle: "dirtbike", feature: query.style == .jumps ? "jumps" : nil, near: origin.coordinate)
        return Section {
            ForEach(ds) { s in
                NavigationLink(value: Place.dirt(s)) {
                    placeRow(s.name, s.features.prefix(4).map(DirtSpot.featureLabel).joined(separator: " · ") + " · " + s.town, away(s.coordinate), soon: false)
                }
            }
        } header: { Text("\(ds.count) legal riding areas and tracks, nearest first") }
        footer: { Text("Dirt bike jump lines live here: legal jumps are at tracks and state riding areas, not on forest trails.") }
    }

    private func placeRow(_ name: String, _ detail: String, _ metres: Double, soon: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(name).font(.subheadline.weight(.semibold))
                Spacer()
                Text(Units.distance(metres)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            Text(detail).font(.caption).foregroundStyle(.secondary)
            if soon { Text("Not open yet").font(.caption.weight(.semibold)).foregroundStyle(.orange) }
        }
    }

    #if DEBUG
    private func applyDebug() {
        let d = UserDefaults.standard
        if let k = d.string(forKey: "SWTrailKind").flatMap(RideKind.init(rawValue:)) { kind = k }
        if let s = d.string(forKey: "SWTrailStyle").flatMap(TrailStyle.init(rawValue:)) { query.style = s }
        if let s = d.string(forKey: "SWTrailSort").flatMap(TrailSort.init(rawValue:)) { query.sort = s }
        if let t = d.string(forKey: "SWTrailTown"), let o = TrailOrigin.towns.first(where: { $0.name == t }) { origin = o }
        if let m = d.string(forKey: "SWTrailMode"), let x = Mode.allCases.first(where: { $0.rawValue == m }) { mode = x }
    }
    #endif
}

struct CATrailRow: View {
    let entry: CATrailStore.Entry
    let kind: RideKind
    let sort: TrailSort
    let from: CLLocationCoordinate2D

    var body: some View {
        let t = entry.trail
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(t.name).font(.subheadline.weight(.semibold))
                Spacer()
                Text(value).font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(.secondary)
            }
            Text("\(t.place) · \(String(format: "%.1f mi", t.miles))" + (t.drop.map { " · \(max($0, t.climb ?? 0).formatted()) ft drop" } ?? ""))
                .font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 6) {
                if !TrailSeason.isOpen(t.dates(kind)) { tag("Closed for the season", .red) }
                if kind == .mtb && t.bike == "unknown" { tag("Access unknown", .gray) }
                ForEach(TrailStyle.all(for: kind).filter { t.has($0, kind) }.prefix(3)) { tag($0.title, .orange) }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func tag(_ s: String, _ c: Color) -> some View {
        Text(s).font(.caption2.weight(.semibold)).foregroundStyle(c)
            .padding(.horizontal, 6).padding(.vertical, 2).background(c.opacity(0.15), in: Capsule())
    }

    private var value: String {
        let t = entry.trail
        switch sort {
        case .twistiest: return "\(t.hairpins) hairpins"
        case .steepest: return t.steep.map { String(format: "%.0f%%", $0) } ?? "Not measured"
        case .hardest: return t.tech.map { "\($0)/5" } ?? "Not rated"
        default:
            let d = entry.miles(from: from)
            return d < 0.1 ? "Here" : String(format: d < 10 ? "%.1f mi away" : "%.0f mi away", d)
        }
    }
}

// MARK: - Map

struct CATrailMap: View {
    let entries: [CATrailStore.Entry]
    let kind: RideKind
    @Binding var camera: MapCameraPosition
    @Binding var selected: String?
    var open: (CATrail) -> Void
    @State private var region: MKCoordinateRegion?
    @State private var drawn: [Line] = []
    @AppStorage("bikeMapHybrid") private var hybrid = true

    struct Line: Identifiable {
        let id: String
        let trail: CATrail
        let parts: [[CLLocationCoordinate2D]]
    }
    /// More lines than this makes the map slow, so the nearest to the middle win.
    static let most = 150

    var body: some View {
        MapReader { proxy in
            Map(position: $camera) {
                ForEach(drawn) { l in
                    ForEach(l.parts.indices, id: \.self) { i in
                        MapPolyline(coordinates: l.parts[i])
                            .stroke(color(l.trail), style: StrokeStyle(lineWidth: selected == l.id ? 6 : 3, lineCap: .round, lineJoin: .round))
                    }
                }
                UserAnnotation()
            }
            .mapStyle(hybrid ? .hybrid : .standard)
            .mapControls { MapUserLocationButton(); MapCompass(); MapScaleView() }
            .onMapCameraChange(frequency: .onEnd) { region = $0.region; draw() }
            .onTapGesture { pt in
                guard let c = proxy.convert(pt, from: .local) else { return }
                pick(c)
            }
        }
        .onChange(of: entries.map(\.id)) { draw() }
        .safeAreaInset(edge: .bottom) { bottom }
        .overlay(alignment: .topTrailing) {
            Button { hybrid.toggle() } label: { Image(systemName: hybrid ? "map" : "globe.americas.fill").padding(10).background(.ultraThinMaterial, in: Circle()) }
                .padding(.trailing, 8).padding(.top, 110).accessibilityLabel(hybrid ? "Standard map" : "Satellite map")
        }
    }

    private func color(_ t: CATrail) -> Color {
        if selected == t.id { return .yellow }
        if !TrailSeason.isOpen(t.dates(kind)) { return .red }
        if kind == .mtb && t.bike != "open" { return .gray }
        return kind == .mtb ? .green : .orange
    }

    private func draw() {
        guard let r = region else { return }
        let dy = r.span.latitudeDelta / 2, dx = r.span.longitudeDelta / 2, c = r.center
        let near = entries.filter { $0.overlaps(south: c.latitude - dy, north: c.latitude + dy, west: c.longitude - dx, east: c.longitude + dx) }
        let pick = near.count <= Self.most ? near : Array(near.sorted { $0.miles(from: c) < $1.miles(from: c) }.prefix(Self.most))
        let old = Dictionary(drawn.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        drawn = pick.map { e in old[e.id] ?? Line(id: e.id, trail: e.trail, parts: e.trail.coordinates) }
    }

    private func pick(_ c: CLLocationCoordinate2D) {
        let reach = max(15, (region?.span.latitudeDelta ?? 0.1) * 111_000 / 700 * 24)
        var best: (String, Double)?
        for l in drawn {
            for p in l.parts {
                let d = BikeGeo.distance(from: c, toLine: p.map { [$0.latitude, $0.longitude] })
                if d < reach, d < (best?.1 ?? .infinity) { best = (l.id, d) }
            }
        }
        selected = best?.0
    }

    @ViewBuilder private var bottom: some View {
        VStack(spacing: 8) {
            if let l = drawn.first(where: { $0.id == selected }) {
                Button { open(l.trail) } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(l.trail.name).font(.headline)
                            Text("\(l.trail.place) · \(String(format: "%.1f mi", l.trail.miles))").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(.secondary)
                    }
                    .padding(12).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
                }
                .buttonStyle(.plain).accessibilityIdentifier("trailSelected")
            } else {
                if kind == .mtb { BikeRideControls() }
                Text(drawn.isEmpty ? "No trails here. Move the map, or look farther out in Trails." : "Tap a trail. \(drawn.count) on the map" + (drawn.count == Self.most ? ", zoom in for the rest." : "."))
                    .font(.caption).foregroundStyle(.secondary).padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
            }
        }
        .padding(.horizontal).padding(.bottom, 8)
    }
}

// MARK: - Trail page

struct CATrailDetail: View {
    let trail: CATrail
    let kind: RideKind
    private let shape: BikeTrail

    init(trail: CATrail, kind: RideKind) {
        self.trail = trail
        self.kind = kind
        shape = trail.asBikeTrail
    }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    if trail.hasBikes { badge(.mtb) }
                    if trail.hasDirt { badge(.dirt) }
                    if let s = trail.status, let u = URL(string: s.url) {
                        Link(destination: u) { Label(s.name, systemImage: "checkmark.seal") }.font(.subheadline.weight(.semibold))
                    }
                }
            }
            Section {
                TrailSnapshot(trail: shape, rect: box).frame(height: 200).listRowInsets(EdgeInsets())
            }
            Section {
                LabeledContent("Length", value: String(format: "%.1f mi", trail.miles))
                if let d = trail.drop { LabeledContent("Drops", value: "\(d.formatted()) ft") }
                if let c = trail.climb { LabeledContent("Climbs", value: "\(c.formatted()) ft") }
                if let s = trail.steep { LabeledContent("Steepest stretch", value: String(format: "%.0f%%", s)) }
                LabeledContent("Hairpin turns", value: "\(trail.hairpins)")
                LabeledContent("Difficulty", value: shape.techText)
                if let s = trail.surface { LabeledContent("Surface", value: s.replacingOccurrences(of: "_", with: " ").capitalized) }
                LabeledContent("Where", value: trail.place)
                LabeledContent("Nearest town", value: trail.town)
            } header: { Text("The numbers") } footer: {
                Text("From the high end down" + (shape.lines.count > 1 ? ", along the longest piece." : ".") + " Measured from maps, so treat them as close, not exact.")
            }
            if let prof = shape.elevationFt {
                Section("Profile") {
                    Chart(Array(prof.enumerated()), id: \.offset) { _, p in
                        AreaMark(x: .value("Miles", p[0]), yStart: .value("Feet", low(prof)), yEnd: .value("Feet", p[1])).foregroundStyle(Theme.accent.opacity(0.25))
                        LineMark(x: .value("Miles", p[0]), y: .value("Feet", p[1])).foregroundStyle(Theme.accent)
                    }
                    .chartYScale(domain: low(prof)...(prof.map { $0[1] }.max() ?? 1) + 20)
                    .chartXAxisLabel("mi").chartYAxisLabel("ft")
                    .frame(height: 160)
                    .accessibilityLabel("Elevation from \(Int(prof[0][1])) to \(Int(prof[prof.count - 1][1])) feet")
                }
            }
            let tags = TrailStyle.all(for: kind).filter { trail.has($0, kind) }
            if !tags.isEmpty || trail.note != nil {
                Section("What it's like") {
                    if let n = trail.note { Text(n).font(.subheadline) }
                    ForEach(trail.features ?? [], id: \.self) { Label($0, systemImage: "arrow.up.forward").font(.subheadline) }
                    if let s = trail.noteSource, let u = URL(string: s.url) { Link("From \(s.name)", destination: u).font(.caption) }
                    ForEach(tags) { t in
                        VStack(alignment: .leading, spacing: 2) {
                            Label(t.title, systemImage: t.icon).font(.subheadline.weight(.semibold)).foregroundStyle(.orange)
                            Text(t.basis).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            TrailCommunitySection(trail: shape)
            Section {
                Button { AppRouter.shared.drive(to: shape.startCoordinate, name: trail.name) } label: { Label("Drive to the high end", systemImage: "car.fill") }
                    .disabled(shape.lines.isEmpty)
            } footer: {
                Text(kind == .dirt
                     ? "You need a green or red sticker or a plate, a spark arrestor and a helmet. Forest orders and wet weather close trails this list doesn't know about. Signs on the ground win."
                     : "Fire, rain and land managers close trails this list doesn't know about. Signs on the ground win.")
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .appBackground()
        .navigationTitle(trail.name)
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("trailDetail")
    }

    private func badge(_ k: RideKind) -> some View {
        let open = k == .dirt || trail.bike == "open", inSeason = TrailSeason.isOpen(trail.dates(k))
        let what = k == .mtb ? "bikes" : "dirt bikes"
        return VStack(alignment: .leading, spacing: 4) {
            Label(!open ? "Access unknown: check before riding" : inSeason ? "Open to \(what)" : "Closed to \(what) for the season",
                  systemImage: !open ? "questionmark.circle.fill" : inSeason ? "checkmark.circle.fill" : "nosign")
                .font(.caption.weight(.semibold))
                .foregroundStyle(!open ? Color.gray : inSeason ? Color.green : Color.red)
            Text(reason(k, open)).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func reason(_ k: RideKind, _ open: Bool) -> String {
        var s: String
        if !open { s = "Riders use it, but we found no rule that says bikes are allowed." }
        else if k == .dirt && trail.src.contains("mvum") { s = "On the Forest Service motor vehicle map." }
        else if trail.src.contains("builder") { s = "Open to bikes, from the people who run it." }
        else if trail.src.contains("city") { s = "Open under the City of Chico's park rules." }
        else if trail.src.contains("fs") || trail.src.contains("mvum") { s = "Listed as open by the Forest Service." }
        else if trail.src.contains("blm") { s = "Listed as open by the Bureau of Land Management." }
        else { s = "Marked open on OpenStreetMap." }
        if let d = trail.dates(k), d != "01/01-12/31" { s += " Season: \(TrailSeason.text(d))." }
        if trail.oneWay == true { s += " One way." }
        return s
    }

    private func low(_ p: [[Double]]) -> Double { (p.map { $0[1] }.min() ?? 0) - 20 }

    private var box: MKMapRect {
        let r = shape.coordinates.joined().reduce(MKMapRect.null) { $0.union(MKMapRect(origin: MKMapPoint($1), size: .init(width: 1, height: 1))) }
        let pad = max(r.size.width, r.size.height) * 0.1 + 100
        return r.isNull ? .world : r.insetBy(dx: -pad, dy: -pad)
    }
}

struct BikeParkDetail: View {
    let park: BikePark

    var body: some View {
        List {
            Section {
                if park.soon == true { Label("Not open yet", systemImage: "hammer.fill").foregroundStyle(.orange).font(.subheadline.weight(.semibold)) }
                Text(park.kinds.map(BikePark.kindLabel).joined(separator: " · ")).font(.subheadline)
                if let n = park.note { Text(n).font(.subheadline) }
                LabeledContent("Town", value: park.town)
            }
            Section {
                Button { AppRouter.shared.drive(to: park.coordinate, name: park.name) } label: { Label("Drive there", systemImage: "car.fill") }
                if let u = park.url.flatMap(URL.init(string:)) { Link(destination: u) { Label("Hours and rules", systemImage: "safari") } }
            } footer: { Text("Hours, fees and seasons change. Check before you load the bike.") }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .appBackground()
        .navigationTitle(park.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct CATrailsInfo: View {
    var openUCSC: () -> Void
    @State private var store = CATrailStore.shared
    @State private var log = BikeRideLog.shared

    var body: some View {
        List {
            Section("In the list") {
                LabeledContent("Mountain bike trails", value: "\(store.entries.filter { $0.trail.hasBikes }.count)")
                LabeledContent("Dirt bike trails", value: "\(store.entries.filter { $0.trail.hasDirt }.count)")
                LabeledContent("Bike parks", value: "\(store.parks.count)")
            }
            Section("How trails get their type") {
                ForEach(TrailStyle.allCases) { s in
                    VStack(alignment: .leading, spacing: 2) {
                        Label(s.title, systemImage: s.icon).font(.subheadline.weight(.semibold))
                        Text(s.basis).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Section {
                Button("Open the UCSC detailed map", action: openUCSC)
            } footer: { Text("Santa Cruz's UCSC network has its own map with rider reports.") }
            BikeCoachSettings()
            if !log.rides.isEmpty {
                Section("Your rides") {
                    ForEach(log.rides.prefix(20)) { r in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(r.startedAt, format: .dateTime.month().day().hour().minute()).font(.subheadline.weight(.semibold))
                            Text(String(format: "%.2f mi", r.distanceM / 1609.34)).font(.caption).foregroundStyle(.secondary)
                        }
                        .swipeActions { Button("Delete", role: .destructive) { log.delete(r) } }
                    }
                }
            }
            Section("Ride it right") {
                Text("Trails that ban bikes are left out. A trail can still be closed today for fire, mud or work, and maps have mistakes, so signs on the ground win.").font(.caption)
                Text("Trails © OpenStreetMap contributors (ODbL), US Forest Service and Bureau of Land Management. Elevation: USGS. List built \(store.built).").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .appBackground()
        .navigationTitle("About these trails")
        .navigationBarTitleDisplayMode(.inline)
    }
}
