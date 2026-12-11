import MapKit
import SwiftUI

/// Roads > Road trips: saved trips, a new trip, and the statewide road list.
struct TripsScreen: View {
    var store: TripStore = .shared
    @State private var open: UUID?

    var body: some View {
        List {
            Section {
                Button {
                    open = store.create().id
                } label: {
                    Label("New road trip", systemImage: "plus.circle.fill").font(.headline)
                }
                .accessibilityIdentifier("newTrip")
                NavigationLink { CaliforniaDrivesView() } label: {
                    Label("California driving roads (\(ScenicCatalog.all.count))", systemImage: "map")
                }
                .accessibilityIdentifier("californiaRoads")
            } footer: {
                Text("Plan multi-stop trips anywhere in California. Add twisty detours near your route and find gas and food along the way.")
            }
            if !store.records.isEmpty {
                Section("Your trips") {
                    ForEach(store.records.sorted { $0.updatedAt > $1.updatedAt }) { p in
                        Button { open = p.id } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(p.name).font(.headline).foregroundStyle(.primary)
                                Text("\(p.stops.count) stops · \(p.stops.last?.name ?? "")")
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                    }
                    .onDelete { idx in
                        let sorted = store.records.sorted { $0.updatedAt > $1.updatedAt }
                        for i in idx { store.delete(id: sorted[i].id) }
                    }
                }
            }
        }
        .appBackground()
        .navigationTitle("Road trips")
        .navigationDestination(item: $open) { id in TripEditorView(planID: id) }
        #if DEBUG
        .onAppear {
            // CI: -SWTripDemo YES builds a San Jose → Big Sur → Morro Bay trip and opens it.
            if UserDefaults.standard.bool(forKey: "SWTripDemo"), open == nil {
                var p = store.create(name: "Big Sur weekend")
                p.stops = [TripStop(name: "San Jose", lat: 37.3382, lng: -121.8863)]
                    + TripMath.scenicStops(ScenicCatalog.all.first { $0.id == "ca-big-sur" }!, reversed: false)
                    + [TripStop(name: "Morro Bay", lat: 35.3658, lng: -120.8499)]
                store.upsert(p)
                open = p.id
            }
        }
        #endif
    }
}

/// One trip: map, stops, legs, detours, gas and food, and leg-by-leg driving.
struct TripEditorView: View {
    let planID: UUID
    var store: TripStore = .shared
    @State private var planner = TripPlanner()
    @State private var adding = false
    @State private var renaming = false
    @State private var name = ""
    @State private var camera: MapCameraPosition = .automatic

    private var plan: TripPlan? { store.plan(planID) }

    var body: some View {
        Group {
            if let plan { content(plan) } else { ContentUnavailableView("Trip deleted", systemImage: "trash") }
        }
        .appBackground()
        .navigationTitle(plan?.name ?? "Road trip")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Rename", systemImage: "pencil") { name = plan?.name ?? ""; renaming = true }
                    Button("Re-route", systemImage: "arrow.triangle.2.circlepath") {
                        if let plan { Task { await planner.route(plan, force: true) } }
                    }
                } label: { Image(systemName: "ellipsis.circle") }
            }
        }
        .alert("Trip name", isPresented: $renaming) {
            TextField("Name", text: $name)
            Button("Save") { if var p = plan, !name.isEmpty { p.name = name; store.upsert(p) } }
            Button("Cancel", role: .cancel) {}
        }
        .sheet(isPresented: $adding) {
            AddStopSheet { stop in
                guard var p = plan else { return }
                p.stops.append(stop)
                store.upsert(p)
            }
        }
        .task(id: plan?.stops.map(\.id)) {
            if let plan { await planner.route(plan) }
        }
    }

    @ViewBuilder
    private func content(_ plan: TripPlan) -> some View {
        List {
            Section {
                map(plan).frame(height: 280).listRowInsets(EdgeInsets())
                summary(plan)
            }
            Section {
                ForEach(Array(plan.stops.enumerated()), id: \.element.id) { i, s in
                    stopRow(s, index: i, plan: plan)
                }
                .onMove { from, to in
                    var p = plan
                    p.stops.move(fromOffsets: from, toOffset: to)
                    p.currentLeg = 0
                    store.upsert(p)
                }
                .onDelete { idx in
                    var p = plan
                    for i in idx.sorted(by: >) where p.stops.indices.contains(i) { p.stops = TripMath.remove(p.stops[i].id, from: p.stops) }
                    p.currentLeg = min(p.currentLeg, max(0, p.stops.count - 2))
                    store.upsert(p)
                }
                Button { adding = true } label: { Label("Add a stop", systemImage: "plus") }
                    .accessibilityIdentifier("addStop")
            } header: {
                HStack { Text("Stops"); Spacer(); EditButton().font(.caption) }
            } footer: {
                Text("Drag to reorder. Each leg is a separate Apple Maps route; start the next one when you arrive.")
            }
            if plan.stops.count > 1 { driveSection(plan) }
            detourSection(plan)
            stopsSection(plan)
        }
    }

    // MARK: Map

    private func map(_ plan: TripPlan) -> some View {
        Map(position: $camera) {
            ForEach(planner.legs) { leg in
                if !leg.line.isEmpty {
                    MapPolyline(coordinates: leg.line)
                        .stroke(legColor(leg.index, plan), lineWidth: isScenic(leg.index, plan) ? 6 : 4)
                }
            }
            ForEach(Array(plan.stops.enumerated()), id: \.element.id) { i, s in
                if let c = planner.coordinate(of: s) {
                    Annotation(s.name, coordinate: c) {
                        ZStack {
                            Circle().fill(color(s.kind)).frame(width: 26, height: 26)
                            Text("\(i + 1)").font(.caption.bold()).foregroundStyle(.white)
                        }
                    }
                }
            }
            ForEach(planner.detours.prefix(5), id: \.road.id) { d in
                Marker(d.road.name, systemImage: "road.lanes.curved.right", coordinate: d.reversed ? d.road.end.coordinate : d.road.start.coordinate)
                    .tint(.orange.opacity(0.6))
            }
        }
        .mapStyle(.standard(elevation: .realistic, pointsOfInterest: .excludingAll))
        .overlay(alignment: .topTrailing) {
            if planner.isRouting { ProgressView().padding(8).background(.thinMaterial, in: Capsule()).padding(8) }
        }
    }

    private func isScenic(_ leg: Int, _ plan: TripPlan) -> Bool {
        plan.stops.indices.contains(leg + 1) && plan.stops[leg + 1].kind == .scenicEnd
    }

    private func legColor(_ leg: Int, _ plan: TripPlan) -> Color {
        isScenic(leg, plan) ? .orange : (leg == plan.currentLeg ? Theme.accent : Color.blue.opacity(0.7))
    }

    private func color(_ k: TripStop.Kind) -> Color {
        switch k {
        case .here: return .blue
        case .scenicStart, .scenicEnd: return .orange
        case .gas: return .green
        case .food: return .pink
        case .place: return Theme.accent
        }
    }

    private func summary(_ plan: TripPlan) -> some View {
        HStack {
            tile(planner.legs.isEmpty ? "--" : "\(Int(planner.totalMiles.rounded()))", "miles")
            tile(planner.legs.isEmpty ? "--" : TripMath.duration(planner.totalTime), "driving")
            tile("\(Int(planner.scenicMiles.rounded()))", "twisty mi")
        }
        .accessibilityElement(children: .combine)
    }

    private func tile(_ v: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(v).font(.title3.bold().monospacedDigit()).minimumScaleFactor(0.6).lineLimit(1)
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Stops

    private func stopRow(_ s: TripStop, index i: Int, plan: TripPlan) -> some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().fill(color(s.kind)).frame(width: 30, height: 30)
                Image(systemName: s.symbol).font(.caption.bold()).foregroundStyle(.white)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(s.name).font(.subheadline.weight(.semibold)).lineLimit(2)
                if i > 0, let leg = planner.legs.first(where: { $0.index == i - 1 }) {
                    if let e = leg.error {
                        Text(e).font(.caption).foregroundStyle(.red)
                    } else if let r = leg.route {
                        Text("\(Units.distance(r.distance)) · \(TripMath.duration(r.expectedTravelTime))\(s.kind == .scenicEnd ? " of twisties" : "")")
                            .font(.caption).foregroundStyle(.secondary)
                        if s.kind == .scenicEnd, let road = ScenicCatalog.all.first(where: { $0.id == s.roadID }),
                           TripMath.likelyClosed(routedMi: r.distance / TripMath.metresPerMile, roadMi: road.miles) {
                            Label("Apple Maps routes around this road right now. It may be closed\(road.seasonal ? " for the season" : ""). Check Caltrans.", systemImage: "exclamationmark.triangle.fill")
                                .font(.caption).foregroundStyle(.orange)
                        }
                    }
                } else if i == 0 {
                    Text("Start").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func driveSection(_ plan: TripPlan) -> some View {
        let leg = min(plan.currentLeg, plan.stops.count - 2)
        let to = plan.stops[leg + 1]
        return Section {
            Button {
                if let c = planner.coordinate(of: to) { AppRouter.shared.drive(to: c, name: to.name) }
            } label: {
                Label("Drive leg \(leg + 1) of \(plan.stops.count - 1): to \(to.name)", systemImage: "car.fill")
                    .font(.headline)
            }
            .accessibilityIdentifier("driveLeg")
            if leg < plan.stops.count - 2 {
                Button("I've arrived, next leg") { var p = plan; p.currentLeg = leg + 1; store.upsert(p) }
            }
            if leg > 0 {
                Button("Back to leg \(leg)") { var p = plan; p.currentLeg = leg - 1; store.upsert(p) }
                    .foregroundStyle(.secondary)
            }
        } header: { Text("Drive") }
    }

    // MARK: Detours

    @ViewBuilder
    private func detourSection(_ plan: TripPlan) -> some View {
        Section {
            Picker("Search within", selection: $planner.detourRadiusMi) {
                Text("10 mi").tag(10.0); Text("25 mi").tag(25.0); Text("50 mi").tag(50.0)
            }
            .pickerStyle(.segmented)
            if planner.detours.isEmpty {
                Text(planner.isRouting ? "Routing…" : "No twisty roads near this route. Try a wider search.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach(planner.detours, id: \.road.id) { d in
                HStack(spacing: 12) {
                    Image(systemName: d.road.symbol).foregroundStyle(.orange).frame(width: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(d.road.name).font(.subheadline.weight(.semibold))
                        Text("\(d.road.highway) · \(Int(d.road.miles)) mi · \(d.road.characterLabel) · \(Units.distance(d.offRouteM)) off route\(d.road.seasonal ? " · seasonal" : "")")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        var p = plan
                        p.stops = TripMath.insert(TripMath.scenicStops(d.road, reversed: d.reversed), intoLeg: d.leg, of: p.stops)
                        store.upsert(p)
                    } label: { Image(systemName: "plus.circle.fill").font(.title2) }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Add \(d.road.name)")
                }
            }
        } header: {
            Text("Twisty detours near your route")
        } footer: {
            Text("Adds the road's start and end as stops. Endpoints are approximate; check the orange line before you go. Posted limits govern.")
        }
    }

    // MARK: Gas and food

    @ViewBuilder
    private func stopsSection(_ plan: TripPlan) -> some View {
        Section {
            Stepper("Gas every \(Int(plan.gasEveryMi)) mi", value: Binding(
                get: { plan.gasEveryMi },
                set: { var p = plan; p.gasEveryMi = $0; store.upsert(p) }), in: 60...400, step: 20)
            Button {
                Task { await planner.findStops(gasEveryMi: plan.gasEveryMi) }
            } label: {
                if planner.isSearchingPlaces { ProgressView() } else { Label("Find gas and food along the route", systemImage: "magnifyingglass") }
            }
            .disabled(planner.legs.allSatisfy { $0.route == nil } || planner.isSearchingPlaces)
            .accessibilityIdentifier("findStops")
            if let n = planner.placesNote { Text(n).font(.caption).foregroundStyle(.secondary) }
            ForEach(planner.places) { pl in
                HStack(spacing: 12) {
                    Image(systemName: pl.kind == .gas ? "fuelpump.fill" : "fork.knife")
                        .foregroundStyle(pl.kind == .gas ? .green : .pink).frame(width: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(pl.name).font(.subheadline)
                        Text("Leg \(pl.leg + 1), around mile \(Int(pl.atMile.rounded()))").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button {
                        var p = plan
                        p.stops = TripMath.insert([TripStop(name: pl.name, lat: pl.lat, lng: pl.lng, kind: pl.kind)], intoLeg: pl.leg, of: p.stops)
                        store.upsert(p)
                    } label: { Image(systemName: "plus.circle.fill").font(.title2) }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Add \(pl.name)")
                }
            }
        } header: {
            Text("Gas and food")
        } footer: {
            Text("Gas at your interval, a meal about every 2½ hours of driving, each within 3 miles of the route.")
        }
    }
}

/// Search anywhere in California, or use my location.
struct AddStopSheet: View {
    var onPick: (TripStop) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var results: [MKMapItem] = []
    @State private var searching = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button { onPick(.here()); dismiss() } label: { Label("My location", systemImage: "location.fill") }
                }
                if searching { ProgressView() }
                ForEach(results, id: \.self) { item in
                    Button {
                        let c = item.placemark.coordinate
                        onPick(TripStop(name: item.name ?? "Stop", lat: c.latitude, lng: c.longitude))
                        dismiss()
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.name ?? "Place").foregroundStyle(.primary)
                            Text(item.placemark.title ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
            }
            .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "City, place or lat, lng")
            .onSubmit(of: .search) {
                Task { searching = true; results = await TripPlanner.searchPlaces(text); searching = false }
            }
            .navigationTitle("Add a stop")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}

/// The statewide road list, grouped by region.
struct CaliforniaDrivesView: View {
    var body: some View {
        List {
            ForEach(ScenicCatalog.regionOrder, id: \.self) { region in
                let roads = ScenicCatalog.all.filter { $0.region == region }
                if !roads.isEmpty {
                    Section(region) {
                        ForEach(roads) { r in
                            NavigationLink { ScenicRoadDetail(road: r) } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: r.symbol).foregroundStyle(.orange).frame(width: 28)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(r.name).font(.subheadline.weight(.semibold))
                                        Text("\(r.highway) · \(Int(r.miles)) mi · \(r.characterLabel)\(r.seasonal ? " · seasonal" : "")")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            Section {
                Text("Bay Area roads near San Jose are measured in The Twisties. Statewide endpoints are approximate; the line comes from Apple Maps.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .appBackground()
        .navigationTitle("California roads")
    }
}

struct ScenicRoadDetail: View {
    let road: ScenicRoad
    @State private var line: [CLLocationCoordinate2D] = []
    @State private var miles: Double?
    @State private var trip: UUID?

    var body: some View {
        List {
            Section {
                Map {
                    if !line.isEmpty { MapPolyline(coordinates: line).stroke(.orange, lineWidth: 5) }
                    Marker(road.start.label, systemImage: "flag.fill", coordinate: road.start.coordinate).tint(.green)
                    Marker(road.end.label, systemImage: "flag.checkered", coordinate: road.end.coordinate).tint(.red)
                }
                .mapStyle(.hybrid(elevation: .realistic))
                .frame(height: 260)
                .listRowInsets(EdgeInsets())
                VStack(alignment: .leading, spacing: 6) {
                    Text("\(road.highway) · \(road.region)").font(.caption).foregroundStyle(.secondary)
                    Text("\(road.characterLabel) · about \(Int(road.miles)) mi\(miles.map { String(format: " (Apple Maps: %.0f mi)", $0) } ?? "")")
                        .font(.subheadline.weight(.semibold))
                    Text(road.note).font(.subheadline)
                    if let m = miles, TripMath.likelyClosed(routedMi: m, roadMi: road.miles) {
                        Label("Apple Maps can't route along this road right now, so the line shows the way around. It's probably closed\(road.seasonal ? " for the season" : ""). Check Caltrans.", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption).foregroundStyle(.orange)
                    }
                    if road.seasonal {
                        Label("Seasonal: can close for snow or in winter. Check Caltrans.", systemImage: "snowflake")
                            .font(.caption).foregroundStyle(.orange)
                    }
                    Text("From \(road.start.label) to \(road.end.label).").font(.caption).foregroundStyle(.secondary)
                }
            }
            Section {
                Button { AppRouter.shared.drive(to: road.start.coordinate, name: "\(road.name) start") } label: {
                    Label("Route to the start", systemImage: "car.fill")
                }
                Button { trip = TripStore.shared.create(road: road).id } label: {
                    Label("Plan a road trip with this road", systemImage: "map")
                }
            }
        }
        .appBackground()
        .navigationTitle(road.name)
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $trip) { TripEditorView(planID: $0) }
        .task {
            let req = MKDirections.Request()
            req.source = MKMapItem(placemark: MKPlacemark(coordinate: road.start.coordinate))
            req.destination = MKMapItem(placemark: MKPlacemark(coordinate: road.end.coordinate))
            req.transportType = .automobile
            if let r = try? await MKDirections(request: req).calculate().routes.first {
                line = NavigationModel.coordinates(r.polyline)
                miles = r.distance / TripMath.metresPerMile
            }
        }
    }
}
struct TripsDestination: Hashable {}
