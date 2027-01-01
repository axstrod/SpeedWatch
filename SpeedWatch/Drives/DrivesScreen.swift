import Charts
import MapKit
import SwiftUI

/// Drive stats (in You): lifetime totals, recaps, chart, records and heatmap.
/// Pushed inside You's navigation stack.
struct DrivesScreen: View {
    var history: HistoryStore = .shared
    var autoDrive: AutoDriveDetector? = AppModel.shared.autoDrive
    @State private var period: DriveStats.Period = .week
    @State private var kindFilter: VehicleKind?
    @State private var carLink = CarLink.shared
    @State private var readiness = AutoRecordReadiness()
    @Environment(\.scenePhase) private var scenePhase
    private var kindsUsed: [VehicleKind] {
        VehicleKind.allCases.filter { k in history.trips.contains { $0.kind == k } }
    }
    private var trips: [TripRecord] {
        guard let k = kindFilter else { return history.trips }
        return history.trips.filter { $0.kind == k }
    }
    @AppStorage("showHeatmap") private var showHeatmap = false
    private let cal = Calendar.current

    var body: some View {
            List {
                if kindsUsed.count > 1 {
                    Picker("Vehicle type", selection: $kindFilter) {
                        Text("All").tag(VehicleKind?.none)
                        ForEach(kindsUsed) { k in Image(systemName: k.icon).tag(Optional(k)).accessibilityLabel(k.title) }
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                }
                // Something blocks automatic recording: show it first, not at the bottom.
                if !readiness.ready { autoSection }
                lifetime
                recap
                if !history.trips.isEmpty {
                    records
                    Section {
                        NavigationLink { DriverBoardScreen(history: history) } label: {
                            Label("Leaderboard", systemImage: "trophy")
                        }
                        Toggle(isOn: $showHeatmap) {
                            Label {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Heatmap on the map")
                                    Text(DriveHeat.note).font(.caption).foregroundStyle(.secondary)
                                }
                            } icon: { Image(systemName: "flame") }
                        }
                        .accessibilityIdentifier("heatmapToggle")
                        NavigationLink { HistoryList(history: history) } label: {
                            Label("All drives (\(history.trips.count))", systemImage: "list.bullet")
                        }
                    }
                }
                if readiness.ready { autoSection }
            }
            .appBackground()
            .navigationTitle("Drives")
            .task(id: autoDrive?.mode) { readiness = await AutoRecordReadiness.current() }
            .task(id: carLink.requireCar) { readiness = await AutoRecordReadiness.current() }
            .onChange(of: scenePhase) { _, p in   // back from Settings
                if p == .active { Task { readiness = await AutoRecordReadiness.current() } }
            }
    }

    // MARK: Lifetime

    private var lifetime: some View {
        let t = DriveStats.totals(trips)
        return Section {
            VStack(alignment: .leading, spacing: 4) {
                Text("Lifetime").font(.caption).foregroundStyle(.secondary).textCase(.uppercase)
                Text(t.miles.formatted(.number.precision(.fractionLength(t.miles < 100 ? 1 : 0))) + " mi")
                    .font(.system(size: 44, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .accessibilityIdentifier("lifetimeMiles")
                HStack(spacing: 0) {
                    stat("\(t.drives)", t.drives == 1 ? "trip" : "trips")
                    stat(t.hours.formatted(.number.precision(.fractionLength(t.hours < 10 ? 1 : 0))), "hours")
                    stat("\(t.places)", t.places == 1 ? "place" : "places")
                }
            }
            .padding(.vertical, 6)
            .accessibilityElement(children: .combine)
        }
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading) {
            Text(value).font(.title3.weight(.semibold)).monospacedDigit()
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Recap

    private var recap: some View {
        let now = Date()
        let cur = DriveStats.trips(trips, in: DriveStats.interval(period, now: now, calendar: cal))
        let prev = DriveStats.trips(trips, in: DriveStats.previous(period, now: now, calendar: cal))
        let t = DriveStats.totals(cur), p = DriveStats.totals(prev)
        let bars = DriveStats.bars(trips, period: period, now: now, calendar: cal)
        let unit: Calendar.Component = (period == .week || period == .month) ? .day : .month
        return Section {
            Picker("Period", selection: $period) {
                ForEach(DriveStats.Period.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            HStack(alignment: .firstTextBaseline) {
                Text(String(format: "%.1f mi", t.miles)).font(.title2.weight(.bold)).monospacedDigit()
                if period != .all, let c = DriveStats.change(t.miles, vs: p.miles) {
                    Text("\(c >= 0 ? "+" : "")\(c)% vs last \(period.rawValue)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(c >= 0 ? .green : .orange)
                }
                Spacer()
                Text("\(t.drives) trips · \(formatDuration(t.hours * 3600))")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if bars.contains(where: { $0.miles > 0 }) {
                Chart(bars) { b in
                    BarMark(x: .value("Date", b.start, unit: unit), y: .value("Miles", b.miles))
                        .foregroundStyle(NavColor.route.gradient)
                        .cornerRadius(3)
                }
                .chartYAxisLabel("mi")
                .frame(height: 160)
                .accessibilityLabel("Miles per \(unit == .day ? "day" : "month")")
            } else {
                Text(period == .all ? "No trips yet." : "No trips this \(period.rawValue).")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        } header: {
            Text("Recap")
        }
    }

    // MARK: Records

    private var records: some View {
        let r = DriveStats.records(trips, calendar: cal)
        return Section("Records") {
            if let d = r.longestDrive {
                NavigationLink {
                    TripDetailView(history: history, id: d.id)
                } label: {
                    LabeledContent("Longest trip", value: String(format: "%.1f mi", d.miles))
                }
            }
            if let d = r.longestDay {
                LabeledContent("Biggest day") {
                    Text(String(format: "%.1f mi · ", d.miles) + d.date.formatted(.dateTime.month(.abbreviated).day().year()))
                }
            }
            if let w = r.bestWeek {
                LabeledContent("Biggest week") {
                    Text(String(format: "%.1f mi · ", w.miles) + w.start.formatted(.dateTime.month(.abbreviated).day()))
                }
            }
            LabeledContent("Longest streak", value: r.longestStreakDays == 1 ? "1 day" : "\(r.longestStreakDays) days")
        }
    }

    // MARK: Auto-detect

    @ViewBuilder
    private var autoSection: some View {
        if let autoDrive {
            Section {
                Picker(selection: Binding(get: { autoDrive.mode }, set: { autoDrive.setMode($0) })) {
                    ForEach(AutoRecordMode.allCases) { m in Text(m.title).tag(m) }
                } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Record drives automatically")
                            Text("\(autoDrive.mode.detail) Free, always.").font(.caption).foregroundStyle(.secondary)
                        }
                    } icon: { Image(systemName: "record.circle").foregroundStyle(Theme.accent) }
                }
                .pickerStyle(.menu)
                .accessibilityIdentifier("autoDetectToggle")
                if autoDrive.isEnabled {
                    if readiness.ready {
                        Label("Ready to record your next drive", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                            .accessibilityIdentifier("autoRecordReady")
                    } else {
                        AutoRecordProblemsView(readiness: readiness)
                    }
                    Toggle(isOn: Binding(get: { carLink.requireCar }, set: { carLink.requireCar = $0 })) {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Only when my car is connected")
                                Text(carLink.pairings.isEmpty
                                     ? "Uses CarPlay, or a car stereo you pair in Garage › your car. Stops trains and buses being logged as drives."
                                     : "CarPlay or \(carLink.pairings.map(\.name).joined(separator: ", ")). Stops trains and buses being logged as drives.")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        } icon: { Image(systemName: "dot.radiowaves.left.and.right").foregroundStyle(Theme.accent) }
                    }
                    .accessibilityIdentifier("autoRequireCar")
                }
            } footer: {
                Text(autoDrive.isEnabled && !readiness.ready
                     ? "Fix the items above so drives start and save on their own."
                     : autoDrive.isEnabled && autoDrive.needsAlways
                     ? "Set Location to \"Always\" in Settings so drives start on their own."
                     : "Starts recording when your phone is in a moving car, stops a few minutes after you park, and logs the drive here with its route. Drive the same trip again with navigation and turn on Ghost to see your last drive in real time. Speed-camera alerts run during these drives too.")
            }
        }
    }
}

/// Every drive, newest first (the same list as the map's history sheet).
struct HistoryList: View {
    let history: HistoryStore
    var body: some View {
        List {
            ForEach(history.trips) { t in
                // Destination-style link: value links inside a pushed view pop right back out (the "flash").
                NavigationLink { TripDetailView(history: history, id: t.id) } label: { TripRow(trip: t) }
            }
                .onDelete { idx in history.delete(Set(idx.map { history.trips[$0].id })) }
        }
        .appBackground()
        .navigationTitle("All drives")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Drive heatmap: roads colored by how many of your drives used them, cool
/// blue for once through to white-hot for your most-driven roads, with a glow
/// under each so busy areas bloom.
struct DriveHeatmapContent: MapContent {
    let trips: [TripRecord]
    var body: some MapContent {
        let heat = DriveHeat.cached(trips)
        ForEach(heat.runs) { r in
            MapPolyline(r.line)
                .stroke(DriveHeat.color(r.level),
                        style: StrokeStyle(lineWidth: 3 + CGFloat(r.level) * 0.75, lineCap: .round, lineJoin: .round))
        }
    }
}

enum VehicleColor {
    static let names = ["blue", "red", "black", "white", "gray", "green", "orange", "yellow", "purple"]
    static func color(_ name: String) -> Color {
        switch name {
        case "red": .red; case "black": .primary; case "white": .gray.opacity(0.5); case "gray": .gray
        case "green": .green; case "orange": .orange; case "yellow": .yellow; case "purple": .purple
        default: .blue
        }
    }
}

struct VehicleEditor: View {
    let history: HistoryStore
    @State var vehicle: Vehicle
    @State private var yearText = ""
    @Environment(\.dismiss) private var dismiss
    private var isNew: Bool { !history.vehicles.contains { $0.id == vehicle.id } }
    private var makeHint: String {
        switch vehicle.kind {
        case .car: "Make (e.g. Toyota)"; case .motorcycle: "Make (e.g. Honda)"
        case .bicycle: "Brand (e.g. Trek)"; case .aircraft: "Manufacturer (e.g. Cessna)"
        }
    }
    private var modelHint: String {
        switch vehicle.kind {
        case .car: "Model (e.g. Camry)"; case .motorcycle: "Model (e.g. CBR600RR)"
        case .bicycle: "Model (e.g. Domane)"; case .aircraft: "Model or tail number (e.g. 172, N12345)"
        }
    }

    var body: some View {
        Form {
            Section {
                Picker("Type", selection: $vehicle.kind) {
                    ForEach(VehicleKind.allCases) { k in Label(k.title, systemImage: k.icon).tag(k) }
                }
                .pickerStyle(.menu)
                TextField("Nickname (optional)", text: $vehicle.name)
                TextField(makeHint, text: $vehicle.make)
                TextField(modelHint, text: $vehicle.model)
                TextField("Year", text: $yearText).keyboardType(.numberPad)
                Picker("Color", selection: $vehicle.colorName) {
                    ForEach(VehicleColor.names, id: \.self) { Text($0.capitalized).tag($0) }
                }
            }
            if vehicle.kind != .aircraft {
                VehiclePhotoAndLinkSection(vehicleID: vehicle.id)
            }
            if vehicle.kind == .car { CarModelSection(vehicle: vehicle) }
            if vehicle.kind == .car || vehicle.kind == .motorcycle {
                CarSpecsFields(specs: Binding(get: { vehicle.specs ?? CarSpecs() }, set: { vehicle.specs = $0.isEmpty ? nil : $0 }),
                               kind: vehicle.kind, buildSheet: BuildStore.shared.builds.first { $0.vehicleID == vehicle.id })
                Section {
                    NavigationLink { PremiumGate(.moods) { CarRoadsScreen(vehicle: vehicle, fromEditor: true) } } label: {
                        Label("Best roads for this \(vehicle.kind == .car ? "car" : "bike")", systemImage: "road.lanes.curved.right")
                    }
                    .accessibilityIdentifier("vehicleBestRoads")
                } footer: {
                    Text("Ranks roads near you for the tires, wheels, suspension and power above.")
                }
            }
            if !isNew {
                Section {
                    Button("Make default") { history.setDefaultVehicle(vehicle.id) }
                        .disabled(history.defaultVehicleID == vehicle.id)
                    Button("Remove vehicle", role: .destructive) { history.deleteVehicle(vehicle.id); dismiss() }
                }
            }
        }
        .appBackground()
        .navigationTitle(isNew ? "Add a vehicle" : vehicle.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    vehicle.year = Int(yearText)
                    history.saveVehicle(vehicle)
                    dismiss()
                }
                .disabled(vehicle.name.isEmpty && vehicle.make.isEmpty && vehicle.model.isEmpty)
            }
        }
        .onAppear { yearText = vehicle.year.map(String.init) ?? "" }
    }
}
