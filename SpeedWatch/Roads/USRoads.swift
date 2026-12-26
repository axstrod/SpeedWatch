import CoreLocation
import Foundation

/// Backroads anywhere in the US, found and measured from open map data by
/// tools/usroads. The country is cut into 1° squares; the app downloads only
/// the squares near you and keeps them for offline use.
enum USRoads {
    /// Where the squares are published. DEBUG builds can point somewhere else.
    static var base: URL {
        #if DEBUG
        if let s = UserDefaults.standard.string(forKey: "SWRoadsURL"), let u = URL(string: s) { return u }
        #endif
        return URL(string: "https://roads.curvecrew.com/v1/")!
    }

    struct Index: Decodable {
        var v: Int
        var asOf: String
        /// "34_-118": [number of roads, hash of the file]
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
        var srf: String                 // paved, part, unpaved, unknown
        var tr, v, jpm, tree: Double?   // traffic 1–5, views 0–1, junctions per mile, tree cover
        var gate: Int?
        var byway, park: String?
        var loop: Int?
        var pk: Double?                 // corners per mile over the twistiest six miles
        var ow, permit, hours: Int?     // one-way, needs a pass, closed at certain times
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
        if let b = r.byway { bits.append("Part of \(b).") }
        if let p = r.park { bits.append("In \(p).") }
        var cautions: [String] = []
        switch r.srf {
        case "unpaved": cautions.append("Unpaved, going by the map")
        case "part": cautions.append("Partly unpaved, going by the map")
        case "unknown": cautions.append("The map doesn't record what the surface is like")
        default: break
        }
        if r.ow != nil { cautions.append("One-way: drawn in the direction of travel") }
        if r.permit != nil { cautions.append("You may need a pass, permit or timed entry") }
        if r.hours != nil { cautions.append("Closed at certain times or seasons, going by the map") }
        if (r.gate ?? 0) > 0 { cautions.append("The map shows a gate on this road, so it may be closed at times") }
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
    struct Result: Sendable { var squares: [String: Loaded]; var failed: Bool }

    private var index: (Date, USRoads.Index)?
    private let folder: URL
    private let fetch: @Sendable (URL) async throws -> Data

    init(folder: URL = URL.cachesDirectory.appending(path: "usroads"), fetch: (@Sendable (URL) async throws -> Data)? = nil) {
        self.folder = folder
        self.fetch = fetch ?? { url in
            #if DEBUG
            if url.isFileURL { return try Data(contentsOf: url) }     // CI tries files before they're published
            #endif
            var req = URLRequest(url: url)
            req.timeoutInterval = 20
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            return data
        }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    /// The squares asked for, from the phone where they're current. `failed`
    /// means something couldn't be downloaded; what could be is still there.
    func load(_ names: [String]) async -> Result {
        var failed = false
        let ix = await currentIndex()
        var out: [String: Loaded] = [:]
        for name in names {
            guard let ix else {
                // Offline with no index: use whatever was saved before.
                failed = true
                if let d = saved(name)?.data, let l = Self.parse(d) { out[name] = l }
                continue
            }
            guard let e = ix.tiles[name] else { out[name] = Loaded(roads: [], shapes: [:], lines: [:]); continue }
            let old = saved(name)
            if let old, old.hash == e.hash, let l = Self.parse(old.data) { out[name] = l; continue }
            do {
                let data = try await fetch(USRoads.base.appending(path: name + ".json"))
                guard let l = Self.parse(data) else { throw URLError(.cannotDecodeContentData) }
                if let old { try? FileManager.default.removeItem(at: old.url) }
                try? data.write(to: folder.appending(path: "\(name).\(e.hash).json"), options: .atomic)
                out[name] = l
            } catch {
                failed = true
                if let old, let l = Self.parse(old.data) { out[name] = l }
            }
        }
        return Result(squares: out, failed: failed)
    }

    private func currentIndex() async -> USRoads.Index? {
        if let (at, ix) = index, Date().timeIntervalSince(at) < 86_400 { return ix }
        let file = folder.appending(path: "index.json")
        if let data = try? await fetch(USRoads.base.appending(path: "index.json")),
           let ix = try? JSONDecoder().decode(USRoads.Index.self, from: data) {
            try? data.write(to: file, options: .atomic)
            index = (Date(), ix)
            return ix
        }
        return (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(USRoads.Index.self, from: $0) }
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
            l.lines[r.id] = RoadGeometry(points: pts, source: "OpenStreetMap", derivedAt: .distantPast)
        }
        return l
    }
}
