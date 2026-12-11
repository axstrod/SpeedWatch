import CoreLocation
import Foundation
import SwiftUI

// MARK: - Bundled UCSC mountain bike network (Resources/bike.ucsc.json)
//
// Built by tools/build_bike.py from OpenStreetMap lines plus each land
// manager's published bike rules; elevations filled in CI from USGS 3DEP.
// Nothing is invented: unrated values stay nil and show as "not rated".

struct BikeSource: Codable, Hashable {
    var name: String
    var url: String
}

/// What a rider told us about a trail. Shown as a rider report, never as measured or verified data.
struct BikeReport: Codable, Hashable {
    var source: String
    var styles: [String]
    var features: [String]
    var note: String

    var jumpCount: Int { styles.contains("jumps") ? features.count : 0 }
}

/// A trail riders confirm exists but that has no GPS line in any source yet.
struct BikeUnmapped: Codable, Hashable, Identifiable {
    var name: String
    var area: String
    var styles: [String]
    var features: [String]
    var note: String
    var access: String
    var sources: [BikeSource]
    var start: [Double]?
    var startNote: String?
    var id: String { name }
    var startCoordinate: CLLocationCoordinate2D? {
        guard let s = start, s.count == 2 else { return nil }
        return .init(latitude: s[0], longitude: s[1])
    }
}

struct BikeTrail: Codable, Identifiable, Hashable {
    enum Kind: String, Codable, CaseIterable {
        case trail, segment, road, connector
        var title: String {
            switch self {
            case .trail: "Trail"
            case .segment: "Segment"
            case .road: "Fire road"
            case .connector: "Connector"
            }
        }
        var plural: String {
            switch self {
            case .trail: "Trails"
            case .segment: "Segments"
            case .road: "Fire roads"
            case .connector: "Connectors"
            }
        }
    }

    enum Access: String, Codable, CaseIterable {
        case open, unsanctioned, closed, unknown, disputed
        var title: String {
            switch self {
            case .open: "Open to bikes"
            case .unsanctioned: "Unsanctioned"
            case .closed: "Closed to bikes"
            case .unknown: "Access unknown"
            case .disputed: "Access disputed"
            }
        }
        /// The full label shown wherever an unsanctioned trail appears.
        var label: String {
            switch self {
            case .unsanctioned: "Unsanctioned: riding tolerated but not permitted, possible ticket"
            case .unknown: "Access unknown: check before riding"
            case .disputed: "Access disputed: sources disagree, check signs"
            default: title
            }
        }
        var color: Color {
            switch self {
            case .open: .green
            case .unsanctioned: .orange
            case .closed: .red
            case .unknown: .gray
            case .disputed: .purple
            }
        }
        var icon: String {
            switch self {
            case .open: "checkmark.circle.fill"
            case .unsanctioned: "exclamationmark.triangle.fill"
            case .closed: "nosign"
            case .unknown: "questionmark.circle.fill"
            case .disputed: "arrow.left.arrow.right.circle.fill"
            }
        }
        var isLegal: Bool { self == .open }
    }

    enum Verification: String, Codable, CaseIterable {
        case verified, probable, disputed, unverified
        var title: String { rawValue.capitalized }
        var meaning: String {
            switch self {
            case .verified: "Mapped line plus at least one independent source names it"
            case .probable: "Mapped and named in OpenStreetMap only"
            case .disputed: "Sources conflict on its name or identity"
            case .unverified: "Mentioned, too fragmentary to confirm"
            }
        }
        var opacity: Double {
            switch self {
            case .verified: 1
            case .probable: 0.8
            case .disputed, .unverified: 0.55
            }
        }
    }

    var id: String
    var name: String
    var alt: [String]
    var kind: Kind
    var parent: String?
    var area: String
    var access: Access
    var accessNote: String
    var verification: Verification
    var lengthMi: Double
    var tech: Int?
    var techSource: String?
    var surface: String?
    var start: [Double]
    var end: [Double]
    var connects: [String]
    var sources: [BikeSource]
    var lines: [[[Double]]]
    var elevationFt: [[Double]]?
    var gainFt: Int?
    var lossFt: Int?
    var avgGradePct: Double?
    var maxGradePct: Double?
    var steepness: Int?
    var elevationSource: String?
    var reports: [BikeReport]?

    var riderReports: [BikeReport] { reports ?? [] }
    func reported(_ style: String) -> Bool { riderReports.contains { $0.styles.contains(style) } }

    static func == (a: Self, b: Self) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }

    var coordinates: [[CLLocationCoordinate2D]] {
        lines.map { $0.map { CLLocationCoordinate2D(latitude: $0[0], longitude: $0[1]) } }
    }
    var startCoordinate: CLLocationCoordinate2D { .init(latitude: start[0], longitude: start[1]) }

    /// Biggest one-way elevation change (ft), whichever way the trail is ridden.
    var dropFt: Int? {
        guard let g = gainFt, let l = lossFt else { return nil }
        return max(g, l)
    }

    var techText: String {
        guard let t = tech else { return "Not rated" }
        return "\(t)/5 · \(BikeRatings.techName(t))"
    }
    var steepText: String {
        guard let s = steepness else { return "Not rated" }
        return "\(s)/5 · \(BikeRatings.steepName(s))"
    }
    /// Why the technical rating is what it is (or why there isn't one).
    var techExplanation: String {
        guard let t = tech else { return "No mapper has rated this trail's difficulty, so it stays unrated rather than guessed." }
        let scale = ["S0", "S1", "S2", "S3", "S4+"][min(t - 1, 4)]
        return "From OpenStreetMap's mtb:scale \(scale), set by local mappers. \(BikeRatings.techMeaning(t))"
    }
    var steepExplanation: String {
        guard let s = steepness, let m = maxGradePct else {
            return elevationFt == nil ? "Elevation wasn't measured for this line." : "Too short to measure a sustained grade."
        }
        let avg = avgGradePct.map { String(format: " Average grade %.0f%%.", $0) } ?? ""
        return String(format: "Steepest 50 m (165 ft) stretch: %.0f%%.", m) + avg + " Rating \(s) = \(BikeRatings.steepName(s).lowercased()). Elevation: \(elevationSource ?? "measured")."
    }
}

struct BikeAccessPoint: Codable, Identifiable {
    var id: String
    var name: String
    var lat: Double
    var lng: Double
    var verification: String
    var note: String
    var coordinate: CLLocationCoordinate2D { .init(latitude: lat, longitude: lng) }
}

struct BikeRoute: Codable, Identifiable {
    var id: String
    var name: String
    var kind: String
    var trails: [String]
    var note: String
    var url: String?
}

struct BikeReview: Codable, Identifiable {
    var target: String
    var platform: String
    var rating: Double
    var votes: Int
    var summary: String
    var url: String
    var id: String { target + platform }
}

struct BikeNetwork: Codable {
    var version: Int
    var built: String
    var attribution: String
    var accessPoints: [BikeAccessPoint]
    var routes: [BikeRoute]
    var reviews: [BikeReview]
    var gaps: [String]
    var trails: [BikeTrail]
    var unnamed: [[[Double]]]
    var unmapped: [BikeUnmapped]?

    static let empty = BikeNetwork(version: 0, built: "", attribution: "", accessPoints: [], routes: [], reviews: [],
                                   gaps: [], trails: [], unnamed: [])

    static func load(bundle: Bundle = .main) -> BikeNetwork {
        guard let url = bundle.url(forResource: "bike.ucsc", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let n = try? JSONDecoder().decode(BikeNetwork.self, from: data) else { return .empty }
        return n
    }
}

/// The loaded network, plus lookups the screens share.
@MainActor
@Observable
final class BikeStore {
    static let shared = BikeStore()
    let network: BikeNetwork
    private let byID: [String: BikeTrail]

    var legalOnly = false
    var showUnnamed = true
    var kinds: Set<BikeTrail.Kind> = Set(BikeTrail.Kind.allCases)

    init(network: BikeNetwork = .load()) {
        self.network = network
        byID = Dictionary(network.trails.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        #if DEBUG
        print("SpeedWatch BIKE trails=\(network.trails.count) open=\(network.trails.filter { $0.access == .open }.count) measured=\(network.trails.filter { $0.elevationFt != nil }.count)")
        fflush(stdout)
        #endif
    }

    func trail(_ id: String) -> BikeTrail? { byID[id] }

    var visible: [BikeTrail] {
        network.trails.filter { kinds.contains($0.kind) && (!legalOnly || $0.access.isLegal) }
    }

    func count(_ kind: BikeTrail.Kind) -> Int { network.trails.filter { $0.kind == kind }.count }
    func count(_ access: BikeTrail.Access) -> Int { network.trails.filter { $0.access == access }.count }
    func count(_ v: BikeTrail.Verification) -> Int { network.trails.filter { $0.verification == v }.count }

    /// Nearest visible trail to a tap, within `tolerance` metres.
    func trail(near c: CLLocationCoordinate2D, tolerance: Double) -> BikeTrail? {
        var best: (BikeTrail, Double)?
        for t in visible {
            for line in t.lines {
                let d = BikeGeo.distance(from: c, toLine: line)
                if d < tolerance, d < (best?.1 ?? .infinity) { best = (t, d) }
            }
        }
        return best?.0
    }

    func routeMiles(_ r: BikeRoute) -> Double { r.trails.compactMap { trail($0)?.lengthMi }.reduce(0, +) }
}

enum BikeGeo {
    /// Point-to-polyline distance in metres (local flat projection; fine at trail scale).
    static func distance(from p: CLLocationCoordinate2D, toLine line: [[Double]]) -> Double {
        guard let first = line.first else { return .infinity }
        let k = cos(p.latitude * .pi / 180) * 111_320
        func xy(_ a: [Double]) -> (Double, Double) { ((a[1] - p.longitude) * k, (a[0] - p.latitude) * 111_320) }
        if line.count == 1 { let q = xy(first); return hypot(q.0, q.1) }
        var best = Double.infinity
        for i in 1..<line.count {
            let a = xy(line[i - 1]), b = xy(line[i])
            let dx = b.0 - a.0, dy = b.1 - a.1
            let l2 = dx * dx + dy * dy
            let t = l2 == 0 ? 0 : max(0, min(1, -(a.0 * dx + a.1 * dy) / l2))
            best = min(best, hypot(a.0 + t * dx, a.1 + t * dy))
        }
        return best
    }
}

// MARK: - Ratings and rankings (pure, tested)

enum BikeRatings {
    static func techName(_ t: Int) -> String {
        ["Beginner", "Easy intermediate", "Intermediate", "Advanced", "Expert"][max(0, min(4, t - 1))]
    }
    static func techMeaning(_ t: Int) -> String {
        [
            "Relatively smooth, predictable terrain.",
            "Some obstacles and basic technical requirements.",
            "Regular technical features that need good bike control.",
            "Significant obstacles, steep sections or demanding features.",
            "Highly demanding terrain for experienced riders.",
        ][max(0, min(4, t - 1))]
    }
    static func steepName(_ s: Int) -> String {
        ["Gentle", "Moderate", "Steep in sections", "Very steep", "Extremely steep"][max(0, min(4, s - 1))]
    }
}

enum BikeRanking: String, CaseIterable, Identifiable {
    case easiest, technical, steepest, descent, enduro, flow, jumps
    var id: Self { self }

    var title: String {
        switch self {
        case .easiest: "Easiest"
        case .technical: "Most technical"
        case .steepest: "Steepest"
        case .descent: "Biggest elevation drop"
        case .enduro: "Most enduro"
        case .flow: "Best flow"
        case .jumps: "Most jumps"
        }
    }
    var basis: String {
        switch self {
        case .easiest: "Lowest technical rating first, then gentlest grade. Only trails a mapper has rated."
        case .technical: "Highest technical rating (OpenStreetMap mtb:scale) first, then steepest grade."
        case .steepest: "Steepest sustained 50 m stretch, measured from USGS elevation along the mapped line."
        case .descent: "Largest elevation change from end to end of the mapped line."
        case .enduro: "Terrain-based estimate: technical rating 3+ (or a rider report calling it enduro) with at least 150 ft of elevation change, ranked by rating × drop."
        case .flow: "From rider reports only (no measured flow data): trails a local rider describes as flowy, easiest first."
        case .jumps: "From rider reports only: trails a local rider says have jumps, ranked by how many kinds of jump features were reported."
        }
    }

    /// Ranked trails, or nil when there isn't enough information to compare.
    func rank(_ all: [BikeTrail], legalOnly: Bool = false) -> [BikeTrail]? {
        let pool = all.filter { $0.kind != .connector && (!legalOnly || $0.access.isLegal) }
        switch self {
        case .easiest:
            return pool.filter { $0.tech != nil }.sorted(by: BikeRanking.easier)
        case .technical:
            return pool.filter { $0.tech != nil }.sorted(by: BikeRanking.moreTechnical)
        case .steepest:
            return pool.filter { $0.maxGradePct != nil }.sorted { (a: BikeTrail, b: BikeTrail) -> Bool in
                (a.maxGradePct ?? 0) > (b.maxGradePct ?? 0)
            }
        case .descent:
            return pool.filter { $0.dropFt != nil }.sorted { (a: BikeTrail, b: BikeTrail) -> Bool in
                (a.dropFt ?? 0) > (b.dropFt ?? 0)
            }
        case .enduro:
            let e = pool.filter { (($0.tech ?? 0) >= 3 || $0.reported("enduro")) && ($0.dropFt ?? 0) >= 150 }
            return e.sorted { (a: BikeTrail, b: BikeTrail) -> Bool in
                BikeRanking.enduroScore(a) > BikeRanking.enduroScore(b)
            }
        case .flow:
            return pool.filter { $0.reported("flow") }.sorted(by: BikeRanking.easier)
        case .jumps:
            return pool.filter { $0.reported("jumps") }.sorted { (a: BikeTrail, b: BikeTrail) -> Bool in
                BikeRanking.jumpScore(a) > BikeRanking.jumpScore(b)
            }
        }
    }

    static func easier(_ a: BikeTrail, _ b: BikeTrail) -> Bool {
        let ta: Int = a.tech ?? 9, tb: Int = b.tech ?? 9
        if ta != tb { return ta < tb }
        let sa: Int = a.steepness ?? 9, sb: Int = b.steepness ?? 9
        if sa != sb { return sa < sb }
        let ga: Double = a.maxGradePct ?? 99, gb: Double = b.maxGradePct ?? 99
        return ga < gb
    }

    static func moreTechnical(_ a: BikeTrail, _ b: BikeTrail) -> Bool {
        let ta: Int = a.tech ?? 0, tb: Int = b.tech ?? 0
        if ta != tb { return ta > tb }
        let ga: Double = a.maxGradePct ?? 0, gb: Double = b.maxGradePct ?? 0
        return ga > gb
    }

    static func enduroScore(_ t: BikeTrail) -> Int { (t.tech ?? (t.reported("enduro") ? 4 : 0)) * (t.dropFt ?? 0) }

    static func jumpScore(_ t: BikeTrail) -> Int { t.riderReports.map(\.jumpCount).max() ?? 0 }

    func value(_ t: BikeTrail) -> String {
        switch self {
        case .easiest, .technical: return t.techText
        case .steepest: return t.maxGradePct.map { String(format: "%.0f%% max", $0) } ?? "—"
        case .descent, .enduro: return t.dropFt.map { "\($0) ft" } ?? "—"
        case .flow: return "Rider report: flowy"
        case .jumps:
            let n = BikeRanking.jumpScore(t)
            return "Rider report: \(n) jump feature\(n == 1 ? "" : "s")"
        }
    }
}
