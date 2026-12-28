import CoreLocation
import MapKit
import Observation
import PhotosUI
import SwiftUI
import UserNotifications

/// Street sweeping from the sign: which weekday, which weeks of the month, and the hours.
struct SweepRule: Codable, Hashable {
    /// Calendar weekday, 1 Sunday … 7 Saturday.
    var weekday: Int = 3
    /// Weeks of the month (1–5). Empty means every week.
    var weeks: [Int] = [1, 3]
    var startMinutes: Int = 8 * 60
    var endMinutes: Int = 10 * 60

    /// "1st & 3rd Tuesday, 8:00–10:00 AM".
    func describe(calendar: Calendar = .current) -> String {
        let ord = ["1st", "2nd", "3rd", "4th", "5th"]
        let w = weeks.isEmpty ? "Every" : weeks.sorted().map { ord[max(0, min(4, $0 - 1))] }.joined(separator: " & ")
        return "\(w) \(calendar.weekdaySymbols[weekday - 1]), \(Self.clock(startMinutes))–\(Self.clock(endMinutes))"
    }

    static func clock(_ m: Int) -> String {
        let h = (m / 60) % 24, mm = m % 60
        let h12 = h % 12 == 0 ? 12 : h % 12
        return mm == 0 ? "\(h12) \(h < 12 ? "AM" : "PM")" : String(format: "%d:%02d %@", h12, mm, h < 12 ? "AM" : "PM")
    }

    /// The next sweeping window that hasn't ended yet.
    func next(after now: Date, calendar: Calendar = .current) -> DateInterval? {
        let today = calendar.startOfDay(for: now)
        for i in 0..<62 {
            guard let day = calendar.date(byAdding: .day, value: i, to: today),
                  calendar.component(.weekday, from: day) == weekday else { continue }
            let week = (calendar.component(.day, from: day) - 1) / 7 + 1
            guard weeks.isEmpty || weeks.contains(week) else { continue }
            let s = day.addingTimeInterval(TimeInterval(startMinutes * 60))
            let e = day.addingTimeInterval(TimeInterval(max(endMinutes, startMinutes + 15) * 60))
            if e > now { return DateInterval(start: s, end: e) }
        }
        return nil
    }
}

/// Where the car is.
struct ParkedCar: Codable, Hashable {
    var lat: Double
    var lng: Double
    var parkedAt: Date
    var accuracy: Double?
    var note: String = ""
    var meterEnds: Date?
    var sweep: SweepRule?
    var hasPhoto = false
    var auto = false
    var coordinate: CLLocationCoordinate2D { .init(latitude: lat, longitude: lng) }
}

/// Parking memory: the spot, an optional photo of it (level, pillar number),
/// the meter, and the street-sweeping sign. Local notifications only.
@MainActor
@Observable
final class ParkingStore {
    static let shared = ParkingStore()
    private static let key = "parking.current"
    private static let sweepKey = "parking.lastSweepRule"
    static let autoKey = "parking.autoSave"

    private(set) var car: ParkedCar?
    /// The last sweeping rule you entered (most people park on the same street).
    private(set) var lastSweep: SweepRule?

    init() {
        let d = UserDefaults.standard
        car = d.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(ParkedCar.self, from: $0) }
        lastSweep = d.data(forKey: Self.sweepKey).flatMap { try? JSONDecoder().decode(SweepRule.self, from: $0) }
    }

    static var photoURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("parking.jpg")
    }

    var photo: UIImage? {
        guard car?.hasPhoto == true, let data = try? Data(contentsOf: Self.photoURL) else { return nil }
        return UIImage(data: data)
    }

    func park(at loc: CLLocation, auto: Bool = false) {
        car = ParkedCar(lat: loc.coordinate.latitude, lng: loc.coordinate.longitude, parkedAt: Date(),
                        accuracy: loc.horizontalAccuracy, auto: auto)
        try? FileManager.default.removeItem(at: Self.photoURL)
        save()
        print("SpeedWatch PARKING saved auto=\(auto)"); fflush(stdout)
    }

    /// Called when a drive ends: remembers where you stopped (if switched on).
    func tripEnded(at loc: CLLocation?) {
        guard UserDefaults.standard.object(forKey: Self.autoKey) as? Bool ?? true,
              let loc, loc.horizontalAccuracy >= 0, loc.horizontalAccuracy < 100 else { return }
        park(at: loc, auto: true)
    }

    func setNote(_ s: String) { car?.note = String(s.prefix(200)); save() }

    func setPhoto(_ img: UIImage?) {
        if let img, let data = PhotoPrep.resize(img).jpegData(compressionQuality: 0.7) {
            try? data.write(to: Self.photoURL, options: .completeFileProtection)
            car?.hasPhoto = true
        } else {
            try? FileManager.default.removeItem(at: Self.photoURL)
            car?.hasPhoto = false
        }
        save()
    }

    func setMeter(minutes: Int?) {
        car?.meterEnds = minutes.map { Date().addingTimeInterval(TimeInterval($0 * 60)) }
        save()
        Task { await schedule() }
    }

    func addMeter(minutes: Int) {
        guard let c = car else { return }
        car?.meterEnds = max(c.meterEnds ?? Date(), Date()).addingTimeInterval(TimeInterval(minutes * 60))
        save()
        Task { await schedule() }
    }

    func setSweep(_ r: SweepRule?) {
        car?.sweep = r
        if let r {
            lastSweep = r
            if let d = try? JSONEncoder().encode(r) { UserDefaults.standard.set(d, forKey: Self.sweepKey) }
        }
        save()
        Task { await schedule() }
    }

    func clear() {
        car = nil
        try? FileManager.default.removeItem(at: Self.photoURL)
        save()
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: Self.noteIDs)
    }

    private func save() {
        let d = UserDefaults.standard
        if let car, let data = try? JSONEncoder().encode(car) { d.set(data, forKey: Self.key) } else { d.removeObject(forKey: Self.key) }
    }

    // MARK: Reminders

    static let noteIDs = ["park.meter.10", "park.meter.0", "park.sweep.eve", "park.sweep.1h"]

    /// The reminders for the current spot: meter 10 minutes before and at
    /// expiry; sweeping the evening before (8 PM) and an hour before.
    nonisolated static func reminders(for car: ParkedCar, now: Date, calendar: Calendar = .current) -> [(id: String, at: Date, title: String, body: String)] {
        var out: [(String, Date, String, String)] = []
        if let m = car.meterEnds {
            out.append(("park.meter.10", m.addingTimeInterval(-600), "Meter: 10 minutes left",
                        "Your meter runs out at \(m.formatted(date: .omitted, time: .shortened))."))
            out.append(("park.meter.0", m, "Meter expired", "Time to move the car or add time."))
        }
        if let s = car.sweep, let w = s.next(after: now, calendar: calendar) {
            let eve = calendar.date(bySettingHour: 20, minute: 0, second: 0,
                                    of: calendar.date(byAdding: .day, value: -1, to: w.start) ?? w.start) ?? w.start
            out.append(("park.sweep.eve", eve, "Street sweeping tomorrow",
                        "\(w.start.formatted(.dateTime.weekday(.wide))) \(SweepRule.clock(s.startMinutes))–\(SweepRule.clock(s.endMinutes)). Move the car tonight or early."))
            out.append(("park.sweep.1h", w.start.addingTimeInterval(-3600), "Street sweeping in 1 hour",
                        "Sweeping starts at \(SweepRule.clock(s.startMinutes)). Tickets are common."))
        }
        return out.filter { $0.1 > now }.map { (id: $0.0, at: $0.1, title: $0.2, body: $0.3) }
    }

    func schedule() async {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: Self.noteIDs)
        guard let car else { return }
        let list = Self.reminders(for: car, now: Date())
        guard !list.isEmpty else { return }
        _ = try? await center.requestAuthorization(options: [.alert, .sound])
        for r in list {
            let content = UNMutableNotificationContent()
            content.title = r.title
            content.body = r.body
            content.sound = .default
            content.interruptionLevel = .timeSensitive
            let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: r.at)
            let req = UNNotificationRequest(identifier: r.id, content: content,
                                            trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: false))
            try? await center.add(req)
        }
    }
}

// MARK: - Views

/// Garage > Parking.
struct ParkingScreen: View {
    var store: ParkingStore = .shared
    @State private var locator = OneShotLocation()
    @State private var locating = false
    @State private var item: PhotosPickerItem?
    @State private var note = ""
    @State private var editingSweep = false
    @State private var now = Date()
    @AppStorage(ParkingStore.autoKey) private var autoSave = true

    var body: some View {
        List {
            if let car = store.car {
                Section {
                    Map(initialPosition: .region(MKCoordinateRegion(center: car.coordinate, latitudinalMeters: 500, longitudinalMeters: 500))) {
                        Annotation("Your car", coordinate: car.coordinate) {
                            Image(systemName: "car.fill")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(.black)
                                .padding(7)
                                .background(Theme.accent, in: Circle())
                                .overlay(Circle().stroke(.white, lineWidth: 2))
                        }
                        UserAnnotation()
                    }
                    .frame(height: 220)
                    .listRowInsets(EdgeInsets())
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Parked \(car.parkedAt.formatted(.relative(presentation: .named)))")
                            .font(.headline)
                        Text(car.parkedAt.formatted(.dateTime.weekday(.wide).hour().minute()) + (car.auto ? " · saved when the drive ended" : ""))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Button { walk(to: car) } label: {
                        Label("Walk back to the car", systemImage: "figure.walk")
                    }
                    .accessibilityIdentifier("parkingWalk")
                }

                Section {
                    meterRow(car)
                    HStack {
                        ForEach([30, 60, 120], id: \.self) { m in
                            Button(m < 60 ? "\(m) min" : "\(m / 60) h") {
                                if car.meterEnds == nil { store.setMeter(minutes: m) } else { store.addMeter(minutes: m) }
                            }
                            .buttonStyle(.bordered)
                        }
                        Spacer()
                        if car.meterEnds != nil {
                            Button("Clear") { store.setMeter(minutes: nil) }.buttonStyle(.borderless).foregroundStyle(.secondary)
                        }
                    }
                } header: {
                    Text("Meter")
                } footer: {
                    Text(car.meterEnds == nil ? "Tap the time you paid for." : "Tap again to add time when you top up.")
                }

                Section {
                    if let s = car.sweep {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(s.describe()).font(.subheadline.weight(.semibold))
                            if let w = s.next(after: now) {
                                Text(w.start <= now ? "Sweeping now, until \(w.end.formatted(date: .omitted, time: .shortened))"
                                     : "Next: \(w.start.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())), \(GoldenHourScreen.duration(w.start.timeIntervalSince(now))) from now")
                                    .font(.caption).foregroundStyle(w.start.timeIntervalSince(now) < 86_400 ? Color.orange : Color.secondary)
                            }
                        }
                        Button("Change") { editingSweep = true }
                        Button("No sweeping here", role: .destructive) { store.setSweep(nil) }
                    } else {
                        Button { editingSweep = true } label: { Label("Add the sweeping sign", systemImage: "signpost.right") }
                            .accessibilityIdentifier("parkingSweep")
                        if let last = store.lastSweep {
                            Button { store.setSweep(last) } label: {
                                Label("Same as last time: \(last.describe())", systemImage: "arrow.uturn.backward")
                            }
                        }
                    }
                } header: {
                    Text("Street sweeping")
                } footer: {
                    Text("Reminders at 8 PM the night before and 1 hour before. Copy the sign on your block: San Jose sweeps most residential streets once a month.")
                }

                Section("Spot details") {
                    TextField("Level, row, pillar, \"by the elevator\"", text: $note)
                        .onSubmit { store.setNote(note) }
                    if let p = store.photo {
                        Image(uiImage: p).resizable().scaledToFit().frame(maxHeight: 220)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                    PhotosPicker(selection: $item, matching: .images) {
                        Label(car.hasPhoto ? "Replace photo" : "Add a photo of the spot", systemImage: "camera")
                    }
                }

                Section {
                    Button("I've moved the car", role: .destructive) { store.clear() }
                    Button("Park here instead") { Task { await parkHere() } }
                }
            } else {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("No car saved").font(.headline)
                        Text("Save where you parked, then set the meter and the sweeping sign so you don't come back to a ticket.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    Button { Task { await parkHere() } } label: {
                        Label(locating ? "Finding you…" : "I parked here", systemImage: "parkingsign.circle.fill")
                            .font(.headline)
                    }
                    .disabled(locating)
                    .accessibilityIdentifier("parkHere")
                }
            }
            Section {
                Toggle("Save the spot when a drive ends", isOn: $autoSave)
            } footer: {
                Text("Stays on this phone. Nothing about where you park is uploaded.")
            }
        }
        .appBackground()
        .navigationTitle("Parking")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $editingSweep) {
            SweepEditor(rule: store.car?.sweep ?? store.lastSweep ?? SweepRule()) { store.setSweep($0) }
        }
        .onChange(of: item) { _, new in
            Task {
                if let data = try? await new?.loadTransferable(type: Data.self), let img = UIImage(data: data) { store.setPhoto(img) }
            }
        }
        .onAppear { note = store.car?.note ?? "" }
        .onDisappear { if store.car != nil, note != store.car?.note { store.setNote(note) } }
        .task {
            while !Task.isCancelled {
                now = Date()
                try? await Task.sleep(for: .seconds(20))
            }
        }
    }

    @ViewBuilder private func meterRow(_ car: ParkedCar) -> some View {
        if let m = car.meterEnds {
            let left = m.timeIntervalSince(now)
            HStack(alignment: .firstTextBaseline) {
                Text(left > 0 ? Self.countdown(left) : "EXPIRED")
                    .font(Theme.instrument(30, weight: .bold))
                    .foregroundStyle(left <= 0 ? Color.red : (left < 600 ? Color.orange : Color.primary))
                Spacer()
                Text("until \(m.formatted(date: .omitted, time: .shortened))").font(.subheadline).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
        } else {
            Text("No meter running").foregroundStyle(.secondary)
        }
    }

    static func countdown(_ s: TimeInterval) -> String {
        let m = Int(s / 60)
        return m >= 60 ? String(format: "%d:%02d", m / 60, m % 60) : "\(max(m, 0)) min"
    }

    private func parkHere() async {
        locating = true
        defer { locating = false }
        if let l = await locator.fix() {
            store.park(at: l)
            note = ""
        }
    }

    private func walk(to car: ParkedCar) {
        let item = MKMapItem(placemark: MKPlacemark(coordinate: car.coordinate))
        item.name = car.note.isEmpty ? "My car" : "My car (\(car.note))"
        item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeWalking])
    }
}

/// Copy the sweeping sign.
struct SweepEditor: View {
    @State var rule: SweepRule
    var done: (SweepRule) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Picker("Day", selection: $rule.weekday) {
                    ForEach(1...7, id: \.self) { Text(Calendar.current.weekdaySymbols[$0 - 1]).tag($0) }
                }
                Section {
                    ForEach(1...5, id: \.self) { w in
                        Toggle(["1st", "2nd", "3rd", "4th", "5th"][w - 1] + " week", isOn: Binding(
                            get: { rule.weeks.contains(w) },
                            set: { on in
                                if on { rule.weeks = Array(Set(rule.weeks + [w])).sorted() } else { rule.weeks.removeAll { $0 == w } }
                            }))
                    }
                } header: {
                    Text("Which weeks")
                } footer: {
                    Text("Leave all off if the sign says every week.")
                }
                Section("Hours") {
                    DatePicker("From", selection: minutes(\.startMinutes), displayedComponents: .hourAndMinute)
                    DatePicker("To", selection: minutes(\.endMinutes), displayedComponents: .hourAndMinute)
                }
                Section { Text(rule.describe()).font(.subheadline.weight(.semibold)) }
            }
            .navigationTitle("Sweeping sign")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { done(rule); dismiss() } }
            }
        }
    }

    private func minutes(_ kp: WritableKeyPath<SweepRule, Int>) -> Binding<Date> {
        Binding(
            get: { Calendar.current.startOfDay(for: Date()).addingTimeInterval(TimeInterval(rule[keyPath: kp] * 60)) },
            set: { d in
                let c = Calendar.current.dateComponents([.hour, .minute], from: d)
                rule[keyPath: kp] = (c.hour ?? 0) * 60 + (c.minute ?? 0)
            })
    }
}

/// Small card for the Garage list.
struct ParkingGarageCard: View {
    var store: ParkingStore = .shared

    var body: some View {
        let _ = crashCount("parking row")
        HStack(spacing: 12) {
            Image(systemName: "parkingsign.circle.fill").font(.title2).foregroundStyle(Theme.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text("Parking").font(.headline)
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var subtitle: String {
        guard let c = store.car else { return "Where you parked, the meter and the sweeping sign." }
        var s = "Parked \(c.parkedAt.formatted(.relative(presentation: .named)))"
        if let m = c.meterEnds { s += m > Date() ? " · meter until \(m.formatted(date: .omitted, time: .shortened))" : " · meter expired" }
        return s
    }
}
