import CoreLocation
import Foundation
import SwiftUI

// MARK: - California trails (Resources/trails.california.json)
//
// Built by tools/catrails from Forest Service and BLM records, OpenStreetMap
// and USGS elevations. Only trails somebody says bikes may use are in the
// file; anything closed to bikes is left out. Numbers are measured from the
// map, and a trail nobody has rated has no rating.

/// The two kinds of riding. Every trail is open to one or both.
enum RideKind: String, CaseIterable, Identifiable, Codable {
    case mtb, dirt
    var id: Self { self }
    var title: String { self == .mtb ? "Mountain bike" : "Dirt bike" }
}

/// Riding types a list can be narrowed to.
enum TrailStyle: String, CaseIterable, Identifiable, Codable {
    case jumps, enduro, hard, twisty, flow, easy
    var id: Self { self }

    /// Types that make sense for the kind of riding.
    static func all(for k: RideKind) -> [TrailStyle] {
        k == .mtb ? [.jumps, .enduro, .twisty, .flow, .easy] : [.jumps, .hard, .twisty, .easy]
    }

    var title: String {
        switch self {
        case .jumps: "Jump lines"
        case .enduro: "Enduro"
        case .hard: "Hard enduro"
        case .twisty: "Switchbacks"
        case .flow: "Flow"
        case .easy: "Easy"
        }
    }
    var icon: String {
        switch self {
        case .jumps: "arrow.up.forward"
        case .enduro: "arrow.down.right"
        case .hard: "flame.fill"
        case .twisty: "point.topleft.down.to.point.bottomright.curvepath"
        case .flow: "wind"
        case .easy: "leaf.fill"
        }
    }
    /// How a trail gets the tag, in plain words.
    var basis: String {
        switch self {
        case .jumps: "Trails where the builders, riders or map notes say there are jumps. There are surely more: tell us in a trail update."
        case .enduro: "Singletrack that drops at least 600 ft and points down nearly the whole way. Measured from the map."
        case .hard: "Legal dirt bike singletrack with a 330 ft stretch of 25% or steeper, or rated for experts. Measured from the map, so rocks and ruts aren't counted."
        case .twisty: "Hairpin turns, counted from the trail's shape: at least 4, and at least 2 a mile."
        case .flow: "Trails known for flow, from their builders, riders or map notes."
        case .easy: "Gentle grades the whole way, and no harder than beginner where somebody rated it."
        }
    }
}

enum TrailSort: String, CaseIterable, Identifiable {
    case nearest, name, longest, twistiest, steepest, descent, hardest
    var id: Self { self }
    var title: String {
        switch self {
        case .nearest: "Nearest"
        case .name: "Name"
        case .longest: "Longest"
        case .twistiest: "Most switchbacks"
        case .steepest: "Steepest"
        case .descent: "Biggest descent"
        case .hardest: "Hardest"
        }
    }
    /// Rankings are Premium, like the UCSC ones.
    var isPremium: Bool { ![.nearest, .name, .longest].contains(self) }
}

struct CATrail: Decodable, Identifiable, Hashable {
    var id: String
    var name: String
    var alt: [String]?
    /// Park, forest or land manager.
    var park: String?
    /// Nearest town.
    var town: String
    /// "open", or "unknown" when the map says riders use it but no rule was found. Nil = not a mountain bike trail.
    var bike: String?
    /// Open to dirt bikes.
    var moto: Bool?
    var atv: Bool?
    /// Fire road rather than singletrack.
    var road: Bool?
    var miles: Double
    var drop: Int?
    var climb: Int?
    var avg: Double?
    /// Steepest 330 ft stretch, percent.
    var steep: Double?
    var tech: Int?
    var hairpins: Int
    var styles: [TrailStyle]
    /// Season, "05/01-11/15". Nil = all year, or not published.
    var bikeDates: String?
    var motoDates: String?
    var oneWay: Bool?
    var surface: String?
    var lines: [String]
    /// Feet, evenly spaced along the longest line.
    var ele: [Int]?
    var note: String?
    var features: [String]?
    var noteSource: BikeSource?
    /// Page that says whether the trail is open today.
    var status: BikeSource?
    var src: [String]

    static func == (a: Self, b: Self) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }

    var hasBikes: Bool { bike != nil }
    var hasDirt: Bool { moto == true }
    func allows(_ k: RideKind) -> Bool { k == .mtb ? hasBikes : hasDirt }
    func dates(_ k: RideKind) -> String? { k == .mtb ? bikeDates : motoDates }
    var turnsPerMile: Double { miles > 0 ? Double(hairpins) / miles : 0 }
    var place: String { park ?? "Near \(town)" }

    /// Both riding kinds share styles, so "enduro" and "hard" only count for their own kind.
    func has(_ s: TrailStyle, _ k: RideKind) -> Bool { styles.contains(s) && TrailStyle.all(for: k).contains(s) }

    var coordinates: [[CLLocationCoordinate2D]] { lines.map(Polyline5.decode) }

    /// The same trail in the shape the UCSC pages, reviews and ride matching use.
    var asBikeTrail: BikeTrail {
        let pts = lines.map { Polyline5.decode($0).map { [$0.latitude, $0.longitude] } }
        let prof: [[Double]]? = ele.flatMap { e in
            guard e.count > 1, let main = pts.first else { return nil }
            let mi = BikeRideMath.distance(main) / 1609.34
            return e.enumerated().map { [mi * Double($0.offset) / Double(e.count - 1), Double($0.element)] }
        }
        let open = bike == "open" || moto == true
        return BikeTrail(id: id, name: name, alt: alt ?? [], kind: road == true ? .road : .trail, parent: nil, area: place,
                         access: open ? .open : .unknown, accessNote: "", verification: src.count > 1 ? .verified : .probable,
                         lengthMi: miles, tech: tech, techSource: nil, surface: surface,
                         start: pts.first?.first ?? [0, 0], end: pts.first?.last ?? [0, 0], connects: [], sources: [], lines: pts,
                         elevationFt: prof, gainFt: climb, lossFt: drop, avgGradePct: avg, maxGradePct: steep, steepness: nil, elevationSource: nil)
    }
}

/// A pump track, jump park, BMX track or lift bike park.
struct BikePark: Decodable, Identifiable, Hashable {
    var id: String
    var name: String
    var town: String
    var lat: Double
    var lng: Double
    /// pump, jumps, bmx, skills, resort, park
    var kinds: [String]
    var note: String?
    var url: String?
    var soon: Bool?
    var coordinate: CLLocationCoordinate2D { .init(latitude: lat, longitude: lng) }

    static func kindLabel(_ k: String) -> String {
        switch k {
        case "pump": "Pump track"
        case "jumps": "Jumps"
        case "bmx": "BMX track"
        case "skills": "Skills area"
        case "resort": "Lift bike park"
        default: "Bike park"
        }
    }
}

struct CATrailFile: Decodable {
    var version: Int
    var built: String
    var trails: [CATrail]
    var parks: [BikePark]
    static let empty = CATrailFile(version: 0, built: "", trails: [], parks: [])

    static func load(bundle: Bundle = .main) -> CATrailFile {
        guard let url = bundle.url(forResource: "trails.california", withExtension: "json"), let d = try? Data(contentsOf: url) else { return .empty }
        do { return try JSONDecoder().decode(CATrailFile.self, from: d) } catch {
            print("SpeedWatch CATRAILS decode failed: \(error)"); fflush(stdout)
            return .empty
        }
    }
}

/// Google's encoded polyline format, 5 decimals.
enum Polyline5 {
    static func decode(_ s: String) -> [CLLocationCoordinate2D] {
        var out: [CLLocationCoordinate2D] = []
        var lat = 0, lng = 0, shift = 0, value = 0, second = false
        for b in s.utf8 {
            let c = Int(b) - 63
            value |= (c & 0x1f) << shift
            shift += 5
            if c >= 0x20 { continue }
            let d = value & 1 == 1 ? ~(value >> 1) : value >> 1
            if second {
                lng += d
                out.append(.init(latitude: Double(lat) / 1e5, longitude: Double(lng) / 1e5))
            } else { lat += d }
            second.toggle(); shift = 0; value = 0
        }
        return out
    }
}

/// Seasons like "05/01-11/15" from the Forest Service.
enum TrailSeason {
    static func isOpen(_ dates: String?, on date: Date = Date(), calendar: Calendar = .current) -> Bool {
        guard let dates, !dates.isEmpty else { return true }
        let today = calendar.component(.month, from: date) * 100 + calendar.component(.day, from: date)
        var readable = false
        for part in dates.split(separator: ",") {
            let e = part.split(separator: "-").compactMap(monthDay)
            guard e.count == 2 else { continue }
            readable = true
            if e[0] <= e[1] ? (today >= e[0] && today <= e[1]) : (today >= e[0] || today <= e[1]) { return true }
        }
        return !readable
    }

    static func monthDay(_ s: Substring) -> Int? {
        let p = s.split(separator: "/").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard p.count == 2, (1...12).contains(p[0]), (1...31).contains(p[1]) else { return nil }
        return p[0] * 100 + p[1]
    }

    /// "May 1 to Nov 15"
    static func text(_ dates: String) -> String {
        let m = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]   // the app is English only
        return dates.split(separator: ",").map { part in
            let e = part.split(separator: "-").compactMap(monthDay)
            guard e.count == 2 else { return String(part) }
            return e.map { "\(m[$0 / 100 - 1]) \($0 % 100)" }.joined(separator: " to ")
        }.joined(separator: ", ")
    }
}

// MARK: - Search, filter and sort (pure, tested)

struct TrailQuery {
    var kind: RideKind = .mtb
    var style: TrailStyle?
    var sort: TrailSort = .nearest
    var text = ""
    /// Miles from the origin; nil = all of California.
    var within: Double? = 25
    var origin: CLLocationCoordinate2D = CATrailStore.chico

    func run(_ all: [CATrailStore.Entry]) -> [CATrailStore.Entry] {
        let t = text.trimmingCharacters(in: .whitespaces)
        var hits: [(CATrailStore.Entry, Double)] = []
        for e in all where e.trail.allows(kind) {
            if let style, !e.trail.has(style, kind) { continue }
            let d = e.miles(from: origin)
            if t.isEmpty {
                if let within, d > within { continue }
            } else if !e.matches(t) { continue }      // a name search looks everywhere
            hits.append((e, d))
        }
        func by(_ v: @escaping (CATrail) -> Double) -> [CATrailStore.Entry] {
            hits.sorted { a, b in
                let x = v(a.0.trail), y = v(b.0.trail)
                return x != y ? x > y : a.1 < b.1
            }.map(\.0)
        }
        switch sort {
        case .nearest: return hits.sorted { $0.1 < $1.1 }.map(\.0)
        case .name: return hits.sorted { $0.0.trail.name.localizedStandardCompare($1.0.trail.name) == .orderedAscending }.map(\.0)
        case .longest: return by { $0.miles }
        case .twistiest: return by { Double($0.hairpins) }
        case .steepest: return by { $0.steep ?? -1 }
        case .descent: return by { Double(max($0.drop ?? -1, $0.climb ?? -1)) }
        case .hardest: return by { Double($0.tech ?? 0) * 1000 + ($0.steep ?? 0) }
        }
    }
}

@MainActor
@Observable
final class CATrailStore {
    static let shared = CATrailStore()
    nonisolated static let chico = CLLocationCoordinate2D(latitude: 39.7285, longitude: -121.8375)

    /// A trail with its box and first line worked out once.
    struct Entry: Identifiable {
        let trail: CATrail
        let south: Double, north: Double, west: Double, east: Double
        let start: CLLocationCoordinate2D
        var id: String { trail.id }

        init?(_ t: CATrail) {
            let pts = t.coordinates.flatMap { $0 }
            guard let f = pts.first else { return nil }
            var s = f.latitude, n = s, w = f.longitude, e = w
            for p in pts { s = min(s, p.latitude); n = max(n, p.latitude); w = min(w, p.longitude); e = max(e, p.longitude) }
            trail = t; south = s; north = n; west = w; east = e; start = f
        }

        /// Miles to the nearest edge of the trail's box, so a long trail that passes close by counts as close.
        func miles(from c: CLLocationCoordinate2D) -> Double {
            let dy = max(0, max(south - c.latitude, c.latitude - north)) * 69.05
            let dx = max(0, max(west - c.longitude, c.longitude - east)) * 69.17 * cos(c.latitude * .pi / 180)
            return hypot(dx, dy)
        }

        func overlaps(south s: Double, north n: Double, west w: Double, east e: Double) -> Bool {
            !(north < s || south > n || east < w || west > e)
        }

        func matches(_ q: String) -> Bool {
            trail.name.localizedCaseInsensitiveContains(q) || (trail.park ?? "").localizedCaseInsensitiveContains(q)
                || trail.town.localizedCaseInsensitiveContains(q) || (trail.alt ?? []).contains { $0.localizedCaseInsensitiveContains(q) }
        }
    }

    private(set) var entries: [Entry] = []
    private(set) var parks: [BikePark] = []
    private(set) var built = ""
    private(set) var loaded = false
    @ObservationIgnored private var byID: [String: Int] = [:]
    @ObservationIgnored private var loading: Task<Void, Never>?
    @ObservationIgnored private var nearCache: (key: String, trails: [BikeTrail])?

    /// Reads the file off the main thread, once.
    func load() async {
        if loaded { return }
        if loading == nil {
            loading = Task {
                let (es, ps, day) = await Task.detached(priority: .userInitiated) {
                    let f = CATrailFile.load()
                    return (f.trails.compactMap(Entry.init), f.parks, f.built)
                }.value
                entries = es; parks = ps; built = day
                byID = Dictionary(es.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { a, _ in a })
                loaded = true
                #if DEBUG
                print("SpeedWatch CATRAILS trails=\(es.count) mtb=\(es.filter { $0.trail.hasBikes }.count) dirt=\(es.filter { $0.trail.hasDirt }.count) parks=\(ps.count)")
                fflush(stdout)
                #endif
            }
        }
        await loading?.value
    }

    func entry(_ id: String) -> Entry? { byID[id].map { entries[$0] } }

    /// Trails around a point, for the ride recorder and coach. Kept until the rider moves about a mile.
    func trails(around lat: Double, _ lng: Double) -> [BikeTrail] {
        let key = "\(Int((lat * 60).rounded()))/\(Int((lng * 60).rounded()))/\(entries.count)"
        if let c = nearCache, c.key == key { return c.trails }
        let r = 0.05
        let t = entries.filter { $0.trail.hasBikes && $0.overlaps(south: lat - r, north: lat + r, west: lng - r, east: lng + r) }.map(\.trail.asBikeTrail)
        nearCache = (key, t)
        return t
    }

    /// Every trail a finished ride could have touched.
    func trails(touching pts: [[Double]]) -> [BikeTrail] {
        guard let s = pts.map({ $0[0] }).min(), let n = pts.map({ $0[0] }).max(),
              let w = pts.map({ $0[1] }).min(), let e = pts.map({ $0[1] }).max() else { return [] }
        return entries.filter { $0.overlaps(south: s, north: n, west: w, east: e) }.map(\.trail.asBikeTrail)
    }
}

/// UCSC's own network plus the statewide list, for rides and reviews.
@MainActor
enum RideTrails {
    static func around(_ lat: Double, _ lng: Double) -> [BikeTrail] {
        BikeRideMath.inArea([lat, lng]) ? BikeStore.shared.network.trails : CATrailStore.shared.trails(around: lat, lng)
    }
    static func touching(_ pts: [[Double]]) -> [BikeTrail] {
        let ucsc = pts.contains(where: BikeRideMath.inArea) ? BikeStore.shared.network.trails : []
        return ucsc + CATrailStore.shared.trails(touching: pts)
    }
    static func find(_ id: String) -> BikeTrail? {
        BikeStore.shared.trail(id) ?? CATrailStore.shared.entry(id)?.trail.asBikeTrail
    }
}
