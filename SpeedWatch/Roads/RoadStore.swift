import CoreLocation
import Foundation
import MapKit
import Observation

/// Roads: seed data (bundled), plus geometry that is bundled when available,
/// otherwise derived on device from Apple Maps routing and cached so the
/// index never blanks offline.
@MainActor
@Observable
final class RoadStore {
    static let shared = RoadStore()

    private(set) var roads: [Road] = []
    private(set) var isDeriving = false
    private(set) var lastError: String?

    @ObservationIgnored private var routing: [String: [[Double]]] = [:]
    @ObservationIgnored private let cacheURL: URL?

    struct GeometryFile: Codable {
        var source: String
        var asOf: String
        var roads: [String: RoadGeometry]
    }

    init(bundle: Bundle = .main, cacheName: String? = "roads-geometry.json") {
        cacheURL = cacheName.flatMap {
            try? FileManager.default.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
                .appendingPathComponent($0)
        }
        let seeds = Self.decode([RoadSeed].self, bundle: bundle, name: "roads.seed") ?? []
        struct Routing: Codable { var roads: [String: [[Double]]] }
        routing = Self.decode(Routing.self, bundle: bundle, name: "roads.routing")?.roads ?? [:]
        var geometry = Self.decode(GeometryFile.self, bundle: bundle, name: "roads.geometry")?.roads ?? [:]
        if let url = cacheURL, let data = try? Data(contentsOf: url),
           let cached = try? Self.decoder.decode(GeometryFile.self, from: data) {
            for (k, v) in cached.roads where geometry[k] == nil || (geometry[k]!.elevations.isEmpty && !v.elevations.isEmpty) {
                geometry[k] = v
            }
        }
        roads = seeds.map { Road(seed: $0, geometry: geometry[$0.id]) }
        print("SpeedWatch: RoadStore loaded \(roads.count) roads, \(roads.filter { $0.geometry != nil }.count) with geometry")
        fflush(stdout)
    }

    /// Previews and tests.
    init(roads: [Road]) {
        cacheURL = nil
        self.roads = roads
    }

    func road(id: String) -> Road? { roads.first { $0.id == id } }

    var missingGeometry: [Road] { roads.filter { $0.geometry == nil } }

    // MARK: Deriving geometry

    /// Routes every road that has no geometry yet. Safe to call repeatedly.
    func deriveMissing(force: Bool = false) async {
        guard !isDeriving else { return }
        isDeriving = true
        defer { isDeriving = false }
        for road in roads where force || road.geometry == nil || road.geometry!.elevations.isEmpty {
            await derive(road.id, reroute: force || road.geometry == nil)
        }
        saveCache()
    }

    private func derive(_ id: String, reroute: Bool) async {
        guard let i = roads.firstIndex(where: { $0.id == id }) else { return }
        var geometry = roads[i].geometry
        if reroute {
            guard let pts = routing[id], pts.count >= 2 else { return }
            do {
                let (coords, steps) = try await Self.route(through: pts.map { .init(latitude: $0[0], longitude: $0[1]) })
                let simple = LineSimplifier.simplify(coords, toleranceM: 2)
                geometry = RoadGeometry(points: simple.map { [Self.round6($0.latitude), Self.round6($0.longitude)] },
                                        source: "Apple Maps routing", derivedAt: Date())
                #if DEBUG
                logSteps(id, steps)
                #endif
            } catch {
                lastError = "Couldn't load road lines. They'll load next time you have signal."
                print("SpeedWatch ROAD ERROR \(id) \(error)"); fflush(stdout)
                return
            }
        }
        if var g = geometry, g.elevations.isEmpty {
            let samples = LineSimplifier.sample(g.coordinates, count: 100)
            for attempt in 0..<3 where g.elevations.isEmpty {   // the free API rate-limits bursts
                if attempt > 0 { try? await Task.sleep(nanoseconds: UInt64(attempt) * 3_000_000_000) }
                g.elevations = (try? await Self.elevations(for: samples)) ?? []
            }
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            geometry = g
        }
        roads[i].setGeometry(geometry)
        #if DEBUG
        logRoad(roads[i])
        #endif
    }

    /// Drives A→B(→C…) with Apple Maps and joins the legs.
    static func route(through pts: [CLLocationCoordinate2D]) async throws -> ([CLLocationCoordinate2D], [MKRoute.Step]) {
        var coords: [CLLocationCoordinate2D] = []
        var steps: [MKRoute.Step] = []
        for k in 1..<pts.count {
            let req = MKDirections.Request()
            req.source = MKMapItem(placemark: MKPlacemark(coordinate: pts[k - 1]))
            req.destination = MKMapItem(placemark: MKPlacemark(coordinate: pts[k]))
            req.transportType = .automobile
            let resp = try await MKDirections(request: req).calculate()
            guard let r = resp.routes.first else { continue }
            let leg = NavigationModel.coordinates(r.polyline)
            coords += coords.isEmpty ? leg : Array(leg.dropFirst())
            steps += r.steps
            try? await Task.sleep(nanoseconds: 400_000_000)     // stay under the routing rate limit
        }
        return (coords, steps)
    }

    /// Elevation (m) from Open-Meteo's free elevation API (Copernicus DEM, 90 m).
    /// Fails quietly offline; the profile then shows as unavailable.
    static func elevations(for coords: [CLLocationCoordinate2D]) async throws -> [Double] {
        guard !coords.isEmpty else { return [] }
        var c = URLComponents(string: "https://api.open-meteo.com/v1/elevation")!
        c.queryItems = [
            URLQueryItem(name: "latitude", value: coords.map { String(format: "%.5f", $0.latitude) }.joined(separator: ",")),
            URLQueryItem(name: "longitude", value: coords.map { String(format: "%.5f", $0.longitude) }.joined(separator: ",")),
        ]
        var req = URLRequest(url: c.url!)
        req.timeoutInterval = 15
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        struct R: Decodable { var elevation: [Double] }
        return try JSONDecoder().decode(R.self, from: data).elevation
    }

    private func saveCache() {
        guard let url = cacheURL else { return }
        var dict: [String: RoadGeometry] = [:]
        for r in roads { if let g = r.geometry { dict[r.id] = g } }
        let file = GeometryFile(source: "Apple Maps routing; elevation Open-Meteo (Copernicus DEM)",
                                asOf: ISO8601DateFormatter().string(from: Date()), roads: dict)
        if let data = try? Self.encoder.encode(file) { try? data.write(to: url, options: .atomic) }
    }

    // MARK: Helpers

    private static func round6(_ v: Double) -> Double { (v * 1e6).rounded() / 1e6 }

    static var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        d.dateDecodingStrategy = .iso8601
        return d
    }
    static var encoder: JSONEncoder {
        let e = JSONEncoder()
        e.keyEncodingStrategy = .convertToSnakeCase
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys]
        return e
    }

    private static func decode<T: Decodable>(_ type: T.Type, bundle: Bundle, name: String) -> T? {
        guard let url = bundle.url(forResource: name, withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        do { return try decoder.decode(type, from: data) } catch {
            print("SpeedWatch: \(name).json failed to decode: \(error)"); fflush(stdout)
            return nil
        }
    }

    #if DEBUG
    private func logSteps(_ id: String, _ steps: [MKRoute.Step]) {
        let s = steps.filter { $0.distance > 150 }
            .map { "\($0.instructions.isEmpty ? "(start)" : $0.instructions) [\(String(format: "%.1f", $0.distance / 1609.344))]" }
            .joined(separator: " | ")
        print("SpeedWatch ROADSTEPS \(id): \(s)"); fflush(stdout)
    }

    private func logRoad(_ r: Road) {
        let m = r.metrics
        print(String(format: "SpeedWatch ROAD %@ seed=%.1fmi derived=%.1fmi corners=%d perMile=%.1f minR=%.0f tech=%d(seed %d) punish=%d(seed %d) clean=%d gain=%.0fm pts=%d",
                     r.id, r.seed.lengthMi, (m?.lengthM ?? 0) / 1609.344, m?.cornerCount ?? 0, m?.cornersPerMile ?? 0,
                     m?.minRadiusM ?? 0, r.scores.technical, r.seed.difficultyTechnical, r.scores.punishment,
                     r.seed.carPunishment, r.scores.cleanRun, m?.elevationGainM ?? -1, r.geometry?.points.count ?? 0))
        fflush(stdout)
    }

    /// CI: prints the whole geometry file (base64) so it can be bundled.
    func dumpGeometry() {
        var dict: [String: RoadGeometry] = [:]
        for r in roads { if let g = r.geometry { dict[r.id] = g } }
        let file = GeometryFile(source: "Apple Maps routing via roads.routing.json endpoints; elevation Open-Meteo (Copernicus DEM 90 m)",
                                asOf: ISO8601DateFormatter().string(from: Date()), roads: dict)
        guard let data = try? Self.encoder.encode(file) else { return }
        print("SpeedWatch ROADGEOM BEGIN")
        let b64 = data.base64EncodedString()
        var i = b64.startIndex
        while i < b64.endIndex {
            let j = b64.index(i, offsetBy: 3000, limitedBy: b64.endIndex) ?? b64.endIndex
            print("SpeedWatch ROADGEOM \(b64[i..<j])")
            i = j
        }
        print("SpeedWatch ROADGEOM END \(dict.count)")
        fflush(stdout)
    }
    #endif
}
