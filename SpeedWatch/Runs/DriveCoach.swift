import CoreLocation
import Foundation
import Observation

/// The cornering coach's notes for one mountain road or backroad on an
/// ordinary recorded drive (not a run). A drive can have several.
struct CoachedRoad: SyncedRecord, Hashable {
    var id = UUID()
    var createdAt = Date()
    var updatedAt = Date()
    var syncState: SyncState = .localOnly
    /// The drive in history this belongs to; deleted with it.
    var tripID: UUID
    /// Road name; nil until it could be looked up (no signal).
    var road: String?
    var start: Date
    var miles: Double
    var notes: [CornerCoachNote]

    var title: String { road ?? "Backroad" }
}

/// Collects a drive's GPS fixes and grades its winding parts when it ends.
struct DriveCoach {
    /// About 300 miles at one fix every 10 m; later fixes are ignored.
    static let maxFixes = 50_000
    /// Fewer graded corners than this isn't worth a report.
    static let minNotes = 4

    private(set) var fixes: [BackroadFinder.Fix] = []

    mutating func add(_ l: CLLocation) {
        guard l.speed >= 0, l.horizontalAccuracy >= 0, l.horizontalAccuracy < 30, fixes.count < Self.maxFixes else { return }
        fixes.append(.init(lat: l.coordinate.latitude, lng: l.coordinate.longitude, speed: l.speed,
                           course: l.course, time: l.timestamp.timeIntervalSinceReferenceDate))
    }

    static func grade(_ fixes: [BackroadFinder.Fix], tripID: UUID) -> [CoachedRoad] {
        BackroadFinder.stretches(in: fixes).compactMap { s in
            let notes = CornerCoach.analyze(s.cues, trace: s.trace)
            guard notes.count >= minNotes else { return nil }
            return CoachedRoad(tripID: tripID, start: Date(timeIntervalSinceReferenceDate: s.startTime),
                               miles: s.lengthM / 1609.344, notes: notes)
        }
    }
}

/// Coached backroads, stored on the phone.
@MainActor
@Observable
final class CoachedRoadStore: RecordStore {
    static let shared = CoachedRoadStore()
    /// Each keeps a speed trace per corner, so only the newest are kept.
    static let keep = 60

    private(set) var records: [CoachedRoad]
    @ObservationIgnored private let file: LocalRecordFile<CoachedRoad>
    @ObservationIgnored private var naming = false

    init(filename: String? = "coached-roads.json") {
        file = LocalRecordFile(filename: filename)
        records = file.load().sorted { $0.start > $1.start }
    }

    func upsert(_ record: CoachedRoad) {
        records = Array(LocalRecordFile.upserting(record, into: records).sorted { $0.start > $1.start }.prefix(Self.keep))
        file.save(records)
    }

    func delete(id: UUID) {
        records.removeAll { $0.id == id }
        file.save(records)
    }

    func delete(trips: Set<UUID>) {
        guard records.contains(where: { trips.contains($0.tripID) }) else { return }
        records.removeAll { trips.contains($0.tripID) }
        file.save(records)
    }

    /// The coached roads of one drive, in the order they were driven.
    func roads(trip: UUID) -> [CoachedRoad] {
        records.filter { $0.tripID == trip }.sorted { $0.start < $1.start }
    }

    /// A drive ended: grade its backroads and find out which roads they were.
    func driveEnded(_ coach: DriveCoach, tripID: UUID) {
        let fixes = coach.fixes
        Task {
            let graded = await Task.detached(priority: .utility) { DriveCoach.grade(fixes, tripID: tripID) }.value
            for r in graded {
                upsert(r)
                print("SpeedWatch DRIVE COACH \(r.notes.count) corners, \(CornerCoach.cleanPercent(r.notes))% clean"); fflush(stdout)
            }
            if !graded.isEmpty { await nameMissing() }
        }
    }

    /// Names roads that don't have one yet. Safe to call again once there's signal.
    func nameMissing() async {
        guard !naming else { return }
        naming = true
        defer { naming = false }
        for r in records where r.road == nil {
            guard let name = await RoadNamer.name(for: r.notes.map { .init(latitude: $0.lat, longitude: $0.lng) }) else { continue }
            // Read it again: it may have been deleted during the lookup.
            guard var current = records.first(where: { $0.id == r.id }) else { continue }
            current.road = name
            upsert(current)
            print("SpeedWatch DRIVE COACH road \(name)"); fflush(stdout)
        }
    }
}

/// Which road is this? The app's own measured roads first (works with no
/// signal), then Apple Maps for every other road.
@MainActor
enum RoadNamer {
    /// Corners this close (m) to a measured road's line are on it.
    static let onRoadM = 40.0

    static func name(for corners: [CLLocationCoordinate2D]) async -> String? {
        guard !corners.isEmpty else { return nil }
        if let own = known(corners, in: catalog()) { return own }
        // First, middle and last corner: a stretch can cover more than one road.
        let geocoder = CLGeocoder()
        var names: [String] = []
        for i in [0, corners.count / 2, corners.count - 1] {
            let l = CLLocation(latitude: corners[i].latitude, longitude: corners[i].longitude)
            if let n = try? await geocoder.reverseGeocodeLocation(l).first?.thoroughfare { names.append(n) }
        }
        return joined(names)
    }

    static func joined(_ names: [String]) -> String? {
        var out: [String] = []
        for n in names where !n.isEmpty && !out.contains(n) { out.append(n) }
        return out.isEmpty ? nil : out.joined(separator: " → ")
    }

    private static func catalog() -> [(name: String, line: [CLLocationCoordinate2D])] {
        var out: [(name: String, line: [CLLocationCoordinate2D])] = []
        for r in RoadStore.shared.roads { if let g = r.geometry { out.append((name: r.name, line: g.coordinates)) } }
        for r in LocalRoads.milpitas.roads { out.append((name: r.name, line: LocalRoads.milpitas.line(r))) }
        for r in BayAreaRoads.shared.roads { out.append((name: r.name, line: BayAreaRoads.shared.line(r))) }
        return out
    }

    /// The measured road most of these corners are on (at least 7 in 10).
    static func known(_ corners: [CLLocationCoordinate2D], in roads: [(name: String, line: [CLLocationCoordinate2D])]) -> String? {
        let stride = max(1, corners.count / 10)
        let sample = corners.indices.filter { $0 % stride == 0 }.map { corners[$0] }
        var best: (name: String, share: Double)?
        for r in roads where r.line.count > 1 {
            let on = sample.filter { HazardStore.distance(from: $0, to: r.line) <= onRoadM }.count
            let share = Double(on) / Double(sample.count)
            if share >= 0.7, share > (best?.share ?? 0) { best = (r.name, share) }
        }
        return best?.name
    }
}

/// One thing the coach can show: a run, or a backroad on an ordinary drive.
struct CoachSession: Identifiable {
    var id: UUID
    var name: String
    var start: Date
    var notes: [CornerCoachNote]

    /// Runs and backroads together, newest first.
    static func all(runs: [RunRecord], roads: [CoachedRoad]) -> [CoachSession] {
        let a = runs.compactMap { r in
            (r.coaching ?? []).isEmpty ? nil : CoachSession(id: r.id, name: r.routeName, start: r.start, notes: r.coaching ?? [])
        }
        let b = roads.map { CoachSession(id: $0.id, name: $0.title, start: $0.start, notes: $0.notes) }
        return (a + b).sorted { $0.start > $1.start }
    }
}
