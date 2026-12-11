import CoreLocation
import Foundation
import Observation

// MARK: - Statewide scenic roads (reference data)

/// One curated California driving road from scenic.california.json. Endpoints
/// are approximate (a town or junction); Apple Maps draws the road between them.
struct ScenicRoad: Codable, Identifiable, Hashable, Sendable {
    struct End: Codable, Hashable, Sendable {
        var lat: Double
        var lng: Double
        var label: String
        var coordinate: CLLocationCoordinate2D { .init(latitude: lat, longitude: lng) }
    }
    let id: String
    var name: String
    var highway: String
    var region: String
    var start: End
    var end: End
    var miles: Double
    /// tight, flowing, sweepers, climb, coastal
    var character: String
    /// Closes for snow or in winter.
    var seasonal: Bool
    var note: String

    var characterLabel: String {
        switch character {
        case "tight": return "Tight and technical"
        case "flowing": return "Flowing"
        case "sweepers": return "Fast sweepers"
        case "climb": return "Big climb"
        case "coastal": return "Coastal"
        default: return character.capitalized
        }
    }

    var symbol: String {
        switch character {
        case "tight": return "point.topleft.down.to.point.bottomright.curvepath"
        case "coastal": return "water.waves"
        case "climb": return "mountain.2"
        case "sweepers": return "road.lanes.curved.right"
        default: return "road.lanes.curved.left"
        }
    }
}

enum ScenicCatalog {
    struct File: Codable { var source: String; var asOf: String; var roads: [ScenicRoad] }

    /// The bundled statewide list (loaded once).
    static let all: [ScenicRoad] = load()

    static let regionOrder = ["Bay Area", "North Coast", "Northern California", "Sierra Nevada", "Central Coast", "Southern California"]

    static func load(bundle: Bundle = .main) -> [ScenicRoad] {
        guard let url = bundle.url(forResource: "scenic.california", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode(File.self, from: data) else { return [] }
        return file.roads
    }

    /// The Bay Area roads the app already traces, as scenic entries, so
    /// detours near San Jose use the measured lines.
    @MainActor
    static func localRoads(_ store: RoadStore = .shared) -> [ScenicRoad] {
        store.roads.compactMap { r in
            guard let pts = r.geometry?.coordinates, let s = pts.first, let e = pts.last, pts.count > 1 else { return nil }
            return ScenicRoad(id: r.id, name: r.name, highway: r.seed.ref ?? r.name, region: "Bay Area",
                              start: .init(lat: s.latitude, lng: s.longitude, label: "Start"),
                              end: .init(lat: e.latitude, lng: e.longitude, label: "End"),
                              miles: r.seed.lengthMi, character: "flowing", seasonal: false, note: r.seed.notes)
        }
    }
}

// MARK: - A saved road trip

struct TripStop: Codable, Identifiable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable { case here, place, scenicStart, scenicEnd, gas, food }
    var id = UUID()
    var name: String
    var lat: Double
    var lng: Double
    var kind: Kind = .place
    /// For scenic stops, the road they belong to.
    var roadID: String?

    var coordinate: CLLocationCoordinate2D { .init(latitude: lat, longitude: lng) }

    var symbol: String {
        switch kind {
        case .here: return "location.fill"
        case .place: return "mappin"
        case .scenicStart: return "flag.fill"
        case .scenicEnd: return "flag.checkered"
        case .gas: return "fuelpump.fill"
        case .food: return "fork.knife"
        }
    }

    static func here() -> TripStop { TripStop(name: "My location", lat: 0, lng: 0, kind: .here) }
}

struct TripPlan: SyncedRecord, Hashable {
    var id = UUID()
    var name: String
    var stops: [TripStop]
    /// Index of the leg being driven (0 = first stop to second).
    var currentLeg = 0
    /// Suggest gas about this often, in miles.
    var gasEveryMi: Double = 150
    var createdAt = Date()
    var updatedAt = Date()
    var syncState: SyncState = .localOnly
}

@MainActor
@Observable
final class TripStore: RecordStore {
    static let shared = TripStore()
    private(set) var records: [TripPlan]
    @ObservationIgnored private let file: LocalRecordFile<TripPlan>

    init(filename: String? = "trips.json") {
        file = LocalRecordFile(filename: filename)
        records = file.load()
    }

    func upsert(_ r: TripPlan) {
        var r = r
        r.updatedAt = Date()
        records = LocalRecordFile.upserting(r, into: records)
        file.save(records)
    }
    func delete(id: UUID) { records.removeAll { $0.id == id }; file.save(records) }
    func plan(_ id: UUID) -> TripPlan? { records.first { $0.id == id } }

    /// A new trip from my location, optionally driving one scenic road.
    @discardableResult
    func create(name: String = "Road trip", road: ScenicRoad? = nil) -> TripPlan {
        var stops = [TripStop.here()]
        if let road { stops += TripMath.scenicStops(road, reversed: false) }
        let p = TripPlan(name: road.map { "Drive \($0.name)" } ?? name, stops: stops)
        upsert(p)
        return p
    }
}

// MARK: - Pure trip math (tested)

enum TripMath {
    static let metresPerMile = 1609.344

    /// The two stops that drive a scenic road, in driving order.
    static func scenicStops(_ r: ScenicRoad, reversed: Bool) -> [TripStop] {
        let a = TripStop(name: "\(r.name) · \(r.start.label)", lat: r.start.lat, lng: r.start.lng, kind: .scenicStart, roadID: r.id)
        let b = TripStop(name: "\(r.name) · \(r.end.label)", lat: r.end.lat, lng: r.end.lng, kind: .scenicEnd, roadID: r.id)
        return reversed
            ? [TripStop(id: b.id, name: b.name, lat: b.lat, lng: b.lng, kind: .scenicStart, roadID: r.id),
               TripStop(id: a.id, name: a.name, lat: a.lat, lng: a.lng, kind: .scenicEnd, roadID: r.id)]
            : [a, b]
    }

    /// Straight-line metres between two points.
    static func metres(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        CLLocation(latitude: a.latitude, longitude: a.longitude).distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
    }

    /// Points every `spacing` metres along a line (excluding the very start),
    /// each with its distance along the line.
    static func samples(_ line: [CLLocationCoordinate2D], every spacing: Double, first: Double? = nil) -> [(CLLocationCoordinate2D, Double)] {
        guard line.count > 1, spacing > 0 else { return [] }
        var out: [(CLLocationCoordinate2D, Double)] = []
        var along = 0.0
        var next = max(1, first ?? spacing)
        for i in 1..<line.count {
            let a = line[i - 1], b = line[i]
            let d = metres(a, b)
            while d > 0, along + d >= next {
                let t = (next - along) / d
                out.append((.init(latitude: a.latitude + (b.latitude - a.latitude) * t,
                                  longitude: a.longitude + (b.longitude - a.longitude) * t), next))
                next += spacing
            }
            along += d
        }
        return out
    }

    struct Detour: Hashable {
        var road: ScenicRoad
        /// Leg the detour belongs in (0 = between stop 0 and stop 1).
        var leg: Int
        /// Straight-line metres from the route to the nearer end of the road.
        var offRouteM: Double
        /// Drive the road end-to-start when that end is nearer the leg's origin.
        var reversed: Bool
    }

    /// Scenic roads whose nearer end is within `radius` metres of a leg line.
    /// Roads already on the trip are left out. Sorted nearest first.
    static func detours(roads: [ScenicRoad], legs: [[CLLocationCoordinate2D]], stops: [TripStop],
                        radius: Double) -> [Detour] {
        let used = Set(stops.compactMap(\.roadID))
        var out: [Detour] = []
        for r in roads where !used.contains(r.id) {
            var best: Detour?
            for (i, line) in legs.enumerated() where line.count > 1 {
                let ds = HazardStore.distance(from: r.start.coordinate, to: line)
                let de = HazardStore.distance(from: r.end.coordinate, to: line)
                let d = min(ds, de)
                guard d <= radius, d < (best?.offRouteM ?? .infinity) else { continue }
                // Enter at the end nearer the leg's origin, so the road runs the way you're going.
                let origin = line[0]
                let rev = metres(origin, r.end.coordinate) < metres(origin, r.start.coordinate)
                best = Detour(road: r, leg: i, offRouteM: d, reversed: rev)
            }
            if let best { out.append(best) }
        }
        return out.sorted { $0.offRouteM < $1.offRouteM }
    }

    /// Inserts stops into a leg (after the leg's origin stop), returning new stops.
    static func insert(_ new: [TripStop], intoLeg leg: Int, of stops: [TripStop]) -> [TripStop] {
        var s = stops
        let at = min(max(leg + 1, 0), s.count)
        s.insert(contentsOf: new, at: at)
        return s
    }

    /// Removes a stop, and its scenic partner with it.
    static func remove(_ id: UUID, from stops: [TripStop]) -> [TripStop] {
        guard let s = stops.first(where: { $0.id == id }) else { return stops }
        if let road = s.roadID { return stops.filter { $0.roadID != road } }
        return stops.filter { $0.id != id }
    }

    /// Where to look for gas along a leg: every `everyMi`, counting from the
    /// miles already driven since the last gas stop.
    static func gasPoints(line: [CLLocationCoordinate2D], everyMi: Double, carriedMi: Double = 0) -> [(CLLocationCoordinate2D, Double)] {
        let spacing = everyMi * metresPerMile
        return samples(line, every: spacing, first: max(spacing * 0.25, spacing - carriedMi * metresPerMile))
    }

    /// "4 h 20 min"
    static func duration(_ seconds: TimeInterval) -> String {
        let m = Int((seconds / 60).rounded())
        return m < 60 ? "\(m) min" : "\(m / 60) h \(m % 60) min"
    }

    /// Apple's route between a road's ends is far longer than the road: it is
    /// routing around it, usually because the road is closed (snow, slides).
    static func likelyClosed(routedMi: Double, roadMi: Double) -> Bool {
        roadMi > 0 && routedMi > roadMi * 1.6 && routedMi - roadMi > 10
    }

    /// Is a point inside California's rough bounding box?
    static func inCalifornia(_ c: CLLocationCoordinate2D) -> Bool {
        (32.4...42.1).contains(c.latitude) && (-124.6 ... -114.0).contains(c.longitude)
    }
}
