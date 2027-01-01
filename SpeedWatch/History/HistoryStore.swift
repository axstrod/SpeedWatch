import CoreLocation
import Foundation
import Observation

/// Saved trips and odometer readings, kept in a JSON file on the phone.
@MainActor
@Observable
final class HistoryStore {
    static let shared = HistoryStore()

    private(set) var trips: [TripRecord] = []
    private(set) var odometer: [OdometerReading] = []
    private(set) var vehicles: [Vehicle] = []
    /// Car new trips are assigned to.
    private(set) var defaultVehicleID: UUID?

    func setDefaultVehicle(_ id: UUID?) {
        defaultVehicleID = id
        UserDefaults.standard.set(id?.uuidString, forKey: "defaultVehicleID")
    }

    @ObservationIgnored private let url: URL?
    @ObservationIgnored private let geocoder = CLGeocoder()

    private struct File: Codable {
        var trips: [TripRecord]; var odometer: [OdometerReading]; var vehicles: [Vehicle]?
    }

    /// `url: nil` keeps everything in memory (previews, tests).
    init(url: URL? = HistoryStore.defaultURL) {
        self.url = url
        defaultVehicleID = UserDefaults.standard.string(forKey: "defaultVehicleID").flatMap { UUID(uuidString: $0) }
        guard let url, let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder.history.decode(File.self, from: data) else { return }
        trips = file.trips.sorted { $0.start > $1.start }
        odometer = file.odometer.sorted { $0.date > $1.date }
        vehicles = file.vehicles ?? []
    }

    nonisolated static var defaultURL: URL? {
        try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                     appropriateFor: nil, create: true)
            .appendingPathComponent("history.json")
    }

    // MARK: Trips

    func add(_ trip: TripRecord) {
        var trip = trip
        if trip.vehicleID == nil, vehicles.contains(where: { $0.id == defaultVehicleID }) {
            trip.vehicleID = defaultVehicleID
        }
        // One drive split by a long stop in traffic: join it back up.
        if let prev = trips.first, let joined = TripStitch.merge(prev, trip) {
            trips[0] = joined
            trip = joined
            print(String(format: "SpeedWatch HISTORY joined trip with the previous one, %.1f mi", joined.miles)); fflush(stdout)
        } else {
            trips.insert(trip, at: 0)
        }
        save()
        print(String(format: "SpeedWatch HISTORY saved trip %.1f mi", trip.miles)); fflush(stdout)
        Task {
            await fillAddresses(for: trip.id)
            await repairGaps(for: trip.id)
            if url != nil { await DriveWeatherService.shared.update(trip.id, in: self) }
        }
    }

    /// Straight lines where GPS dropped out become the road route.
    private func repairGaps(for id: UUID) async {
        guard let t = trip(id: id), !RouteRepair.gaps(in: t.path).isEmpty,
              let fixed = await RouteRepair.repaired(t), var current = trip(id: id) else { return }
        current.path = fixed.path
        current.miles = fixed.miles
        current.repairedGaps = fixed.repairedGaps
        update(current)
        print("SpeedWatch HISTORY repaired \(fixed.repairedGaps ?? 0) GPS gaps"); fflush(stdout)
    }

    func update(_ trip: TripRecord) {
        guard let i = trips.firstIndex(where: { $0.id == trip.id }) else { return }
        var trip = trip
        trip.updatedAt = Date()
        trips[i] = trip
        save()
    }

    func delete(_ ids: Set<UUID>) {
        trips.removeAll { ids.contains($0.id) }
        save()
        if url != nil { RecapReminder.refresh(trips: trips, driving: AppModel.shared.trip.isActive) }
    }

    #if DEBUG
    func setDemo(_ t: [TripRecord]) { trips = t }
    #endif

    func trip(id: UUID) -> TripRecord? { trips.first { $0.id == id } }

    // MARK: Garage

    func saveVehicle(_ v: Vehicle) {
        var v = v
        v.updatedAt = Date()
        if let i = vehicles.firstIndex(where: { $0.id == v.id }) { vehicles[i] = v } else { vehicles.append(v) }
        if defaultVehicleID == nil || vehicles.count == 1 { setDefaultVehicle(v.id) }
        save()
    }

    func deleteVehicle(_ id: UUID) {
        vehicles.removeAll { $0.id == id }
        CarLink.shared.unpair(id)
        VehiclePhotos.delete(id)
        CarModels.delete(id)
        for i in trips.indices where trips[i].vehicleID == id { trips[i].vehicleID = nil }
        if defaultVehicleID == id { setDefaultVehicle(vehicles.first?.id) }
        save()
    }

    func vehicle(id: UUID?) -> Vehicle? { id.flatMap { i in vehicles.first { $0.id == i } } }

    // MARK: Odometer

    func addOdometer(_ r: OdometerReading) {
        odometer.append(r)
        odometer.sort { $0.date > $1.date }
        save()
    }

    func deleteOdometer(_ ids: Set<UUID>) {
        odometer.removeAll { ids.contains($0.id) }
        save()
    }

    // MARK: Summaries

    func years() -> [Int] {
        let cal = Calendar.current
        let ys = Set(trips.map { cal.component(.year, from: $0.start) } + [cal.component(.year, from: .now)])
        return ys.sorted(by: >)
    }

    func totals(year: Int) -> (miles: Double, business: Double, deduction: Double, count: Int) {
        let cal = Calendar.current
        let inYear = trips.filter { cal.component(.year, from: $0.start) == year }
        let business = inYear.filter(\.isBusiness).reduce(0) { $0 + $1.miles }
        let deductible = inYear.filter(\.isDeductible).reduce(0) { $0 + $1.miles }
        return (inYear.reduce(0) { $0 + $1.miles }, business,
                deductible * MileageRate.rate(for: year), inYear.count)
    }

    /// Writes the CSV to a temporary file for the share sheet.
    func exportFile(year: Int, businessOnly: Bool) -> URL? {
        let text = MileageLog.csv(trips: trips, odometer: odometer, year: year, businessOnly: businessOnly)
        let name = businessOnly ? "CurveCrew-mileage-log-\(year).csv" : "CurveCrew-trips-\(year).csv"
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        do { try text.write(to: file, atomically: true, encoding: .utf8); return file } catch { return nil }
    }

    // MARK: Private

    private func save() {
        guard let url else { return }
        crashCount("drives saved")
        do {
            let data = try JSONEncoder.history.encode(File(trips: trips, odometer: odometer, vehicles: vehicles))
            try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            print("SpeedWatch HISTORY save failed: \(error)"); fflush(stdout)
        }
    }

    private func fillAddresses(for id: UUID) async {
        guard let old = trip(id: id) else { return }
        let from = await address(old.startLat, old.startLng)
        let to = await address(old.endLat, old.endLng)
        guard var t = trip(id: id) else { return }      // it may have changed meanwhile
        t.startAddress = from
        t.endAddress = to
        if t.startAddress != nil || t.endAddress != nil { update(t) }
    }

    private func address(_ lat: Double, _ lng: Double) async -> String? {
        guard let p = try? await geocoder.reverseGeocodeLocation(CLLocation(latitude: lat, longitude: lng)).first
        else { return nil }
        let street = [p.subThoroughfare, p.thoroughfare].compactMap { $0 }.joined(separator: " ")
        let parts = [street.isEmpty ? p.name : street, p.locality].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
}

extension JSONEncoder {
    static var history: JSONEncoder { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; return e }
}
extension JSONDecoder {
    static var history: JSONDecoder { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }
}
