import CoreLocation
import MapKit
import Observation

/// Loads legal routes for the visible map area from the Forest Service MVUM
/// and BLM services (straight from the phone), caches them for a week, and
/// tiers them for the chosen vehicle.
@MainActor
@Observable
final class OffroadModel {
    static let shared = OffroadModel()

    static let mvum = "https://apps.fs.usda.gov/arcx/rest/services/EDW/EDW_MVUM_01/MapServer"
    static let blmAreas = "https://gis.blm.gov/caarcgis/rest/services/transportation/BLM_CA_OHV/FeatureServer/0"
    static let cacheDays = 7.0

    var vehicle: OffroadVehicle = OffroadVehicle(rawValue: UserDefaults.standard.string(forKey: "offroadVehicle") ?? "") ?? .stock4x4 {
        didSet { UserDefaults.standard.set(vehicle.rawValue, forKey: "offroadVehicle"); retier() }
    }
    var showTiers: Set<OffroadTier> = [.green, .yellow, .red]
    var showRoutes = true
    var showAreas = true
    var showParks = true

    private(set) var routes: [OffroadRoute] = []
    private(set) var tiers: [String: OffroadTiering.Result] = [:]
    private(set) var areas: [OffroadGeoJSON.Area] = []
    private(set) var isLoading = false
    private(set) var status: String?
    private(set) var dataDate: Date?
    private(set) var grades: [String: Double] = [:]

    @ObservationIgnored private var lastKey = ""

    struct Shown: Identifiable {
        var route: OffroadRoute
        var result: OffroadTiering.Result
        var id: String { route.id }
    }

    /// Routes legal for the vehicle, in the shown tiers.
    var visible: [Shown] {
        routes.compactMap { r in tiers[r.id].flatMap { showTiers.contains($0.tier) ? Shown(route: r, result: $0) : nil } }
    }

    func counts() -> [OffroadTier: Int] {
        var c: [OffroadTier: Int] = [:]
        for t in tiers.values { c[t.tier, default: 0] += 1 }
        return c
    }

    private func retier() {
        var t: [String: OffroadTiering.Result] = [:]
        for r in routes { if let x = OffroadTiering.classify(r, vehicle: vehicle, maxGradePct: grades[r.id]) { t[r.id] = x } }
        tiers = t
    }

    /// Bounding box key rounded to 0.05°, so small pans reuse a load.
    static func key(_ r: MKCoordinateRegion) -> String {
        func q(_ v: Double) -> String { String(format: "%.2f", (v * 20).rounded() / 20) }
        return [r.center.latitude - r.span.latitudeDelta / 2, r.center.longitude - r.span.longitudeDelta / 2,
                r.center.latitude + r.span.latitudeDelta / 2, r.center.longitude + r.span.longitudeDelta / 2].map(q).joined(separator: "_")
    }

    func load(region: MKCoordinateRegion, force: Bool = false) async {
        guard region.span.latitudeDelta < 0.6 else {
            status = "Zoom in to load legal routes (about 25 miles across or less)."
            return
        }
        let key = Self.key(region)
        guard force || key != lastKey else { return }
        lastKey = key
        isLoading = true
        defer { isLoading = false }
        status = nil
        let env = [region.center.longitude - region.span.longitudeDelta / 2, region.center.latitude - region.span.latitudeDelta / 2,
                   region.center.longitude + region.span.longitudeDelta / 2, region.center.latitude + region.span.latitudeDelta / 2]
        var got: [OffroadRoute] = []
        var failures = 0
        for (layer, kind) in [(2, OffroadRoute.Kind.trail), (1, .road)] {
            if let d = await fetch("\(Self.mvum)/\(layer)/query", env: env, cacheKey: "mvum\(layer)-\(key)", force: force) {
                got += OffroadGeoJSON.routes(from: d, kind: kind, source: "USFS MVUM")
            } else { failures += 1 }
        }
        if showAreas, let d = await fetch("\(Self.blmAreas)/query", env: env, cacheKey: "blm-\(key)", force: force) {
            areas = OffroadGeoJSON.areas(from: d)
        }
        routes = got
        retier()
        if failures == 2 { status = "Couldn't reach the Forest Service map service. Showing nothing rather than guessing." }
        else if routes.isEmpty { status = "No Forest Service routes here. National Forests and BLM land have the most." }
        #if DEBUG
        print("SpeedWatch OFFROAD routes=\(routes.count) legal=\(tiers.count) areas=\(areas.count) tiers=\(counts().map { "\($0.key.title):\($0.value)" }.sorted())")
        fflush(stdout)
        #endif
    }

    private func fetch(_ base: String, env: [Double], cacheKey: String, force: Bool) async -> Data? {
        let file = Self.cacheDir?.appendingPathComponent(cacheKey + ".json")
        if !force, let file, let attrs = try? FileManager.default.attributesOfItem(atPath: file.path),
           let mod = attrs[.modificationDate] as? Date, Date().timeIntervalSince(mod) < Self.cacheDays * 86_400,
           let d = try? Data(contentsOf: file) {
            dataDate = mod
            return d
        }
        var c = URLComponents(string: base)!
        c.queryItems = [
            .init(name: "where", value: "1=1"),
            .init(name: "geometry", value: env.map { String(format: "%.5f", $0) }.joined(separator: ",")),
            .init(name: "geometryType", value: "esriGeometryEnvelope"),
            .init(name: "inSR", value: "4326"), .init(name: "outSR", value: "4326"),
            .init(name: "spatialRel", value: "esriSpatialRelIntersects"),
            .init(name: "outFields", value: "*"),
            .init(name: "returnGeometry", value: "true"),
            .init(name: "geometryPrecision", value: "5"),
            .init(name: "resultRecordCount", value: "2000"),
            .init(name: "f", value: "geojson"),
        ]
        guard let url = c.url else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 25
        for attempt in 0..<2 {
            if let (d, resp) = try? await URLSession.shared.data(for: req),
               (resp as? HTTPURLResponse)?.statusCode == 200, d.first == UInt8(ascii: "{") {
                if let file { try? d.write(to: file, options: .atomic) }
                dataDate = Date()
                return d
            }
            try? await Task.sleep(nanoseconds: UInt64(attempt + 1) * 1_500_000_000)
        }
        #if DEBUG
        print("SpeedWatch OFFROAD fetch failed \(base)"); fflush(stdout)
        #endif
        return nil
    }

    static var cacheDir: URL? {
        guard let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        let dir = base.appendingPathComponent("offroad", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Samples the route's elevation and stores its steepest mapped grade.
    func measureGrade(_ r: OffroadRoute) async {
        guard grades[r.id] == nil else { return }
        let samples = LineSimplifier.sample(r.coordinates, count: min(60, max(8, Int(r.lengthM / 80))))
        guard let elev = try? await RoadStore.elevations(for: samples),
              let g = OffroadTiering.maxGrade(samples, elevations: elev) else { return }
        grades[r.id] = g
        retier()
    }

    /// The BLM area containing a point (ray casting on its outer rings).
    func area(containing c: CLLocationCoordinate2D) -> OffroadGeoJSON.Area? {
        areas.first { a in a.rings.contains { Self.contains($0, c) } }
    }

    nonisolated static func contains(_ ring: [CLLocationCoordinate2D], _ p: CLLocationCoordinate2D) -> Bool {
        guard ring.count > 2 else { return false }
        var inside = false
        var j = ring.count - 1
        for i in 0..<ring.count {
            let a = ring[i], b = ring[j]
            if (a.latitude > p.latitude) != (b.latitude > p.latitude),
               p.longitude < (b.longitude - a.longitude) * (p.latitude - a.latitude) / (b.latitude - a.latitude) + a.longitude {
                inside.toggle()
            }
            j = i
        }
        return inside
    }

    /// Nearest visible route to a tapped point, within `tolerance` metres.
    func route(near c: CLLocationCoordinate2D, tolerance: Double) -> OffroadRoute? {
        var best: (OffroadRoute, Double)?
        for r in visible.map(\.route) {
            let d = HazardStore.distance(from: c, to: r.coordinates)
            if d <= tolerance, d < (best?.1 ?? .infinity) { best = (r, d) }
        }
        return best?.0
    }
}
