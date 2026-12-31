import CoreLocation
import Foundation
import Observation

/// What someone is in the mood for.
enum RoadMood: String, CaseIterable, Identifiable, Codable {
    case calm, views, twisty, coast, redwoods, flowing, wine, quiet, lights
    var id: Self { self }

    var title: String {
        switch self {
        case .calm: "Calm & scenic"
        case .views: "Mountain roads with views"
        case .twisty: "Twisty & technical"
        case .coast: "Coast & water"
        case .redwoods: "Forest & shade"
        case .flowing: "Open & flowing"
        case .wine: "Wine country & farm roads"
        case .quiet: "Least traffic"
        case .lights: "Night views & city lights"
        }
    }

    var blurb: String {
        switch self {
        case .calm: "Easy curves and scenery. Good with passengers."
        case .views: "Climbs, ridgelines and summits with a payoff at the top."
        case .twisty: "Corners back to back. High focus, low speed."
        case .coast: "Ocean cliffs, beaches, bays and lakes."
        case .redwoods: "Cool, shaded roads under big trees."
        case .flowing: "Long open bends and few stops. Smooth, not fast."
        case .wine: "Vineyards, orchards, fields and ranch land."
        case .quiet: "The emptiest roads: little traffic, few people."
        case .lights: "Overlooks and roads that shine after dark."
        }
    }

    var icon: String {
        switch self {
        case .calm: "sun.horizon.fill"
        case .views: "mountain.2.fill"
        case .twisty: "point.topleft.down.to.point.bottomright.curvepath.fill"
        case .coast: "water.waves"
        case .redwoods: "tree.fill"
        case .flowing: "road.lanes.curved.right"
        case .wine: "leaf.fill"
        case .quiet: "moon.zzz.fill"
        case .lights: "building.2.fill"
        }
    }
}

/// One road in the Bay Area road finder (bayarea.roads.json). Trait values are
/// 1–5 ratings, not measurements; the line and its shape numbers are measured.
struct AreaRoad: Codable, Identifiable, Hashable {
    enum Night: String, Codable { case ok, gated, busy }
    let id: String
    var name: String
    var segment: String
    var region: String
    var moods: [RoadMood]
    var twisty: Int
    var flow: Int
    var views: Int
    var traffic: Int
    var peds: Int
    var bikes: Int
    var remote: Int
    var night: Night
    var note: String
    var cautions: [String]
    var best: String
    var line: String
    var lengthMi: Double
    var drive: String?
    /// Set for roads found from map data (USRoads). Their ratings are estimates,
    /// and people, cyclists, cell service and night access aren't known.
    var found: Found?

    struct Found: Codable, Hashable {
        var scores: [String: Int]     // 0–100 per mood
        var state: String
        var surface: String
        var loop: Bool
    }

    var inCalifornia: Bool { found.map { $0.state == "CA" } ?? true }

    var nightText: String {
        if found != nil { return "Night access isn't known. Park roads often close their gates." }
        switch night {
        case .ok: return traffic <= 2 && peds <= 2 ? "Quiet after dark. Watch for deer." : "Open after dark."
        case .gated: return "Park road: gates close at night."
        case .busy: return "Open after dark, but there's through traffic."
        }
    }

    /// Higher = better for a night drive with few cars and people.
    var nightScore: Double {
        guard night != .gated else { return -10 }
        return Double((6 - traffic) * 2 + (6 - peds) * 2) - (night == .busy ? 3 : 0)
    }
}

/// Roads by mood: the hand-rated Bay Area ones that ship with the app, plus the
/// roads found near wherever you're looking (USRoads), loaded as needed.
@MainActor
@Observable
final class BayAreaRoads {
    static let shared = BayAreaRoads()
    static let perMood = 20

    struct File: Codable { var asOf: String; var source: String; var roads: [AreaRoad] }

    private(set) var roads: [AreaRoad] = []
    private(set) var geometry: [String: RoadGeometry] = [:]
    private(set) var shapes: [String: DriveShape] = [:]
    private(set) var asOf = ""
    var loading: Bool { loads > 0 }
    private var loads = 0
    /// The last download didn't finish: some roads nearby may be missing.
    private(set) var loadFailed = false
    /// Today's limit on new places is used up.
    private(set) var loadLimited = false
    @ObservationIgnored private var squares: Set<String> = []
    @ObservationIgnored private var distances: (from: CLLocationCoordinate2D, miles: [String: Double])?
    @ObservationIgnored private var handFit: [RoadMood: [String: Double]] = [:]
    /// What everyone sees without Premium: the same five roads per mood
    /// (bayarea.preview.json, the list the website's demo shows too).
    private(set) var previews: [String: [String]] = [:]

    private struct PreviewFile: Codable { var moods: [String: [String]] }

    init(bundle: Bundle = .main) {
        let dec = RoadStore.decoder
        if let url = bundle.url(forResource: "bayarea.roads", withExtension: "json"), let data = try? Data(contentsOf: url) {
            do {
                let f = try dec.decode(File.self, from: data)
                roads = f.roads
                asOf = f.asOf
            } catch { print("SpeedWatch: bayarea.roads.json failed: \(error)"); fflush(stdout) }
        }
        if let url = bundle.url(forResource: "bayarea.preview", withExtension: "json"), let data = try? Data(contentsOf: url),
           let f = try? JSONDecoder().decode(PreviewFile.self, from: data) { previews = f.moods }
        for name in ["roads.geometry", "drives.geometry", "bayarea.geometry"] {
            guard let url = bundle.url(forResource: name, withExtension: "json"), let data = try? Data(contentsOf: url) else { continue }
            if let g = try? dec.decode(RoadStore.GeometryFile.self, from: data) {
                for (k, v) in g.roads where roads.contains(where: { $0.line == k }) { geometry[k] = v }
            }
        }
        for r in roads { if let g = geometry[r.line], g.points.count > 2 { shapes[r.id] = DriveShape(geometry: g) } }
        print("SpeedWatch: BayAreaRoads loaded \(roads.count) roads, \(shapes.count) with lines"); fflush(stdout)
    }

    init(roads: [AreaRoad], geometry: [String: RoadGeometry] = [:]) {
        self.roads = roads
        self.geometry = geometry
        for r in roads { if let g = geometry[r.line], g.points.count > 2 { shapes[r.id] = DriveShape(geometry: g) } }
    }

    var regions: [String] {
        let order = ["Marin", "Sonoma", "Napa", "Solano", "East Bay", "San Francisco", "Peninsula", "South Bay", "Santa Cruz Mtns"]
        let have = Set(roads.filter { $0.found == nil }.map(\.region))
        return order.filter(have.contains) + have.subtracting(order).sorted()
    }

    func road(_ id: String) -> AreaRoad? { roads.first { $0.id == id } }
    func line(_ r: AreaRoad) -> [CLLocationCoordinate2D] { geometry[r.line]?.coordinates ?? [] }
    func start(_ r: AreaRoad) -> CLLocationCoordinate2D? { line(r).first }

    func distanceMi(_ r: AreaRoad, from o: CLLocationCoordinate2D) -> Double? {
        if let d = distances, USRoads.miles(d.from, o) < 0.1 {
            if let mi = d.miles[r.id] { return mi }
        } else {
            distances = (o, [:])
        }
        guard let pts = geometry[r.line]?.points, !pts.isEmpty else { return nil }
        let step = max(1, pts.count / 40)
        let mi = stride(from: 0, to: pts.count, by: step)
            .map { USRoads.miles(o, .init(latitude: pts[$0][0], longitude: pts[$0][1])) }.min()
        distances?.miles[r.id] = mi
        return mi
    }

    /// How well a road fits a mood (higher is better). Ratings first, then the measured shape.
    func fit(_ r: AreaRoad, _ m: RoadMood) -> Double {
        let s = shapes[r.id]
        let t = Double(r.twisty), f = Double(r.flow), v = Double(r.views), tr = Double(r.traffic)
        let p = Double(r.peds), b = Double(r.bikes), rm = Double(r.remote)
        switch m {
        case .calm: return v * 2 + f - t * 0.8 - tr * 0.6 - b * 0.3
        case .views: return v * 3 + (s?.climbFt ?? 0) / 800 + t * 0.3
        case .twisty: return t * 3 + min(s?.cornersPerMile ?? 0, 30) / 6 - tr * 0.5
        case .coast: return v * 2 + f * 0.5 - tr * 0.5
        case .redwoods: return v + f * 0.5 - tr * 0.5 + t * 0.3
        case .flowing: return f * 3 - tr - t * 0.5 + min(s?.sweepersPerMile ?? 0, 10) / 3
        case .wine: return v * 1.5 + f - tr * 0.7
        case .quiet: return (6 - tr) * 2 + (6 - p) + (6 - b) + rm * 0.5
        case .lights: return v * 2 - p * 0.3 + (r.night == .gated ? -10 : 0)
        }
    }

    /// Up to 20 roads for a mood (all of them with `all`), best fit first, in one region or everywhere.
    func roads(for m: RoadMood, region: String? = nil, all: Bool = false) -> [AreaRoad] {
        let list = roads.filter { $0.moods.contains(m) && (region == nil || $0.region == region) }
            .sorted { fit($0, m) > fit($1, m) }
        return all ? list : Array(list.prefix(Self.perMood))
    }

    // MARK: Near you

    /// Where the mood list is centered when that isn't the phone's location.
    var lookingFrom: CLLocationCoordinate2D?

    static let radii: [Double] = [25, 50, 100]

    /// Where found roads come from. Tests put their own here.
    @ObservationIgnored var store = RoadSquares.shared

    /// Gets enough roads for a mood: 50 miles around, and 100 only when that was
    /// asked for or fewer than ten fit. Most lists need about a third of the download.
    func load(for m: RoadMood, near o: CLLocationCoordinate2D, radiusMi: Double) async {
        loadFailed = false
        loadLimited = false
        await load(near: o, radiusMi: 50)
        guard !Task.isCancelled, !loadFailed, !loadLimited else { return }
        if radiusMi > 50 || nearby(m, from: o, radiusMi: 50).radiusMi > 50 { await load(near: o, radiusMi: 100) }
    }

    /// Gets the found roads around a spot, from the phone or the network.
    func load(near o: CLLocationCoordinate2D, radiusMi: Double) async {
        let want = USRoads.squares(around: o, radiusMi: radiusMi).filter { !squares.contains($0) }
        guard !want.isEmpty else { return }
        loads += 1
        defer { loads -= 1 }
        let start = Date()
        let got = await store.load(want)
        guard !Task.isCancelled else { return }
        loadFailed = got.failed
        loadLimited = got.limited
        for (name, l) in got.squares {
            add(l)
            if !got.failed && !got.limited { squares.insert(name) }
        }
        print("SpeedWatch USROADS squares=\(got.squares.count) failed=\(got.failed) limited=\(got.limited) roads=\(roads.count) seconds=\(String(format: "%.1f", Date().timeIntervalSince(start)))"); fflush(stdout)
    }

    func add(_ l: RoadSquares.Loaded) {
        let have = Set(roads.map(\.id))
        geometry.merge(l.lines) { a, _ in a }
        shapes.merge(l.shapes) { a, _ in a }
        roads += l.roads.filter { !have.contains($0.id) }
    }

    /// 0–100 for ordering hand-rated and found roads together. Hand-rated ones
    /// spread over 55–95 by how they rank within the mood.
    func match(_ r: AreaRoad, _ m: RoadMood) -> Double {
        if let f = r.found { return Double(f.scores[m.rawValue] ?? 0) }
        if handFit[m] == nil {
            let order = roads.filter { $0.found == nil && $0.moods.contains(m) }.sorted { fit($0, m) > fit($1, m) }
            let n = Double(max(1, order.count - 1))
            handFit[m] = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1.id, 95 - 40 * Double($0) / n) })
        }
        return handFit[m]?[r.id] ?? 0
    }

    struct Nearby { var roads: [AreaRoad]; var total: Int; var radiusMi: Double }

    /// Roads for a mood around a spot, best first, with closer ones ahead of
    /// farther ones of the same quality. Looks farther out only when there are
    /// fewer than ten inside the radius.
    func nearby(_ m: RoadMood, from o: CLLocationCoordinate2D, radiusMi: Double, region: String? = nil, unpaved: Bool = false, all: Bool = false) -> Nearby {
        let near: [(road: AreaRoad, mi: Double)] = roads.compactMap { r in
            guard r.moods.contains(m) || match(r, m) >= 28, region == nil || r.region == region,
                  unpaved || r.found?.surface != "unpaved", let d = distanceMi(r, from: o) else { return nil }
            return (r, d)
        }
        var reach = radiusMi
        // Good fits first. In flat country, take the gentler fits close by
        // before sending someone a hundred miles away.
        var pool = near.filter { $0.road.moods.contains(m) }
        if pool.filter({ $0.mi <= reach }).count < 10 { pool = near }
        var inside = pool.filter { $0.mi <= reach }
        for wider in Self.radii where inside.count < 10 && wider > reach {
            reach = wider
            inside = pool.filter { $0.mi <= reach }
        }
        let ranked = inside.map { ($0.road, match($0.road, m) - $0.mi * 0.25) }.sorted { $0.1 > $1.1 }.map { $0.0 }
        return Nearby(roads: all ? ranked : Array(ranked.prefix(Self.perMood)), total: ranked.count, radiusMi: reach)
    }

    /// The two moods with the most roads nearby, for places where this one has few.
    func betterMoods(than m: RoadMood, near o: CLLocationCoordinate2D) -> [(mood: RoadMood, count: Int)] {
        let close = roads.filter { $0.found?.surface != "unpaved" && (distanceMi($0, from: o) ?? .infinity) <= 50 }
        var out: [(mood: RoadMood, count: Int)] = []
        for k in RoadMood.allCases where k != m {
            let n = close.filter { $0.moods.contains(k) }.count
            if n >= 10 { out.append((mood: k, count: n)) }
        }
        out.sort { $0.count > $1.count }
        return Array(out.prefix(2))
    }

    /// The five roads everyone gets for a mood: the website's five around the
    /// Bay Area, the best five nearby everywhere else.
    func free(for m: RoadMood, near o: CLLocationCoordinate2D) -> [AreaRoad] {
        let bay = preview(for: m)
        if bay.contains(where: { (distanceMi($0, from: o) ?? .infinity) < 60 }) { return bay }
        // Nothing yet (still loading, or no signal) is better than roads in another state.
        return Array(nearby(m, from: o, radiusMi: 50).roads.prefix(5))
    }

    func isFree(_ r: AreaRoad, near o: CLLocationCoordinate2D) -> Bool {
        isPreview(r.id) || RoadMood.allCases.contains { m in free(for: m, near: o).contains { $0.id == r.id } }
    }

    /// The five free roads for a mood, in the website's order.
    func preview(for m: RoadMood) -> [AreaRoad] { (previews[m.rawValue] ?? []).compactMap { road($0) } }

    /// Can this road be opened without Premium?
    func isPreview(_ id: String) -> Bool { previews.values.contains { $0.contains(id) } }

    func count(_ m: RoadMood, region: String? = nil) -> Int {
        roads.filter { $0.moods.contains(m) && (region == nil || $0.region == region) }.count
    }
}

// MARK: - Plain-language matching (works offline; the AI builds on it)

/// Turns "fast, windy roads with minimal traffic and few pedestrians at night"
/// into weights over the road ratings. Used for the offline answer and to pick
/// the candidates the AI sees.
struct RoadQuery: Equatable {
    var twisty = 0.0, flow = 0.0, views = 0.0, traffic = 0.0, peds = 0.0, bikes = 0.0, remote = 0.0
    var moods: Set<RoadMood> = []
    var regions: Set<String> = []
    var night = false
    var maxMi: Double?
    var understood: [String] = []

    private static let regionWords: [(String, String)] = [
        ("marin", "Marin"), ("point reyes", "Marin"), ("tam", "Marin"), ("sonoma", "Sonoma"), ("healdsburg", "Sonoma"),
        ("napa", "Napa"), ("calistoga", "Napa"), ("solano", "Solano"), ("vacaville", "Solano"),
        ("east bay", "East Bay"), ("oakland", "East Bay"), ("berkeley", "East Bay"), ("livermore", "East Bay"),
        ("diablo", "East Bay"), ("contra costa", "East Bay"), ("alameda", "East Bay"), ("tri-valley", "East Bay"),
        ("san francisco", "San Francisco"), (" sf", "San Francisco"), ("the city", "San Francisco"),
        ("peninsula", "Peninsula"), ("half moon", "Peninsula"), ("woodside", "Peninsula"), ("san mateo", "Peninsula"),
        ("south bay", "South Bay"), ("san jose", "South Bay"), ("milpitas", "South Bay"), ("morgan hill", "South Bay"),
        ("gilroy", "South Bay"), ("santa cruz", "Santa Cruz Mtns"), ("los gatos", "Santa Cruz Mtns"), ("saratoga", "Santa Cruz Mtns"),
    ]

    static func parse(_ text: String) -> RoadQuery {
        let s = " " + text.lowercased() + " "
        var q = RoadQuery()
        func has(_ words: [String]) -> Bool { words.contains { s.contains($0) } }
        if has(["windy", "twist", "curv", "technical", "corner", "tight", "switchback", "hairpin", "winding", "bendy"]) {
            q.twisty += 3; q.understood.append("twisty")
        }
        if has(["fast", "quick", "flow", "sweep", "open road", "few stops", "no stops", "spirited", "highway"]) {
            q.flow += 3; q.understood.append("flowing, few stops")
        }
        if has(["scenic", "view", "vista", "pretty", "beautiful", "gorgeous", "overlook", "sunset", "photo"]) {
            q.views += 3; q.understood.append("views")
        }
        if has(["mountain", "summit", "climb", "ridge", "elevation", "peak", "hill"]) {
            q.views += 1.5; q.twisty += 1; q.moods.insert(.views); q.understood.append("mountains")
        }
        if has(["traffic", "empty", "quiet", "deserted", "no cars", "few cars", "alone", "nobody", "uncrowded", "crowd"]) {
            q.traffic -= 3; q.understood.append("little traffic")
        }
        if has(["pedestrian", "walker", "people", "hiker", "tourist"]) { q.peds -= 3; q.understood.append("few pedestrians") }
        if has(["cyclist", "bicycl", "bikes", "bikers", "riders"]) { q.bikes -= 3; q.understood.append("few cyclists") }
        if has(["remote", "middle of nowhere", "far out", "secluded", "back road", "backroad"]) { q.remote += 2; q.traffic -= 1; q.understood.append("remote") }
        if has(["night", "dark", "late", "evening", "midnight", "after work"]) { q.night = true; q.understood.append("at night") }
        if has(["city light", "lights", "skyline view", "city view"]) { q.moods.insert(.lights); q.views += 1; q.understood.append("city lights") }
        if has(["coast", "ocean", "beach", "sea ", "pacific", "cliff", "bay view"]) { q.moods.insert(.coast); q.understood.append("coast") }
        if has(["redwood", "forest", "trees", "shade", "woods"]) { q.moods.insert(.redwoods); q.understood.append("redwoods") }
        if has(["wine", "vineyard", "winery", "farm", "orchard", "ranch"]) { q.moods.insert(.wine); q.understood.append("wine country") }
        if has(["easy", "calm", "relax", "chill", "beginner", "passenger", "cruise", "mellow", "gentle", "date"]) {
            q.moods.insert(.calm); q.twisty -= 1.5; q.views += 1; q.understood.append("relaxed")
        }
        for (w, r) in regionWords where s.contains(w) { q.regions.insert(r) }
        if let m = s.range(of: #"within (\d+)\s*(mi|mile)"#, options: .regularExpression) {
            q.maxMi = Double(s[m].filter(\.isNumber))
        } else if has(["near me", "nearby", "close by", "close to me", "not far"]) {
            q.maxMi = 30
        }
        if q.night {   // a night drive only makes sense where it's open and quiet
            q.traffic -= 1; q.peds -= 1
        }
        return q
    }

    var isEmpty: Bool { understood.isEmpty && regions.isEmpty && maxMi == nil }

    func score(_ r: AreaRoad) -> Double {
        var x = twisty * Double(r.twisty) + flow * Double(r.flow) + views * Double(r.views)
            + traffic * Double(r.traffic) + peds * Double(r.peds) + bikes * Double(r.bikes) + remote * Double(r.remote)
        x += Double(moods.intersection(r.moods).count) * 6
        if night {
            x += r.night == .gated ? -100 : r.night == .busy ? -4 : 0
        }
        return x
    }

    /// Best matches, honouring region and distance limits.
    @MainActor
    func rank(_ catalog: BayAreaRoads, origin: CLLocationCoordinate2D?, limit: Int = 20) -> [AreaRoad] {
        // Without a distance in the question, stay within a day's drive of where they are.
        let reach = maxMi ?? 100
        let near = regions.isEmpty ? catalog.roads.filter { r in
            guard let origin else { return r.found == nil }
            return (catalog.distanceMi(r, from: origin) ?? .infinity) <= reach
        } : []
        return (regions.isEmpty ? near : catalog.roads.filter { $0.found == nil })
            .filter { regions.isEmpty || regions.contains($0.region) }
            .filter { r in
                guard let maxMi, let origin else { return true }
                return (catalog.distanceMi(r, from: origin) ?? .infinity) <= maxMi
            }
            .filter { !(night && $0.night == .gated) }
            .sorted { score($0) > score($1) }
            .prefix(limit).map { $0 }
    }

    /// Why a road matched: its two strongest fits for this request, then the road's own note,
    /// so each pick reads differently.
    static func why(_ r: AreaRoad, _ q: RoadQuery) -> String {
        var fits: [(Double, String)] = []
        if q.twisty > 0 { fits.append((Double(r.twisty) - 2.5, r.twisty >= 5 ? "corners back to back" : "plenty of corners")) }
        if q.flow > 0 { fits.append((Double(r.flow) - 2.5, r.flow >= 4 ? "long, open bends" : "a steady rhythm")) }
        if q.views != 0 { fits.append((Double(r.views) - 2.5, r.views >= 5 ? "huge views" : "good views")) }
        if q.traffic < 0 { fits.append((3.5 - Double(r.traffic), r.traffic <= 1 ? "almost no traffic" : "light traffic")) }
        // Nobody has counted people, cyclists or cell bars on a road found from map data.
        if r.found == nil {
            if q.peds < 0 { fits.append((3.5 - Double(r.peds), r.peds <= 1 ? "hardly anyone on foot" : "few pedestrians")) }
            if q.bikes < 0 { fits.append((3.5 - Double(r.bikes), r.bikes <= 1 ? "rarely any cyclists" : "fewer cyclists than most")) }
            if q.remote > 0 { fits.append((Double(r.remote) - 2.5, "properly remote")) }
        }
        let top = fits.filter { $0.0 > 0 }.sorted { $0.0 > $1.0 }.prefix(2).map(\.1)
        var lead = top.joined(separator: " and ")
        if !lead.isEmpty { lead = lead.prefix(1).uppercased() + lead.dropFirst() + ". " }
        return lead + r.note
    }
}
