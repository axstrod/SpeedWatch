import MapKit
import SwiftUI

extension OffroadTier {
    var color: Color { switch self { case .green: .green; case .yellow: .yellow; case .red: .red } }
}

/// The off-road map: legal Forest Service and BLM routes for your vehicle,
/// coloured Green / Yellow / Red, with a terrain panel on tap.
struct OffroadMapScreen: View {
    @State private var model = OffroadModel.shared
    @State private var camera: MapCameraPosition = .region(MKCoordinateRegion(
        center: .init(latitude: 39.36, longitude: -122.62), span: .init(latitudeDelta: 0.25, longitudeDelta: 0.25)))  // Mendocino NF
    @State private var region: MKCoordinateRegion?
    @State private var selected: OffroadRoute?
    @State private var showLayers = false

    var body: some View {
        MapReader { proxy in
            Map(position: $camera) {
                if model.showAreas {
                    ForEach(model.areas) { a in
                        ForEach(Array(a.rings.enumerated()), id: \.offset) { _, ring in
                            MapPolygon(coordinates: ring)
                                .foregroundStyle(areaColor(a.designation).opacity(0.15))
                                .stroke(areaColor(a.designation).opacity(0.6), lineWidth: 1)
                        }
                    }
                }
                if model.showRoutes {
                    ForEach(model.visible) { v in
                        MapPolyline(coordinates: v.route.coordinates)
                            .stroke(v.result.tier.color.opacity(v.result.openToday ? 0.95 : 0.4),
                                    style: StrokeStyle(lineWidth: selected?.id == v.id ? 7 : (v.route.kind == .trail ? 3 : 4),
                                                       lineCap: .round, dash: v.route.kind == .trail ? [6, 4] : []))
                    }
                }
                if model.showParks {
                    ForEach(DirtCatalog.all) { s in
                        Marker(s.name, systemImage: "flag.checkered", coordinate: s.coordinate).tint(.orange)
                    }
                }
                UserAnnotation()
            }
            .mapStyle(.hybrid(elevation: .realistic))
            .mapControls { MapUserLocationButton(); MapCompass(); MapScaleView() }
            .onMapCameraChange(frequency: .onEnd) { ctx in
                region = ctx.region
                Task { await model.load(region: ctx.region) }
            }
            .onTapGesture { pt in
                guard let c = proxy.convert(pt, from: .local), let r = region else { return }
                // ~24 points of slop at the current zoom.
                let metresPerPoint = r.span.latitudeDelta * 111_000 / 700
                selected = model.route(near: c, tolerance: max(30, metresPerPoint * 24))
                if let s = selected { Task { await model.measureGrade(s) } }
            }
        }
        .ignoresSafeArea(edges: .bottom)
        .safeAreaInset(edge: .top) { topBar }
        .safeAreaInset(edge: .bottom) { bottom }
        .navigationTitle("Off-road map")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showLayers = true } label: { Image(systemName: "square.3.layers.3d") }
                    .accessibilityLabel("Map layers")
            }
        }
        .sheet(isPresented: $showLayers) { layers.presentationDetents([.medium]) }
    }

    private var topBar: some View {
        VStack(spacing: 6) {
            Picker("Vehicle", selection: $model.vehicle) {
                ForEach(OffroadVehicle.allCases) { v in Text(v.title).tag(v) }
            }
            .pickerStyle(.menu)
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(.ultraThinMaterial, in: Capsule())
            .accessibilityIdentifier("offroadVehicle")
            HStack(spacing: 6) {
                ForEach(OffroadTier.allCases, id: \.self) { t in
                    Button {
                        if model.showTiers.contains(t) { model.showTiers.remove(t) } else { model.showTiers.insert(t) }
                    } label: {
                        HStack(spacing: 4) {
                            Circle().fill(t.color).frame(width: 10, height: 10)
                            Text("\(t.title) \(model.counts()[t] ?? 0)").font(.caption.weight(.semibold).monospacedDigit())
                        }
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(.ultraThinMaterial, in: Capsule())
                        .opacity(model.showTiers.contains(t) ? 1 : 0.4)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(t.title): \(t.meaning), \(model.showTiers.contains(t) ? "shown" : "hidden")")
                }
                if model.isLoading { ProgressView().padding(.leading, 4) }
            }
        }
        .padding(.top, 4)
    }

    @ViewBuilder
    private var bottom: some View {
        VStack(spacing: 8) {
            if let s = selected, let t = model.tiers[s.id] {
                panel(s, t)
            } else if let st = model.status {
                Text(st).font(.footnote).padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
            } else {
                Text("Tap a line for terrain and access. Every coloured line is a designated legal route for your vehicle; signs on the ground win.")
                    .font(.caption).foregroundStyle(.secondary).padding(10)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12))
            }
        }
        .padding(.horizontal).padding(.bottom, 8)
    }

    private func panel(_ r: OffroadRoute, _ t: OffroadTiering.Result) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Circle().fill(t.tier.color).frame(width: 12, height: 12)
                Text("\(t.tier.title): \(t.tier.meaning)").font(.caption.weight(.bold))
                Spacer()
                Button { selected = nil } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
            }
            Text(r.name).font(.headline)
            Text("\(r.kind == .trail ? "Trail" : "Road") · \(Units.distance(r.lengthM))"
                 + (r.maintenanceLevel.map { " · maintenance level \($0)" } ?? "")
                 + (r.surface.map { " · \($0)" } ?? ""))
                .font(.caption).foregroundStyle(.secondary)
            Group {
                if let g = model.grades[r.id] {
                    Text(String(format: "Max mapped grade %.0f%% (measured from elevation data)", g))
                } else {
                    Text("Measuring grade…").foregroundStyle(.secondary)
                }
                Text("Open for \(model.vehicle.title.lowercased())s: \(t.datesOpen ?? "year-round")\(t.openToday ? "" : " (closed today)")")
            }
            .font(.caption)
            ForEach(t.reasons, id: \.self) { Label($0, systemImage: "info.circle").font(.caption2) }
            HStack {
                Button { AppRouter.shared.drive(to: r.coordinates[0], name: "\(r.name) start") } label: {
                    Label("Route to one end", systemImage: "car.fill").font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                Spacer()
                Text("Source: \(r.source)\(model.dataDate.map { ", \($0.formatted(date: .abbreviated, time: .omitted))" } ?? "")")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .contain)
    }

    private var layers: some View {
        NavigationStack {
            Form {
                Section("Layers") {
                    Toggle("Legal routes (Forest Service)", isOn: $model.showRoutes)
                    Toggle("BLM OHV areas (teal open, blue limited, grey closed)", isOn: $model.showAreas)
                    Toggle("OHV parks and MX tracks", isOn: $model.showParks)
                }
                Section("Tiers") {
                    ForEach(OffroadTier.allCases, id: \.self) { t in
                        Label { Text("\(t.title): \(t.meaning)") } icon: { Circle().fill(t.color).frame(width: 12) }
                    }
                    Text("All three are legal designated routes. The colour is how much is known: maintenance, season, mapped grade, length. Private land and closed routes are never shown.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section {
                    Button("Reload this area") { if let r = region { Task { await model.load(region: r, force: true) } } }
                }
            }
            .navigationTitle("Map layers")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func areaColor(_ d: String) -> Color {
        switch d.lowercased() { case "open": .teal; case "limited": .blue; case "closed": .gray; default: .clear }
    }
}
