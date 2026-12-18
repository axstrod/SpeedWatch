import CoreLocation
import SwiftUI

/// The spec sections inside the vehicle editor: tires and wheels, suspension, power.
struct CarSpecsFields: View {
    @Binding var specs: CarSpecs
    var kind: VehicleKind = .car
    var buildSheet: BuildSheet?

    var body: some View {
        Section {
            TextField("Tire size (e.g. 245/40R18 97W)", text: Binding(
                get: { specs.tireSize ?? "" },
                set: { t in
                    specs.tireSize = t.isEmpty ? nil : t
                    if specs.speedRating == nil, let r = TireSize.speedRating(in: t) { specs.speedRating = r }
                }))
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .accessibilityIdentifier("specTireSize")
            if let z = specs.parsedSize {
                Text(String(format: "%ld mm wide · %.1f in sidewall · %.0f in wheel · %.1f in tall", z.widthMM, z.sidewallIn, z.rimIn, z.diameterIn))
                    .font(.caption).foregroundStyle(.secondary)
            } else if let t = specs.tireSize, !t.isEmpty {
                Text("Type it as on the sidewall, like 245/40R18.").font(.caption).foregroundStyle(.orange)
            }
            Picker("Tire type", selection: $specs.tireType) {
                Text("Not set").tag(CarSpecs.TireType?.none)
                ForEach(CarSpecs.TireType.allCases) { Text($0.title).tag(Optional($0)) }
            }
            Picker("Speed rating", selection: $specs.speedRating) {
                Text("Not set").tag(CarSpecs.SpeedRating?.none)
                ForEach(CarSpecs.SpeedRating.allCases) { Text($0.title).tag(Optional($0)) }
            }
            number("Treadwear (UTQG, e.g. 200)", int: $specs.treadwear)
            if specs.parsedSize == nil {
                number("Rim size (in)", double: $specs.rimIn)
            }
        } header: {
            Text("Tires and wheels")
        } footer: {
            Text("All on the tire sidewall. Treadwear is the UTQG number: lower is softer and grippier.")
        }
        Section {
            Picker("Suspension", selection: $specs.suspension) {
                Text("Not set").tag(CarSpecs.Suspension?.none)
                ForEach(CarSpecs.Suspension.allCases) { Text($0.title).tag(Optional($0)) }
            }
            if kind == .car {
                number("Ground clearance (in)", double: $specs.clearanceIn)
            }
            Picker("Drivetrain", selection: $specs.drivetrain) {
                Text("Not set").tag(CarSpecs.Drivetrain?.none)
                ForEach(CarSpecs.Drivetrain.allCases) { Text($0.title).tag(Optional($0)) }
            }
            number("Horsepower", int: $specs.hp)
            number("Curb weight (lb)", int: $specs.weightLb)
            if let b = buildSheet, specs.hp == nil || specs.weightLb == nil || specs.drivetrain == nil,
               b.specs.stockHP != nil || b.specs.weightLb != nil {
                Button("Fill from your build sheet") {
                    if specs.hp == nil { specs.hp = b.specs.stockHP.map { $0 + max(0, b.gain ?? 0) } }
                    if specs.weightLb == nil { specs.weightLb = b.specs.weightLb }
                    if specs.drivetrain == nil { specs.drivetrain = CarSpecs.Drivetrain.allCases.first { $0.title == b.specs.drivetrain } }
                }
            }
        } header: {
            Text("Suspension and power")
        } footer: {
            Text(kind == .car
                 ? "Measure clearance at the lowest point up front (lip or splitter). Leave it blank and SpeedWatch assumes a typical height for the suspension."
                 : "Power and weight set which roads suit the bike.")
        }
    }

    private func number(_ title: String, int: Binding<Int?>) -> some View {
        TextField(title, text: Binding(get: { int.wrappedValue.map(String.init) ?? "" },
                                       set: { int.wrappedValue = Int($0.filter(\.isNumber)) }))
            .keyboardType(.numberPad)
    }

    private func number(_ title: String, double: Binding<Double?>) -> some View {
        TextField(title, text: Binding(get: { double.wrappedValue.map { $0.truncatingRemainder(dividingBy: 1) == 0 ? String(Int($0)) : String($0) } ?? "" },
                                       set: { double.wrappedValue = Double($0.filter { $0.isNumber || $0 == "." }) }))
            .keyboardType(.decimalPad)
    }
}

/// Garage › a car › "Best roads for this car": the Bay Area catalog ranked
/// for this car's setup, with why each road suits it (or doesn't).
struct CarRoadsScreen: View {
    /// The car as passed in. From the Garage the saved copy wins (so spec edits
    /// show up); from the vehicle editor the unsaved edits win.
    let car: Vehicle
    var fromEditor = false
    var catalog: BayAreaRoads = .shared
    var history: HistoryStore = .shared
    @State private var mood: RoadMood? = nil
    @State private var showAvoid = false

    init(vehicle: Vehicle, fromEditor: Bool = false) {
        car = vehicle
        self.fromEditor = fromEditor
    }

    private var vehicle: Vehicle { fromEditor ? car : (history.vehicles.first { $0.id == car.id } ?? car) }
    private var specs: CarSpecs { vehicle.specs ?? CarSpecs() }
    private var origin: CLLocationCoordinate2D {
        AppModel.shared.trip.location.fix?.coordinate ?? .init(latitude: 37.3382, longitude: -121.8863)
    }
    private var ranked: [CarRoadPick] {
        CarRoadMatch.rank(catalog, specs: specs, kind: vehicle.kind, mood: mood)
    }

    var body: some View {
        let all = ranked
        let list = showAvoid ? Array(all.reversed().filter { $0.fit.verdict == .poor || !$0.fit.cons.isEmpty }.prefix(20)) : Array(all.prefix(20))
        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Label(vehicle.title.isEmpty ? "Your car" : vehicle.title, systemImage: vehicle.kind.icon).font(.headline)
                    if specs.isEmpty {
                        Text("Add your tires, wheels and suspension to rank roads for this setup. Until then this is the general list.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    } else {
                        FlowChips(items: specs.summary)
                    }
                    if !fromEditor {
                        NavigationLink { SpecsEditorPage(vehicle: vehicle) } label: {
                            Text(specs.isEmpty ? "Add specs" : "Edit specs").font(.subheadline.weight(.semibold))
                        }
                        .accessibilityIdentifier("carRoadsEditSpecs")
                    }
                }
                Picker("Show", selection: $showAvoid) {
                    Text("Best for this car").tag(false)
                    Text("Think twice").tag(true)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("carRoadsMode")
                Picker("Mood", selection: $mood) {
                    Text("Any road").tag(RoadMood?.none)
                    ForEach(RoadMood.allCases) { Text($0.title).tag(Optional($0)) }
                }
            }
            Section {
                if list.isEmpty {
                    Text("Nothing here: every road in this mood suits the setup.").foregroundStyle(.secondary)
                }
                ForEach(Array(list.enumerated()), id: \.element.id) { i, item in
                    NavigationLink { AreaRoadDetail(road: item.road, origin: origin, carFit: item.fit, carName: vehicle.title) } label: {
                        CarRoadRow(rank: i + 1, road: item.road, fit: item.fit, showCons: showAvoid,
                                   distanceMi: catalog.distanceMi(item.road, from: origin))
                    }
                    .accessibilityIdentifier("carRoadRow")
                }
            } footer: {
                Text("Matched on SpeedWatch's road ratings, cautions and measured corners. Check the road yourself: surfaces change. Posted limits govern.")
            }
        }
        .appBackground()
        .navigationTitle("Roads for this car")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// The editor on its own page, reached from the roads list; saves on Done.
private struct SpecsEditorPage: View {
    let vehicle: Vehicle
    @State private var specs = CarSpecs()
    @Environment(\.dismiss) private var dismiss
    var history: HistoryStore = .shared

    var body: some View {
        Form {
            CarSpecsFields(specs: $specs, kind: vehicle.kind, buildSheet: BuildStore.shared.builds.first { $0.vehicleID == vehicle.id })
        }
        .appBackground()
        .navigationTitle("Specs")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    var v = history.vehicles.first { $0.id == vehicle.id } ?? vehicle
                    v.specs = specs.isEmpty ? nil : specs
                    if history.vehicles.contains(where: { $0.id == v.id }) { history.saveVehicle(v) }
                    dismiss()
                }
            }
        }
        .onAppear { specs = (history.vehicles.first { $0.id == vehicle.id } ?? vehicle).specs ?? CarSpecs() }
    }
}

struct CarRoadRow: View {
    let rank: Int
    let road: AreaRoad
    let fit: CarRoadFit
    var showCons = false
    var distanceMi: Double?

    private var color: Color {
        switch fit.verdict {
        case .great: Color(red: 0.35, green: 0.8, blue: 0.45)
        case .good: Theme.accent
        case .okay: .secondary
        case .poor: Color(red: 1.0, green: 0.42, blue: 0.2)
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 2) {
                Text("\(Int(fit.score.rounded()))").font(Theme.instrument(17, weight: .bold)).foregroundStyle(color)
                DashLabel("fit")
            }
            .frame(width: 34)
            VStack(alignment: .leading, spacing: 4) {
                Text(road.name).font(.headline)
                Text("\(road.segment) · \(road.region)" + (distanceMi.map { String(format: " · %.0f mi away", $0) } ?? ""))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                let reason = showCons ? (fit.cons.first ?? fit.pros.first) : (fit.pros.first ?? fit.cons.first)
                if let reason {
                    let good = showCons ? fit.cons.isEmpty : !fit.pros.isEmpty
                    Label(reason, systemImage: good ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(good ? Color.primary : Color.orange)
                        .lineLimit(2)
                }
            }
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(rank). \(road.name), \(fit.verdict.title), \(Int(fit.score.rounded())) fit")
    }
}

/// The "for your car" box at the top of a road's page.
struct CarFitCard: View {
    let fit: CarRoadFit
    let carName: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("\(fit.verdict.title) for \(carName.isEmpty ? "your car" : carName)").font(.headline)
                Spacer()
                Text("\(Int(fit.score.rounded()))/100").font(Theme.instrument(15, weight: .bold)).foregroundStyle(Theme.accent)
            }
            ForEach(fit.pros, id: \.self) { Label($0, systemImage: "checkmark.circle.fill").font(.subheadline) }
            ForEach(fit.cons, id: \.self) { Label($0, systemImage: "exclamationmark.triangle.fill").font(.subheadline).foregroundStyle(.orange) }
            if fit.pros.isEmpty && fit.cons.isEmpty {
                Text("Nothing about this road stands out for the setup, good or bad.").font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Wrapping row of small capsule labels.
struct FlowChips: View {
    let items: [String]
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) { ForEach(items, id: \.self) { chip($0) } }
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(stride(from: 0, to: items.count, by: 3)), id: \.self) { i in
                    HStack(spacing: 6) { ForEach(items[i..<min(i + 3, items.count)], id: \.self) { chip($0) } }
                }
            }
        }
    }
    private func chip(_ s: String) -> some View {
        Text(s).font(.caption.weight(.medium)).lineLimit(1)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(Theme.accent.opacity(0.15), in: Capsule())
    }
}

/// Garage section: one row per car, into its ranked roads.
struct CarRoadsSection: View {
    let history: HistoryStore

    var body: some View {
        let cars = history.vehicles.filter { $0.kind == .car || $0.kind == .motorcycle }
        if !cars.isEmpty {
            Section {
                ForEach(cars) { v in
                    NavigationLink { CarRoadsScreen(vehicle: v) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "road.lanes.curved.right").font(.title2).foregroundStyle(Theme.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Best roads for \(v.title)").font(.headline)
                                Text(v.specs.map { $0.summary.prefix(3).joined(separator: " · ") } ?? "Add tires and suspension to rank roads for it")
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                    }
                    .accessibilityIdentifier("carRoads-\(v.title)")
                }
            } header: {
                Text("Roads for your setup")
            }
        }
    }
}
