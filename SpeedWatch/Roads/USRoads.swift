import CoreLocation
import Foundation

/// Backroads anywhere in the US, found and measured from US government map
/// data by tools/usroads. The list is private: the country is cut into 1°
/// squares kept on our server, and a signed-in app can get the squares near
/// the driver, up to a daily limit (supabase/migrations/0020_us_roads.sql).
enum USRoads {
    static let bucket = "usroads"

    /// index.json, as built by tools/usroads. Only read by CI, from disk.
    struct Index: Decodable {
        var tiles: [String: Entry]
        struct Entry: Decodable {
            var count: Int, hash: String
            init(from d: Decoder) throws {
                var c = try d.unkeyedContainer()
                count = try c.decode(Int.self)
                hash = try c.decode(String.self)
            }
        }
    }

    /// One road as published. Short keys keep the download small.
    struct Row: Decodable {
        var id: String, n: String, w: String, c: String, st: String
        var ref: String?
        var mi: Double
        var s: [String: Int]            // 0–100 fit per mood
        var g: String                   // encoded line
        var cpm, tpm, spm: Double?      // corners, tight corners, sweepers per mile
        var up, top: Double?            // feet
        var srf: String                 // paved, likely (paved), part, unpaved, unknown
        var tr, v, jpm, tree: Double?   // traffic 1–5, views 0–1, junctions per mile, tree cover
        var park: String?
        var loop: Int?
        var pk: Double?                 // corners per mile over the twistiest six miles
        var ow: Int?                    // one-way for most of it
        var season: String?             // dates a forest road is open, like "04/01-11/30"
    }
    struct Tile: Decodable { var v: Int; var roads: [Row] }

    /// Names of the squares that a circle touches.
    static func squares(around o: CLLocationCoordinate2D, radiusMi: Double) -> [String] {
        let dLat = radiusMi / 69, dLon = radiusMi / (69 * max(0.2, cos(o.latitude * .pi / 180)))
        var out: [String] = []
        for lat in Int(floor(o.latitude - dLat))...Int(floor(o.latitude + dLat)) {
            for lon in Int(floor(o.longitude - dLon))...Int(floor(o.longitude + dLon)) { out.append("\(lat)_\(lon)") }
        }
        return out
    }

    /// Straight-line miles, good to well under 1% at these distances.
    static func miles(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        let k = cos((a.latitude + b.latitude) / 2 * .pi / 180)
        let x = (a.longitude - b.longitude) * k * 69.172, y = (a.latitude - b.latitude) * 68.94
        return (x * x + y * y).squareRoot()
    }

    /// Google's encoded polyline, five decimals.
    static func decodeLine(_ s: String) -> [[Double]] {
        var out: [[Double]] = [], lat = 0, lon = 0
        var it = s.utf8.makeIterator()
        func next() -> Int? {
            var r = 0, shift = 0
            while let c = it.next() {
                let b = Int(c) - 63
                r |= (b & 31) << shift
                shift += 5
                if b < 32 { return r & 1 == 1 ? ~(r >> 1) : r >> 1 }
                if shift > 40 { return nil }
            }
            return nil
        }
        while let a = next(), let b = next() {
            lat += a; lon += b
            out.append([Double(lat) / 1e5, Double(lon) / 1e5])
        }
        return out
    }

    static func road(_ r: Row) -> AreaRoad {
        func rate(_ x: Double) -> Int { min(5, max(1, Int(x.rounded()))) }
        let cpm = r.cpm ?? 0, spm = r.spm ?? 0, traffic = rate(r.tr ?? 2)
        let moods = RoadMood.allCases.filter { (r.s[$0.rawValue] ?? 0) >= 40 }
        var bits: [String] = []
        if r.loop != nil { bits.append(String(format: "A %.0f-mile loop.", r.mi)) }
        if cpm >= 1 { bits.append(String(format: "About %.0f corners a mile.", cpm)) }
        if let pk = r.pk { bits.append(String(format: "The twistiest six miles have about %.0f a mile.", pk)) }
        if let up = r.up, let top = r.top, up >= 300 {
            bits.append("Climbs about \(Int(up / 50) * 50) ft, up to \(Int(top / 50) * 50) ft.")
        }
        if (r.tree ?? 0) >= 0.6 { bits.append("Mostly under trees.") }
        if let p = r.park { bits.append("In \(p).") }
        var cautions: [String] = []
        switch r.srf {
        case "unpaved": cautions.append("Unpaved, going by government road records")
        case "part": cautions.append("Partly unpaved, going by government road records")
        case "likely": cautions.append("Probably paved, but no record says so")
        case "unknown": cautions.append("Surface unknown: no record says if it's paved or dirt")
        default: break
        }
        if r.ow != nil { cautions.append("Listed as one-way. Follow the signs for direction") }
        if let open = r.season { cautions.append("Seasonal road. Listed as open \(open)") }
        cautions.append("Some stretches could be private or gated. Turn back at gates and signs")
        if (r.top ?? 0) >= 7000 { cautions.append("High road: check that it's open in winter") }
        return AreaRoad(
            id: r.id, name: r.n, segment: [r.ref, r.w].compactMap { $0 }.joined(separator: " · "), region: "\(r.c), \(r.st)",
            moods: moods, twisty: rate(1 + max(cpm, 0.9 * (r.pk ?? 0)) / 3.2), flow: rate(1 + min(spm / 1.8, 1) * 4 - ((r.jpm ?? 0) > 5 ? 1 : 0)),
            views: rate(1 + (r.v ?? 0) * 4), traffic: traffic, peds: 3, bikes: 3, remote: 3, night: .ok,
            note: bits.isEmpty ? "A backroad found on the map." : bits.joined(separator: " "),
            cautions: cautions, best: "", line: r.id, lengthMi: r.mi, drive: nil,
            found: .init(scores: r.s, state: r.st, surface: r.srf, loop: r.loop != nil))
    }

    static func shape(_ r: Row) -> DriveShape {
        DriveShape(lengthMi: r.mi, cornersPerMile: r.cpm ?? 0, tightPerMile: r.tpm ?? 0, sweepersPerMile: r.spm ?? 0,
                   climbFt: r.up, topFt: r.top)
    }
}

/// Downloads and keeps the squares. Files stay on the phone until a newer
/// version is published, so roads you've loaded work with no signal.
actor RoadSquares {
    static let shared = RoadSquares()
    struct Loaded: Sendable { var roads: [AreaRoad]; var shapes: [String: DriveShape]; var lines: [String: RoadGeometry] }
    /// `failed`: something couldn't be downloaded. `limited`: the daily limit is used up.
    struct Result: Sendable { var squares: [String: Loaded]; var failed: Bool; var limited: Bool }
    /// What the server allowed: the version of each square that has roads.
    struct Grant: Sendable, Equatable { var hashes: [String: String]; var limited: Bool }

    /// Where the squares come from: our server, or a folder in CI.
    struct Source: Sendable {
        var ask: @Sendable ([String]) async throws -> Grant
        var fetch: @Sendable (String) async throws -> Data

        static let server = Source(
            ask: { try RoadSquares.grant(try await Supabase.shared.roadSquares($0)) },
            fetch: { try await Supabase.shared.downloadRoadSquare($0) })

        static func folder(_ dir: URL) -> Source {
            Source(ask: { names in
                let ix = try JSONDecoder().decode(USRoads.Index.self, from: Data(contentsOf: dir.appending(path: "index.json")))
                return Grant(hashes: ix.tiles.filter { names.contains($0.key) }.mapValues(\.hash), limited: false)
            }, fetch: { try Data(contentsOf: dir.appending(path: $0 + ".json")) })
        }
    }

    private var known: [String: (hash: String?, at: Date)] = [:]
    private var fetching: [String: Task<Loaded?, Never>] = [:]
    private let folder: URL
    private let source: Source

    init(folder: URL = URL.applicationSupportDirectory.appending(path: "usroads"), source: Source? = nil) {
        self.folder = folder
        var from = source ?? .server
        #if DEBUG
        // CI tries files before they're uploaded.
        if source == nil, let s = UserDefaults.standard.string(forKey: "SWRoadsURL"), let u = URL(string: s) { from = .folder(u) }
        #endif
        self.source = from
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Not in caches, which iOS empties when space runs low: these are for places with no signal.
        // They can be downloaded again, so they stay out of backups.
        var keep = URLResourceValues()
        keep.isExcludedFromBackup = true
        var f = folder
        try? f.setResourceValues(keep)
    }

    /// Reads the server's answer: {"squares": {"34_-118": {"hash": "...", "roads": 120}}, "limited": false}
    static func grant(_ data: Data) throws -> Grant {
        struct Answer: Decodable {
            struct Square: Decodable { var hash: String }
            var squares: [String: Square]
            var limited: Bool
        }
        let a = try JSONDecoder().decode(Answer.self, from: data)
        return Grant(hashes: a.squares.mapValues(\.hash), limited: a.limited)
    }

    /// The squares asked for, from the phone where they're current. What
    /// couldn't be downloaded is left out, or an older copy is used.
    func load(_ names: [String]) async -> Result {
        var failed = false, limited = false
        let ask = names.filter { n in known[n].map { Date().timeIntervalSince($0.at) > 86_400 } ?? true }
        if !ask.isEmpty {
            do {
                let g = try await Task { [source] in try await source.ask(ask) }.value
                limited = g.limited
                for n in ask {
                    if let h = g.hashes[n] { known[n] = (h, Date()) }
                    else if !g.limited { known[n] = (nil, Date()) }        // no roads there
                }
            } catch { failed = true }
        }
        var out: [String: Loaded] = [:]
        var fetches: [(name: String, hash: String)] = []
        for name in names {
            let old = saved(name)
            guard let k = known[name] else {
                // Offline, or over the limit: use whatever was saved before.
                if let old, let l = Self.parse(old.data) { out[name] = l }
                continue
            }
            guard let hash = k.hash else { out[name] = Loaded(roads: [], shapes: [:], lines: [:]); continue }
            if let old, old.hash == hash, let l = Self.parse(old.data) { out[name] = l; continue }
            fetches.append((name, hash))
        }
        // All at once: one by one, a busy area can take ten seconds or more.
        let got = await withTaskGroup(of: (String, Loaded?).self) { group -> [String: Loaded] in
            for f in fetches { group.addTask { (f.name, await self.fetch(f.name, hash: f.hash)) } }
            var done: [String: Loaded] = [:]
            for await (name, l) in group { done[name] = l }
            return done
        }
        for f in fetches {
            if let l = got[f.name] { out[f.name] = l; continue }
            failed = true
            if let old = saved(f.name), let l = Self.parse(old.data) { out[f.name] = l }
        }
        return Result(squares: out, failed: failed, limited: limited)
    }

    /// Downloads and saves one square. Changing the mood or leaving the page
    /// doesn't stop it, so nothing is downloaded twice.
    private func fetch(_ name: String, hash: String) async -> Loaded? {
        if let t = fetching[name] { return await t.value }
        let t = Task.detached { [source, folder] () -> Loaded? in
            guard let data = try? await source.fetch(name), let l = Self.parse(data) else { return nil }
            let new = "\(name).\(hash).json"
            let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            for f in files where f.lastPathComponent.hasPrefix(name + ".") && f.lastPathComponent != new { try? FileManager.default.removeItem(at: f) }
            try? data.write(to: folder.appending(path: new), options: .atomic)
            return l
        }
        fetching[name] = t
        defer { fetching[name] = nil }
        return await t.value
    }

    private func saved(_ name: String) -> (url: URL, hash: String, data: Data)? {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        guard let f = files.first(where: { $0.lastPathComponent.hasPrefix(name + ".") }), let d = try? Data(contentsOf: f) else { return nil }
        return (f, String(f.deletingPathExtension().lastPathComponent.dropFirst(name.count + 1)), d)
    }

    static func parse(_ data: Data) -> Loaded? {
        guard let t = try? JSONDecoder().decode(USRoads.Tile.self, from: data) else { return nil }
        var l = Loaded(roads: [], shapes: [:], lines: [:])
        for r in t.roads {
            let pts = USRoads.decodeLine(r.g)
            guard pts.count > 1 else { continue }
            l.roads.append(USRoads.road(r))
            l.shapes[r.id] = USRoads.shape(r)
            l.lines[r.id] = RoadGeometry(points: pts, source: "US Census Bureau and USGS", derivedAt: .distantPast)
        }
        return l
    }
}
