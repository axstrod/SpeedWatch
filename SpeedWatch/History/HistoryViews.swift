import MapKit
import SwiftUI

/// Drive history: every trip, business mileage totals and export.
struct HistoryScreen: View {
    @Bindable var history: HistoryStore
    @Environment(\.dismiss) private var dismiss
    @State private var year = Calendar.current.component(.year, from: .now)

    private var tripsInYear: [TripRecord] {
        history.trips.filter { Calendar.current.component(.year, from: $0.start) == year }
    }

    private var byMonth: [(month: Date, trips: [TripRecord])] {
        let cal = Calendar.current
        let groups = Dictionary(grouping: tripsInYear) {
            cal.date(from: cal.dateComponents([.year, .month], from: $0.start))!
        }
        return groups.keys.sorted(by: >).map { ($0, groups[$0]!.sorted { $0.start > $1.start }) }
    }

    var body: some View {
        NavigationStack {
            List {
                summary
                exportSection
                Section {
                    NavigationLink {
                        OdometerView(history: history)
                    } label: {
                        Label("Odometer readings", systemImage: "gauge.with.dots.needle.33percent")
                    }
                } footer: {
                    Text("For a tax mileage log, record your odometer at the start and end of each year.")
                }
                if tripsInYear.isEmpty {
                    Section {
                        ContentUnavailableView("No trips yet", systemImage: "car",
                            description: Text("Tap Start on the map before you drive. Each trip is saved here when you tap Stop."))
                    }
                } else {
                    ForEach(byMonth, id: \.month) { group in
                        Section(group.month.formatted(.dateTime.month(.wide).year())) {
                            ForEach(group.trips) { t in
                                NavigationLink(value: t.id) { TripRow(trip: t) }
                            }
                            .onDelete { idx in history.delete(Set(idx.map { group.trips[$0].id })) }
                        }
                    }
                }
            }
            .appBackground()
            .navigationTitle("Drive history")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: UUID.self) { id in TripDetailView(history: history, id: id) }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Picker("Year", selection: $year) {
                            ForEach(history.years(), id: \.self) { Text(String($0)).tag($0) }
                        }
                    } label: {
                        Label(String(year), systemImage: "calendar")
                    }
                    .accessibilityLabel("Year, \(year)")
                }
            }
        }
    }

    private var summary: some View {
        let t = history.totals(year: year)
        return Section {
            LabeledContent("Trips", value: "\(t.count)")
            LabeledContent("Total miles", value: String(format: "%.1f", t.miles))
            LabeledContent("Business miles", value: String(format: "%.1f", t.business))
            LabeledContent("Estimated deduction", value: t.deduction.formatted(.currency(code: "USD")))
        } header: {
            Text(String(year))
        } footer: {
            Text("Deduction covers business trips by car at the IRS standard rate of \(String(format: "%g", MileageRate.rate(for: year) * 100))¢ per business mile. Check with a tax professional before you file.")
        }
    }

    @ViewBuilder
    private var exportSection: some View {
        Section("Export") {
            if let url = history.exportFile(year: year, businessOnly: true) {
                ShareLink(item: url) {
                    Label("Business mileage log (\(String(year)))", systemImage: "doc.text")
                }
            }
            if let url = history.exportFile(year: year, businessOnly: false) {
                ShareLink(item: url) {
                    Label("All trips (\(String(year)))", systemImage: "tablecells")
                }
            }
        }
    }
}

struct TripRow: View {
    let trip: TripRecord
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(trip.start.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute()))
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if let r = SpeedRating.of(trip) { SpeedRatingPill(rating: r) }
                Text(String(format: "%.1f mi", trip.miles)).font(.subheadline.monospacedDigit())
            }
            Label("\(trip.startLabel) → \(trip.endLabel)", systemImage: trip.kind.icon)
                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            DriveWeatherLabel(weather: trip.weather)
            if trip.isBusiness {
                Label(trip.purpose.isEmpty ? "Business" : trip.purpose, systemImage: "briefcase.fill")
                    .font(.caption2).foregroundStyle(.blue).lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct TripDetailView: View {
    let history: HistoryStore
    let id: UUID
    @State private var trip: TripRecord?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            if let t = trip {
                Section {
                    TripMap(trip: t).frame(height: 220).listRowInsets(EdgeInsets())
                    if let n = t.repairedGaps, n > 0 {
                        Label("GPS dropped out \(n == 1 ? "once" : "\(n) times"); those parts follow the road.", systemImage: "wand.and.stars")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                DriveReplaySection(trip: t)
                PostDriveSection(trip: t)
                DriveWeatherSection(trip: t, history: history)
                SpeedRatingCard(trip: t)
                DriveSmoothnessCard(trip: t)
                DrivingDetailSections(trip: t) { e in
                    history.removeEvent(e, from: id)
                    trip = history.trip(id: id)
                }
                Section {
                    LabeledContent("Date", value: t.start.formatted(date: .abbreviated, time: .omitted))
                    LabeledContent("Time", value: "\(t.start.formatted(date: .omitted, time: .shortened)) – \(t.end.formatted(date: .omitted, time: .shortened))")
                    LabeledContent("From", value: t.startLabel)
                    LabeledContent("To", value: t.endLabel)
                    LabeledContent("Distance", value: String(format: "%.1f mi", t.miles))
                    LabeledContent("Duration", value: formatDuration(t.duration))
                }
                Section("Tax log") {
                    Toggle("Business trip", isOn: binding(\.isBusiness))
                    TextField("Business purpose (e.g. client meeting)", text: binding(\.purpose), axis: .vertical)
                        .disabled(!t.isBusiness)
                    if t.isBusiness && !t.kind.standardMileageRate {
                        Text("The IRS standard mileage rate only covers cars, vans and pickups. For a \(t.kind.title.lowercased()), ask a tax professional about deducting actual costs.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if t.isDeductible {
                        LabeledContent("Deduction",
                                       value: (t.miles * MileageRate.rate(for: Calendar.current.component(.year, from: t.start)))
                                           .formatted(.currency(code: "USD")))
                    }
                }
                if !history.vehicles.isEmpty {
                    Section {
                        Picker("Vehicle", selection: vehicleBinding) {
                            Text("None").tag(UUID?.none)
                            ForEach(history.vehicles) { v in Text(v.title).tag(Optional(v.id)) }
                        }
                    }
                }
                Section("Trip") {
                    LabeledContent("Vehicle", value: t.kind.title)
                    LabeledContent("Top speed", value: String(format: "%.0f mph", t.maxSpeedMph))
                    if t.kind.roadAlerts {
                        LabeledContent("Speed cameras passed", value: "\(t.cameraPasses)")
                        LabeledContent("Over-limit warnings", value: "\(t.overLimitAlerts)")
                    }
                }
                Section {
                    Button("Delete trip", role: .destructive) {
                        history.delete([t.id]); dismiss()
                    }
                } footer: {
                    Text("Train, bus or someone else driving? Delete it here. To stop that happening, pair your car's Bluetooth in Garage and turn on \"Only when my car is connected\".")
                }
            }
        }
        .appBackground()
        .navigationTitle("Trip")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { trip = history.trip(id: id) }
        // Weather can arrive while this is open; an edit here must not wipe it.
        .onChange(of: history.trip(id: id)?.weather) { _, w in trip?.weather = w }
    }

    private var vehicleBinding: Binding<UUID?> {
        Binding(get: { trip?.vehicleID },
                set: { id in
                    trip?.vehicleID = id
                    if let v = history.vehicle(id: id) { trip?.kindRaw = v.kind }
                    if let trip { history.update(trip) }
                })
    }

    private func binding<V>(_ key: WritableKeyPath<TripRecord, V>) -> Binding<V> {
        Binding(get: { trip![keyPath: key] },
                set: { trip![keyPath: key] = $0; history.update(trip!) })
    }
}

struct TripMap: View {
    let trip: TripRecord
    private var coords: [CLLocationCoordinate2D] {
        trip.path.map { .init(latitude: $0[0], longitude: $0[1]) }
    }
    var body: some View {
        Map(initialPosition: .automatic, interactionModes: []) {
            if coords.count >= 2 {
                MapPolyline(coordinates: coords).stroke(NavColor.route, lineWidth: 4)
            }
            DriveMomentMarks(detail: trip.detail)
            if let a = coords.first { Marker("Start", systemImage: "circle.fill", coordinate: a).tint(.green) }
            if let b = coords.last { Marker("End", systemImage: "flag.checkered", coordinate: b).tint(.red) }
        }
        .accessibilityLabel("Map of the trip route")
    }
}

struct OdometerView: View {
    let history: HistoryStore
    @State private var date = Date()
    @State private var milesText = ""
    @State private var note = ""

    var body: some View {
        Form {
            Section("Add reading") {
                DatePicker("Date", selection: $date, displayedComponents: .date)
                TextField("Odometer miles", text: $milesText).keyboardType(.numberPad)
                TextField("Note (e.g. start of year)", text: $note)
                Button("Save reading") {
                    guard let m = Double(milesText.filter { $0.isNumber || $0 == "." }) else { return }
                    history.addOdometer(.init(date: date, miles: m, note: note))
                    milesText = ""; note = ""
                }
                .disabled(Double(milesText.filter { $0.isNumber || $0 == "." }) == nil)
            }
            Section("Readings") {
                if history.odometer.isEmpty {
                    Text("No readings yet").foregroundStyle(.secondary)
                }
                ForEach(history.odometer) { r in
                    LabeledContent {
                        Text(r.miles.formatted(.number.precision(.fractionLength(0))) + " mi")
                    } label: {
                        VStack(alignment: .leading) {
                            Text(r.date.formatted(date: .abbreviated, time: .omitted))
                            if !r.note.isEmpty { Text(r.note).font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                }
                .onDelete { idx in history.deleteOdometer(Set(idx.map { history.odometer[$0].id })) }
            }
        }
        .appBackground()
        .navigationTitle("Odometer")
        .navigationBarTitleDisplayMode(.inline)
    }
}
