import CoreLocation
import Foundation

/// One entry of roads.seed.json (John's brief, part 3). Read-only reference
/// data; difficulty values are estimates until derived from geometry.
struct RoadSeed: Codable, Identifiable, Hashable {
    struct BailOut: Codable, Hashable {
        var gasMi: Double?
        var majorRoad: String?
        var signalMi: Double?
        var tow: String?
    }
    let id: String
    var name: String
    var aliases: [String]?
    var ref: String?
    var lengthMi: Double
    var surface: String
    var cornerCount: String?
    var difficultyTechnical: Int
    var carPunishment: Int
    var clearanceRisk: String
    var bailOut: BailOut
    var hazards: [String]
    var cyclistDensity: String
    var enforcement: String
    var fog: String
    var cell: String
    var notes: String
}

/// A value whose truth decays: shown with its age and how sure we are.
/// Surface and hazard fields are never presented without these (brief, part 3).
struct Observed<Value: Codable & Hashable>: Codable, Hashable {
    enum Confidence: String, Codable, Hashable { case low, medium, high }
    var value: Value
    var observedAt: Date
    var confidence: Confidence
    var source: String

    /// "seeded Dec 8, low confidence"
    func ageText(now: Date = Date()) -> String {
        let days = Int(now.timeIntervalSince(observedAt) / 86_400)
        let age: String
        switch days {
        case ..<1: age = "today"
        case 1: age = "yesterday"
        case 2..<14: age = "\(days) days ago"
        case 14..<60: age = "\(days / 7) weeks ago"
        default: age = "\(days / 30) months ago"
        }
        return "\(source) \(age), \(confidence.rawValue) confidence"
    }
}

/// Derived geometry for a road (from routing, cached, or bundled).
struct RoadGeometry: Codable, Hashable {
    /// [[lat, lng]] along the road.
    var points: [[Double]]
    /// Metres above sea level at each sampled point (may be empty offline).
    var elevations: [Double] = []
    var source: String
    var derivedAt: Date

    var coordinates: [CLLocationCoordinate2D] { points.map { .init(latitude: $0[0], longitude: $0[1]) } }
}

/// Seed + geometry + everything computed from them (computed once, when the
/// geometry is set, so lists and sorts stay cheap).
struct Road: Identifiable, Hashable {
    let seed: RoadSeed
    private(set) var geometry: RoadGeometry?
    private(set) var corners: [Corner] = []
    private(set) var metrics: RoadMetrics?
    private(set) var scores: RoadScores

    init(seed: RoadSeed, geometry: RoadGeometry? = nil) {
        self.seed = seed
        scores = RoadScoring.scores(seed: seed, metrics: nil)
        setGeometry(geometry)
    }

    mutating func setGeometry(_ g: RoadGeometry?) {
        geometry = g
        if let g, g.points.count > 2 {
            corners = CornerFinder.corners(in: g.coordinates)
            metrics = RoadMetrics(coordinates: g.coordinates, elevations: g.elevations, corners: corners)
        } else {
            corners = []
            metrics = nil
        }
        scores = RoadScoring.scores(seed: seed, metrics: metrics)
    }

    var id: String { seed.id }
    var name: String { seed.name }

    /// Seed values are as of the brief (2026-12-08) and unverified.
    static let seedDate = ISO8601DateFormatter().date(from: "2026-12-08T00:00:00Z")!

    var surface: Observed<String> {
        Observed(value: seed.surface, observedAt: Road.seedDate, confidence: .low, source: "Seeded")
    }
    var hazards: [Observed<String>] {
        seed.hazards.map { Observed(value: $0, observedAt: Road.seedDate, confidence: .low, source: "Seeded") }
    }

    var start: CLLocationCoordinate2D? { geometry?.coordinates.first }
    var subtitle: String { [seed.ref, seed.aliases?.first.map { "\"\($0)\"" }].compactMap { $0 }.joined(separator: " · ") }

    static func == (a: Road, b: Road) -> Bool { a.seed == b.seed && a.geometry == b.geometry }
    func hash(into h: inout Hasher) { h.combine(seed); h.combine(geometry) }
}
