import Charts
import Observation
import SwiftUI

/// One fill-up. Stays on the phone.
struct FuelEntry: SyncedRecord, Hashable {
    var id = UUID()
    var vehicleID: UUID
    var date = Date()
    var gallons: Double
    var totalCost: Double
    /// Odometer at the fill, if entered. Without it, MPG uses recorded drives.
    var odometer: Double?
    var fullTank = true
    var station = ""
    var createdAt = Date()
    var updatedAt = Date()
    var syncState: SyncState = .localOnly

    var pricePerGallon: Double { gallons > 0 ? totalCost / gallons : 0 }
}

/// Numbers for one car, all pure so they can be tested.
struct FuelStats: Equatable {
    var fills: Int
    var gallons: Double
    var spent: Double
    var avgPrice: Double
    /// MPG of each full-to-full interval, oldest first.
    var mpgHistory: [Double]
    var avgMPG: Double?
    var lastMPG: Double?
    /// Fuel cost per mile, from MPG and average price.
    var costPerMile: Double?
    var thisMonth: Double

    /// `milesBetween` gives recorded drive miles between two dates, used when
    /// a fill has no odometer.
    static func compute(_ entries: [FuelEntry], now: Date = Date(), calendar: Calendar = .current,
                        milesBetween: (Date, Date) -> Double = { _, _ in 0 }) -> FuelStats {
        let e = entries.sorted { $0.date < $1.date }
        let gallons = e.reduce(0) { $0 + $1.gallons }
        let spent = e.reduce(0) { $0 + $1.totalCost }
        var mpgs: [Double] = []
        var lastFull: FuelEntry?
        var galSince = 0.0
        var totalMiles = 0.0, totalGal = 0.0
        for f in e {
            guard let start = lastFull else {
                if f.fullTank { lastFull = f; galSince = 0 }
                continue
            }
            galSince += f.gallons
            if f.fullTank {
                let miles: Double
                if let a = start.odometer, let b = f.odometer, b > a { miles = b - a }
                else { miles = milesBetween(start.date, f.date) }
                if miles > 0, galSince > 0 {
                    let m = miles / galSince
                    if m > 3, m < 150 { mpgs.append(m); totalMiles += miles; totalGal += galSince }
                }
                lastFull = f; galSince = 0
            }
        }
        let avg = totalGal > 0 ? totalMiles / totalGal : nil
        let price = gallons > 0 ? spent / gallons : 0
        let month = e.filter { calendar.isDate($0.date, equalTo: now, toGranularity: .month) }.reduce(0) { $0 + $1.totalCost }
        return FuelStats(fills: e.count, gallons: gallons, spent: spent, avgPrice: price, mpgHistory: mpgs,
                         avgMPG: avg, lastMPG: mpgs.last, costPerMile: avg.map { price / $0 }, thisMonth: month)
    }
}

@MainActor
@Observable
final class FuelStore: RecordStore {
    static let shared = FuelStore()
    private(set) var records: [FuelEntry]
    @ObservationIgnored private let file: LocalRecordFile<FuelEntry>

    init(filename: String? = "fuel.json") {
        file = LocalRecordFile(filename: filename)
        records = file.load()
    }

    func upsert(_ r: FuelEntry) { records = LocalRecordFile.upserting(r, into: records); file.save(records) }
    func delete(id: UUID) { records.removeAll { $0.id == id }; file.save(records) }
    func entries(for v: UUID) -> [FuelEntry] { records.filter { $0.vehicleID == v }.sorted { $0.date > $1.date } }

    func stats(for v: UUID, history: HistoryStore) -> FuelStats {
        FuelStats.compute(entries(for: v)) { a, b in
            history.trips.filter { $0.vehicleID == v && $0.start > a && $0.start <= b }.reduce(0) { $0 + $1.miles }
        }
    }

    func monthSpend(now: Date = Date()) -> Double {
        records.filter { Calendar.current.isDate($0.date, equalTo: now, toGranularity: .month) }.reduce(0) { $0 + $1.totalCost }
    }
}

/// Garage > a car > Fuel and costs.
struct FuelLogView: View {
    let vehicle: Vehicle
    var store: FuelStore = .shared
    var history: HistoryStore = .shared
    @State private var editing: FuelEntry?

    private var stats: FuelStats { store.stats(for: vehicle.id, history: history) }

    var body: some View {
        List {
            Section {
                HStack {
                    tile(stats.avgMPG.map { String(format: "%.1f", $0) } ?? "--", "avg MPG")
                    tile(stats.costPerMile.map { String(format: "$%.2f", $0) } ?? "--", "fuel per mile")
                    tile(String(format: "$%.0f", stats.thisMonth), "this month")
                }
                if stats.mpgHistory.count >= 2 {
                    Chart(Array(stats.mpgHistory.enumerated()), id: \.offset) { i, m in
                        LineMark(x: .value("Fill", i + 1), y: .value("MPG", m))
                        PointMark(x: .value("Fill", i + 1), y: .value("MPG", m))
                    }
                    .foregroundStyle(Theme.accent)
                    .frame(height: 120)
                    .chartXAxis(.hidden)
                }
                Text(String(format: "%d fills · %.1f gal · $%.0f total · $%.2f/gal avg", stats.fills, stats.gallons, stats.spent, stats.avgPrice))
                    .font(.caption).foregroundStyle(.secondary)
            } footer: {
                Text("MPG needs two full-tank fills. Add the odometer for the best numbers; without it we use the drives SpeedWatch recorded for this car.")
            }
            Section("Fill-ups") {
                ForEach(store.entries(for: vehicle.id)) { f in
                    Button { editing = f } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(f.date.formatted(date: .abbreviated, time: .omitted))
                                Text([f.station, f.fullTank ? "full" : "partial", f.odometer.map { String(format: "%.0f mi", $0) } ?? ""].filter { !$0.isEmpty }.joined(separator: " · "))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            VStack(alignment: .trailing) {
                                Text(String(format: "$%.2f", f.totalCost)).font(Theme.instrument(15))
                                Text(String(format: "%.2f gal · $%.2f", f.gallons, f.pricePerGallon)).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .foregroundStyle(.primary)
                }
                .onDelete { idx in
                    let list = store.entries(for: vehicle.id)
                    for i in idx { store.delete(id: list[i].id) }
                }
            }
        }
        .appBackground()
        .navigationTitle("Fuel · \(vehicle.title)")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button { editing = FuelEntry(vehicleID: vehicle.id, gallons: 0, totalCost: 0) } label: { Label("Add fill-up", systemImage: "plus") }
                .accessibilityIdentifier("addFuel")
        }
        .sheet(item: $editing) { e in FuelEditor(entry: e, store: store) }
    }

    private func tile(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(Theme.instrument(20, weight: .bold))
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}

struct FuelEditor: View {
    @State var entry: FuelEntry
    var store: FuelStore
    @Environment(\.dismiss) private var dismiss
    @State private var odo = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("Date", selection: $entry.date, displayedComponents: [.date, .hourAndMinute])
                    LabeledContent("Gallons") {
                        TextField("0.000", value: $entry.gallons, format: .number.precision(.fractionLength(0...3)))
                            .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                    }
                    LabeledContent("Total $") {
                        TextField("0.00", value: $entry.totalCost, format: .number.precision(.fractionLength(0...2)))
                            .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                    }
                    if entry.gallons > 0, entry.totalCost > 0 {
                        LabeledContent("Price", value: String(format: "$%.3f / gal", entry.pricePerGallon))
                    }
                    Toggle("Filled to full", isOn: $entry.fullTank)
                }
                Section {
                    LabeledContent("Odometer") {
                        TextField("optional", text: $odo).keyboardType(.numberPad).multilineTextAlignment(.trailing)
                    }
                    TextField("Station (optional)", text: $entry.station)
                }
                if store.records.contains(where: { $0.id == entry.id }) {
                    Button("Delete fill-up", role: .destructive) { store.delete(id: entry.id); dismiss() }
                }
            }
            .navigationTitle("Fill-up")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        entry.odometer = Double(odo.filter { $0.isNumber || $0 == "." })
                        store.upsert(entry); dismiss()
                    }
                    .disabled(entry.gallons <= 0 || entry.totalCost <= 0)
                }
            }
            .onAppear { odo = entry.odometer.map { String(format: "%.0f", $0) } ?? "" }
        }
    }
}
