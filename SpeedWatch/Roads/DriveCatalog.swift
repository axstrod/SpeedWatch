import CoreLocation
import Foundation
import Observation

/// What kind of drive someone is in the mood for.
enum DriveType: String, CaseIterable, Identifiable, Codable {
    case tight, flowing, sweepers, climb, cruise
    var id: Self { self }

    var title: String {
        switch self {
        case .tight: "Tight & technical"
        case .flowing: "Flowing twisties"
        case .sweepers: "Fast sweepers"
        case .climb: "Big climbs & views"
        case .cruise: "Easy scenic cruise"
        }
    }

    var blurb: String {
        switch self {
        case .tight: "Hairpins and short, slow corners back to back. Low speed, high focus."
        case .flowing: "A steady rhythm of medium corners that link together."
        case .sweepers: "Long, open bends with sight lines. Smooth inputs, not big speed."
        case .climb: "Real elevation: summits, ridgelines, and the view at the top."
        case .cruise: "Gentle curves, scenery, little stress. Good with passengers."
        }
    }

    var icon: String {
        switch self {
        case .tight: "point.topleft.down.to.point.bottomright.curvepath.fill"
        case .flowing: "water.waves"
        case .sweepers: "road.lanes.curved.right"
        case .climb: "mountain.2.fill"
        case .cruise: "sun.horizon.fill"
        }
    }
}

/// One recommended drive: a measured stretch of road plus what it's like.
struct DriveEntry: Codable, Identifiable, Hashable {
    struct Pullout: Codable, Hashable, Identifiable {
        var name: String
        var lat: Double
        var lng: Double
        var note: String?
        var id: String { name }
        var coordinate: CLLocationCoordinate2D { .init(latitude: lat, longitude: lng) }
    }
    let id: String
    var name: String
    var segment: String
    var survey: String
    var types: [DriveType]
    var pullouts: [Pullout]
    var notes: String
    var cautions: [String]
    /// "measured": line traced and corners measured; "unverified": not traced.
    var verified: String
    var sources: [String]
}

/// Measured numbers for a drive (from its traced line).
struct DriveShape: Hashable {
    var lengthMi: Double
    var cornersPerMile: Double
    var tightPerMile: Double        // grade 1–2 corners per mile
    var sweepersPerMile: Double     // grade 5–6 corners per mile
    var tightestRadiusFt: Double?
    var medianRadiusFt: Double?
    var climbFt: Double?
    var topFt: Double?

    init(geometry: RoadGeometry) {
        let coords = geometry.coordinates
        let corners = CornerFinder.corners(in: coords)
        let m = RoadMetrics(coordinates: coords, elevations: geometry.elevations, corners: corners)
        let miles = max(m.lengthM / 1609.344, 0.1)
        lengthMi = m.lengthM / 1609.344
        cornersPerMile = m.cornersPerMile
        tightPerMile = Double(corners.filter { $0.grade <= 2 }.count) / miles
        sweepersPerMile = Double(corners.filter { $0.grade >= 5 }.count) / miles
        tightestRadiusFt = m.minRadiusM.map { $0 * 3.28084 }
        medianRadiusFt = m.medianRadiusM.map { $0 * 3.28084 }
        climbFt = m.elevationGainM.map { $0 * 3.28084 }
        topFt = m.maxElevationM.map { $0 * 3.28084 }
    }

    /// How well this drive fits a type (higher is better), for ordering.
    func fit(_ t: DriveType) -> Double {
        switch t {
        case .tight: tightPerMile * 2 + cornersPerMile * 0.3
        case .flowing: cornersPerMile - tightPerMile * 0.5
        case .sweepers: sweepersPerMile * 2 + lengthMi * 0.1 - tightPerMile
        case .climb: (climbFt ?? 0) / 300 + (topFt ?? 0) / 1000
        case .cruise: lengthMi * 0.3 - tightPerMile
        }
    }
}

/// Bundled catalogue of recommended drives around San Jose (drives.catalog.json)
/// with their traced lines (drives.geometry.json). Loaded on first use so it
/// never slows a cold start.
@MainActor
@Observable
final class DriveCatalog {
    static let shared = DriveCatalog()

    struct File: Codable { var asOf: String; var center: [Double]; var radiusMi: Double; var drives: [DriveEntry] }

    private(set) var drives: [DriveEntry] = []
    private(set) var geometry: [String: RoadGeometry] = [:]
    private(set) var stats: [String: DriveShape] = [:]
    private(set) var asOf = ""
    private(set) var isLoaded = false

    init() { loadIfNeeded() }

    init(drives: [DriveEntry], geometry: [String: RoadGeometry]) {
        self.drives = drives
        self.geometry = geometry
        computeStats()
        isLoaded = true
    }

    func loadIfNeeded(bundle: Bundle = .main) {
        guard !isLoaded else { return }
        isLoaded = true
        let dec = RoadStore.decoder
        if let url = bundle.url(forResource: "drives.catalog", withExtension: "json"),
           let data = try? Data(contentsOf: url) {
            do {
                let f = try dec.decode(File.self, from: data)
                drives = f.drives
                asOf = f.asOf
            } catch { print("SpeedWatch: drives.catalog.json failed: \(error)"); fflush(stdout) }
        }
        // Bundled road lines (rd-*) first, then the survey lines (sv-*).
        for name in ["roads.geometry", "drives.geometry"] {
            guard let url = bundle.url(forResource: name, withExtension: "json"),
                  let data = try? Data(contentsOf: url) else { continue }
            do {
                let g = try dec.decode(RoadStore.GeometryFile.self, from: data)
                geometry.merge(g.roads) { _, new in new }
            } catch { print("SpeedWatch: \(name).json failed: \(error)"); fflush(stdout) }
        }
        computeStats()
    }

    private func computeStats() {
        for d in drives { if let g = geometry[d.survey], g.points.count > 2 { stats[d.id] = DriveShape(geometry: g) } }
    }

    func line(_ d: DriveEntry) -> [CLLocationCoordinate2D] { geometry[d.survey]?.coordinates ?? [] }

    /// Miles from `origin` to the nearest point of the drive (or its first pull-off).
    func distanceMi(_ d: DriveEntry, from origin: CLLocationCoordinate2D) -> Double? {
        let o = CLLocation(latitude: origin.latitude, longitude: origin.longitude)
        let pts = line(d).isEmpty ? d.pullouts.map(\.coordinate) : line(d)
        return pts.map { CLLocation(latitude: $0.latitude, longitude: $0.longitude).distance(from: o) }.min().map { $0 / 1609.344 }
    }

    /// Drives of a type, best fit first, optionally within `maxMi` of `origin`.
    func recommendations(_ t: DriveType, from origin: CLLocationCoordinate2D, maxMi: Double?) -> [DriveEntry] {
        drives.filter { $0.types.contains(t) }
            .filter { d in maxMi.map { m in (distanceMi(d, from: origin) ?? .infinity) <= m } ?? true }
            .sorted { score($0, t) > score($1, t) }
    }

    /// Fit for ordering. Partly traced roads rank below fully measured ones
    /// (a short traced piece can look twistier than the whole road is).
    func score(_ d: DriveEntry, _ t: DriveType) -> Double {
        guard let s = stats[d.id] else { return -1_000 }
        return s.fit(t) - (d.verified == "partial" ? 100 : 0)
    }

    /// Roads we know about but haven't traced, so their shape is unverified.
    var unverified: [DriveEntry] { drives.filter { $0.verified == "unverified" } }

    func start(_ d: DriveEntry) -> CLLocationCoordinate2D? { line(d).first ?? d.pullouts.first?.coordinate }
}

/// Premium soft gate (brief: one flag, nothing hard-blocked yet). Until
/// subscriptions exist (they need the backend for receipt checks), "premium"
/// is a preview switch plus a 3-use trial of the drive picker.
enum Premium {
    /// App Store v1 launches free: every Premium feature is on for everyone
    /// and the paywall labels are hidden. Set to false when real subscriptions
    /// (StoreKit + server receipt checks) ship in an update.
    static let launchFree = true
    static let trialPicks = 3
    static var isActive: Bool { launchFree || UserDefaults.standard.bool(forKey: "premiumPreview") }
    static var picksUsed: Int { UserDefaults.standard.integer(forKey: "drivePickerUses") }
    static var trialLeft: Int { max(0, trialPicks - picksUsed) }
    static var unlocked: Bool { isActive || trialLeft > 0 }
    static func usePick() {
        guard !isActive else { return }
        UserDefaults.standard.set(picksUsed + 1, forKey: "drivePickerUses")
    }
}
