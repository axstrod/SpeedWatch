import MapKit
import SwiftUI

/// The Bike tab: the UCSC mountain bike network. Map first, then the trail
/// list, rankings and the research notes (counts, routes, reviews, gaps, sources).
struct BikeScreen: View {
    enum Mode: String, CaseIterable, Identifiable {
        case map = "Map", list = "Trails", rankings = "Rankings", info = "Info"
        var id: Self { self }
    }

    @State private var store = BikeStore.shared
    @State private var mode: Mode = .map
    @State private var path = NavigationPath()

    var body: some View {
        NavigationStack(path: $path) {
            VStack(spacing: 0) {
                Picker("View", selection: $mode) {
                    ForEach(Mode.allCases) { m in Text(m.rawValue).tag(m) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal).padding(.vertical, 6)
                .accessibilityIdentifier("bikeMode")
                switch mode {
                case .map: BikeMapView(store: store, open: open)
                case .list: BikeListView(store: store)
                case .rankings: BikeRankingsView(store: store)
                case .info: BikeInfoView(store: store)
                }
            }
            .appBackground()
            .navigationTitle("UCSC trails")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: BikeTrail.self) { t in BikeTrailDetail(trail: t, store: store) }
            #if DEBUG
            .onAppear(perform: applyDebug)
            #endif
        }
    }

    private func open(_ t: BikeTrail) { path.append(t) }

    #if DEBUG
    private func applyDebug() {
        let d = UserDefaults.standard
        if let v = d.string(forKey: "SWBikeView"), let m = Mode.allCases.first(where: { $0.rawValue.lowercased() == v || ($0 == .list && v == "list") }) {
            mode = m
        }
        if let id = d.string(forKey: "SWBikeTrail"), let t = store.trail(id), path.isEmpty { path.append(t) }
    }
    #endif
}

// MARK: - Map

struct BikeMapView: View {
    @Bindable var store: BikeStore
    var open: (BikeTrail) -> Void
    @State private var camera: MapCameraPosition = .region(MKCoordinateRegion(
        center: .init(latitude: 37.008, longitude: -122.062), span: .init(latitudeDelta: 0.05, longitudeDelta: 0.05)))
    @State private var region: MKCoordinateRegion?
    @State private var selected: BikeTrail?
    @State private var showLegend = false
    @AppStorage("bikeMapHybrid") private var hybrid = true

    var body: some View {
        MapReader { proxy in
            Map(position: $camera) {
                if store.showUnnamed {
                    ForEach(Array(store.network.unnamed.enumerated()), id: \.offset) { _, line in
                        MapPolyline(coordinates: line.map { CLLocationCoordinate2D(latitude: $0[0], longitude: $0[1]) })
                            .stroke(.white.opacity(0.35), lineWidth: 1)
                    }
                }
                ForEach(store.visible) { t in
                    ForEach(Array(t.coordinates.enumerated()), id: \.offset) { _, line in
                        MapPolyline(coordinates: line)
                            .stroke(t.access.color.opacity(t.verification.opacity), style: BikeStyle.stroke(t, selected: selected?.id == t.id))
                    }
                }
                ForEach(store.network.accessPoints) { a in
                    Marker(a.name, systemImage: "signpost.right.fill", coordinate: a.coordinate).tint(.blue)
                }
                ForEach(store.network.unmapped ?? []) { u in
                    if let c = u.startCoordinate {
                        Marker("\(u.name) start (rider report)", systemImage: "flag.fill", coordinate: c).tint(.purple)
                    }
                }
                if let s = selected {
                    Annotation("Start", coordinate: s.startCoordinate) {
                        Circle().fill(.white).frame(width: 10, height: 10).overlay(Circle().stroke(.black, lineWidth: 2))
                    }
                }
                UserAnnotation()
            }
            .mapStyle(hybrid ? .hybrid(elevation: .realistic) : .standard(elevation: .realistic))
            .mapControls { MapUserLocationButton(); MapCompass(); MapScaleView() }
            .onMapCameraChange(frequency: .onEnd) { region = $0.region }
            .onTapGesture { pt in
                guard let c = proxy.convert(pt, from: .local) else { return }
                let span = region?.span.latitudeDelta ?? 0.05
                let metresPerPoint = span * 111_000 / 700
                selected = store.trail(near: c, tolerance: max(12, metresPerPoint * 22))
            }
        }
        .safeAreaInset(edge: .top) { filters }
        .safeAreaInset(edge: .bottom) { bottom }
        .sheet(isPresented: $showLegend) { BikeLegend(store: store).presentationDetents([.medium, .large]) }
    }

    private var filters: some View {
        HStack(spacing: 6) {
            Toggle(isOn: $store.legalOnly) { Text("Legal only").font(.caption.weight(.semibold)) }
                .toggleStyle(.button).buttonBorderShape(.capsule).tint(.green)
                .accessibilityIdentifier("bikeLegalOnly")
            Menu {
                ForEach(BikeTrail.Kind.allCases, id: \.self) { k in
                    Button {
                        if store.kinds.contains(k) { store.kinds.remove(k) } else { store.kinds.insert(k) }
                    } label: {
                        Label("\(k.plural) (\(store.count(k)))", systemImage: store.kinds.contains(k) ? "checkmark.square" : "square")
                    }
                }
                Toggle("Unnamed paths", isOn: $store.showUnnamed)
                Toggle("Satellite", isOn: $hybrid)
            } label: {
                Label("Layers", systemImage: "line.3.horizontal.decrease.circle").font(.caption.weight(.semibold))
                    .padding(.horizontal, 10).padding(.vertical, 6).background(.ultraThinMaterial, in: Capsule())
            }
            Spacer()
            Button { showLegend = true } label: {
                Label("Legend", systemImage: "info.circle").font(.caption.weight(.semibold))
                    .padding(.horizontal, 10).padding(.vertical, 6).background(.ultraThinMaterial, in: Capsule())
            }
            .accessibilityIdentifier("bikeLegend")
        }
        .padding(.horizontal).padding(.vertical, 4)
    }

    @ViewBuilder
    private var bottom: some View {
        Group {
            if let t = selected {
                Button { open(t) } label: { BikeTrailCard(trail: t, onClose: { selected = nil }) }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("bikeSelected")
            } else {
                Text("Tap a line to see the trail. \(store.visible.count) of \(store.network.trails.count) shown · \(store.count(.open)) open to bikes.")
                    .font(.caption).foregroundStyle(.secondary).padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
            }
        }
        .padding(.horizontal).padding(.bottom, 8)
    }
}

/// Line style per class: trails solid, segments dashed, fire roads wide, connectors dotted.
/// Colour is access; opacity is verification (probable lighter, disputed lightest).
enum BikeStyle {
    static func stroke(_ t: BikeTrail, selected: Bool) -> StrokeStyle {
        let w: CGFloat = selected ? 7 : (t.kind == .road ? 4.5 : t.kind == .connector ? 2 : 3)
        let dash: [CGFloat]
        switch t.kind {
        case .trail: dash = t.verification == .verified || t.verification == .probable ? [] : [2, 4]
        case .segment: dash = [8, 4]
        case .road: dash = []
        case .connector: dash = [2, 3]
        }
        return StrokeStyle(lineWidth: w, lineCap: .round, lineJoin: .round, dash: dash)
    }
}

/// Compact card for a selected trail (map) or a list row.
struct BikeTrailCard: View {
    let trail: BikeTrail
    var onClose: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(trail.name).font(.headline)
                    Text("\(trail.kind.title) · \(trail.area) · \(trail.verification.title)")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if let onClose {
                    Button(action: onClose) { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                        .accessibilityLabel("Close")
                }
            }
            AccessBadge(access: trail.access)
            HStack(spacing: 14) {
                stat("Distance", String(format: "%.2f mi", trail.lengthMi))
                stat("Drop", trail.dropFt.map { "\($0) ft" } ?? "—")
                stat("Tech", trail.tech.map { "\($0)/5" } ?? "—")
                stat("Steep", trail.steepness.map { "\($0)/5" } ?? "—")
                Spacer()
                if onClose != nil { Image(systemName: "chevron.right").foregroundStyle(.secondary) }
            }
        }
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
    }

    private func stat(_ k: String, _ v: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(k).font(.caption2).foregroundStyle(.secondary)
            Text(v).font(.subheadline.weight(.semibold).monospacedDigit())
        }
    }
}

struct AccessBadge: View {
    let access: BikeTrail.Access
    var compact = false

    var body: some View {
        Label(compact ? access.title : access.label, systemImage: access.icon)
            .font(.caption.weight(.semibold))
            .foregroundStyle(access.color)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(access.color.opacity(0.15), in: Capsule())
            .accessibilityLabel(access.label)
    }
}

struct BikeLegend: View {
    let store: BikeStore

    var body: some View {
        NavigationStack {
            List {
                Section("Colour = bike access") {
                    ForEach(BikeTrail.Access.allCases, id: \.self) { a in
                        HStack {
                            Capsule().fill(a.color).frame(width: 28, height: 5)
                            VStack(alignment: .leading) {
                                Text(a.title).font(.subheadline.weight(.semibold))
                                if a != .open { Text(a.label).font(.caption).foregroundStyle(.secondary) }
                            }
                            Spacer()
                            Text("\(store.count(a))").foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                }
                Section("Line = class") {
                    legendRow("Trail (complete individual trail)", dash: [], width: 3, count: store.count(.trail))
                    legendRow("Segment of a larger trail", dash: [8, 4], width: 3, count: store.count(.segment))
                    legendRow("Fire / access road", dash: [], width: 4.5, count: store.count(.road))
                    legendRow("Connector", dash: [2, 3], width: 2, count: store.count(.connector))
                    legendRow("Unnamed mapped path", dash: [], width: 1, count: store.network.unnamed.count, color: .white.opacity(0.5))
                }
                Section("Strength = verification") {
                    ForEach(BikeTrail.Verification.allCases, id: \.self) { v in
                        HStack {
                            Capsule().fill(.green.opacity(v.opacity)).frame(width: 28, height: 5)
                            VStack(alignment: .leading) {
                                Text(v.title).font(.subheadline.weight(.semibold))
                                Text(v.meaning).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text("\(store.count(v))").foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                }
                Section("Markers") {
                    Label("Access points: Twin Gates and the Rincon trailhead on Highway 9", systemImage: "signpost.right.fill")
                }
                Section {
                    Text(store.network.attribution).font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Legend")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func legendRow(_ title: String, dash: [CGFloat], width: CGFloat, count: Int, color: Color = .primary) -> some View {
        HStack {
            Path { p in p.move(to: .init(x: 0, y: 4)); p.addLine(to: .init(x: 28, y: 4)) }
                .stroke(color, style: StrokeStyle(lineWidth: width, lineCap: .round, dash: dash))
                .frame(width: 28, height: 8)
            Text(title).font(.subheadline)
            Spacer()
            Text("\(count)").foregroundStyle(.secondary).monospacedDigit()
        }
    }
}

// MARK: - List

struct BikeListView: View {
    @Bindable var store: BikeStore
    @State private var query = ""

    private var areas: [String] {
        var seen: [String] = []
        for t in store.network.trails where !seen.contains(t.area) { seen.append(t.area) }
        return seen.sorted()
    }

    var body: some View {
        List {
            Section {
                Toggle("Legal only", isOn: $store.legalOnly)
            }
            ForEach(areas, id: \.self) { area in
                let rows = filtered.filter { $0.area == area }
                if !rows.isEmpty {
                    Section("\(area) (\(rows.count))") {
                        ForEach(rows) { t in
                            NavigationLink(value: t) { BikeRow(trail: t) }
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .searchable(text: $query, prompt: "Trail name")
    }

    private var filtered: [BikeTrail] {
        let order: [BikeTrail.Kind: Int] = [.trail: 0, .segment: 1, .road: 2, .connector: 3]
        return store.visible
            .filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) || $0.alt.contains { $0.localizedCaseInsensitiveContains(query) } }
            .sorted { (a: BikeTrail, b: BikeTrail) -> Bool in
                let ka: Int = order[a.kind] ?? 9, kb: Int = order[b.kind] ?? 9
                return ka != kb ? ka < kb : a.name < b.name
            }
    }
}

struct BikeRow: View {
    let trail: BikeTrail
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: trail.access.icon).foregroundStyle(trail.access.color).frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(trail.name)
                Text("\(trail.kind.title) · \(String(format: "%.2f mi", trail.lengthMi)) · \(trail.access.title)")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if let t = trail.tech { Text("T\(t)").font(.caption.weight(.bold).monospacedDigit()).foregroundStyle(.secondary) }
            if let s = trail.steepness { Text("S\(s)").font(.caption.weight(.bold).monospacedDigit()).foregroundStyle(.secondary) }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Rankings

struct BikeRankingsView: View {
    @Bindable var store: BikeStore
    @State private var ranking: BikeRanking = .easiest

    var body: some View {
        List {
            Section {
                Picker("Ranking", selection: $ranking) {
                    ForEach(BikeRanking.allCases) { r in Text(r.title).tag(r) }
                }
                .accessibilityIdentifier("bikeRanking")
                Toggle("Legal only", isOn: $store.legalOnly)
            } footer: {
                Text(ranking.basis)
            }
            if let ranked = ranking.rank(store.network.trails, legalOnly: store.legalOnly) {
                if ranked.isEmpty {
                    Text("No trails have the data this ranking needs yet.").foregroundStyle(.secondary)
                } else {
                    Section("\(ranked.count) ranked") {
                        ForEach(Array(ranked.prefix(25).enumerated()), id: \.element.id) { i, t in
                            NavigationLink(value: t) {
                                HStack(alignment: .top, spacing: 10) {
                                    Text("\(i + 1)").font(.headline.monospacedDigit()).frame(width: 26, alignment: .trailing)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(t.name).font(.subheadline.weight(.semibold))
                                        Text("\(t.kind.title) · \(String(format: "%.2f mi", t.lengthMi)) · \(ranking.value(t))")
                                            .font(.caption).foregroundStyle(.secondary)
                                        AccessBadge(access: t.access, compact: t.access == .open)
                                    }
                                }
                            }
                        }
                    }
                }
            } else {
                Section {
                    Label("Not enough information to rank", systemImage: "chart.bar.xaxis").font(.subheadline.weight(.semibold))
                    Text("Rankings are only shown when the data supports the comparison.").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
    }
}

// MARK: - Info (inventory counts, routes, reviews, gaps, sources)

struct BikeInfoView: View {
    let store: BikeStore

    var body: some View {
        List {
            Section("Inventory") {
                ForEach(BikeTrail.Kind.allCases, id: \.self) { k in
                    LabeledContent(k.plural, value: "\(store.count(k))")
                }
                LabeledContent("Unnamed mapped paths", value: "\(store.network.unnamed.count)")
                LabeledContent("Multi-trail routes", value: "\(store.network.routes.count)")
            }
            Section("Verification") {
                ForEach(BikeTrail.Verification.allCases, id: \.self) { v in
                    LabeledContent(v.title, value: "\(store.count(v))")
                }
            }
            Section("Bike access") {
                ForEach(BikeTrail.Access.allCases, id: \.self) { a in
                    LabeledContent(a.title, value: "\(store.count(a))")
                }
            }
            Section("Access points") {
                ForEach(store.network.accessPoints) { a in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(a.name).font(.subheadline.weight(.semibold))
                        Text(a.note).font(.caption).foregroundStyle(.secondary)
                        Text("\(String(format: "%.5f, %.5f", a.lat, a.lng)) · \(a.verification.capitalized)").font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
            Section("Routes") {
                ForEach(store.network.routes) { r in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(r.name).font(.subheadline.weight(.semibold))
                        Text(String(format: "%.1f mi of mapped trail · ", store.routeMiles(r)) + r.trails.compactMap { store.trail($0)?.name }.joined(separator: " → "))
                            .font(.caption)
                        Text(r.note).font(.caption).foregroundStyle(.secondary)
                        if let u = r.url, let url = URL(string: u) { Link("Open source", destination: url).font(.caption) }
                    }
                }
            }
            Section("Rider reviews") {
                ForEach(store.network.reviews) { r in
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(r.platform): \(String(format: "%.1f", r.rating))/5 from \(r.votes) votes").font(.subheadline.weight(.semibold))
                        Text(r.summary).font(.caption).foregroundStyle(.secondary)
                        if let url = URL(string: r.url) { Link("Open", destination: url).font(.caption) }
                    }
                }
                Text("Every other trail: insufficient review data.").font(.caption).foregroundStyle(.secondary)
            }
            if let unmapped = store.network.unmapped, !unmapped.isEmpty {
                Section {
                    ForEach(unmapped) { u in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(u.name).font(.headline)
                                Spacer()
                                AccessBadge(access: BikeTrail.Access(rawValue: u.access) ?? .unknown, compact: true)
                            }
                            Text(u.area).font(.caption).foregroundStyle(.secondary)
                            BikeReportView(report: BikeReport(source: u.sources.first?.name ?? "Rider report",
                                                              styles: u.styles, features: u.features, note: u.note))
                            if let c = u.startCoordinate {
                                Text(String(format: "Start: %.5f, %.5f", c.latitude, c.longitude)).font(.caption2).foregroundStyle(.secondary)
                                if let n = u.startNote { Text(n).font(.caption).foregroundStyle(.secondary) }
                                Button("Drive to the start") { AppRouter.shared.drive(to: c, name: "\(u.name) start") }
                                    .font(.caption.weight(.semibold))
                            }
                            ForEach(u.sources.dropFirst(), id: \.self) { s in
                                if let url = URL(string: s.url) { Link(s.name, destination: url).font(.caption) }
                            }
                        }
                        .accessibilityIdentifier("bikeUnmapped-\(u.name)")
                    }
                } header: { Text("Known trails not on the map yet") } footer: {
                    Text("These have no GPS line in any source we can reach, so they can't be drawn or measured yet.")
                }
            }
            Section("Research gaps") {
                ForEach(store.network.gaps, id: \.self) { Text($0).font(.caption) }
            }
            Section {
                Text("Unsanctioned trails are on land where the owner doesn't permit bikes on singletrack. Riding there is tolerated but can mean a ticket. Ride at your own risk, stay on existing lines, and leave no trace. Signs on the ground win over this map.")
                    .font(.caption)
                Text(store.network.attribution + " Built \(store.network.built).").font(.caption2).foregroundStyle(.secondary)
            } header: { Text("About this map") }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
    }
}
