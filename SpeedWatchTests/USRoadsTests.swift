import CoreLocation
import XCTest
@testable import SpeedWatch

@MainActor
final class USRoadsTests: XCTestCase {
    private let la = CLLocationCoordinate2D(latitude: 34.05, longitude: -118.24)
    private let sanJose = CLLocationCoordinate2D(latitude: 37.3382, longitude: -121.8863)

    /// Encodes a line the way tools/usroads does.
    private func encode(_ pts: [(Double, Double)]) -> String {
        var out = "", prev = (0, 0)
        for p in pts {
            let cur = (Int((p.0 * 1e5).rounded()), Int((p.1 * 1e5).rounded()))
            for d in [cur.0 - prev.0, cur.1 - prev.1] {
                var v = d < 0 ? ~(d << 1) : d << 1
                while v >= 0x20 { out.unicodeScalars.append(UnicodeScalar(UInt8((0x20 | (v & 0x1f)) + 63))); v >>= 5 }
                out.unicodeScalars.append(UnicodeScalar(UInt8(v + 63)))
            }
            prev = cur
        }
        return out
    }

    private func row(_ id: String, _ lat: Double, _ lon: Double, twisty: Int, surface: String = "paved", state: String = "CA") -> [String: Any] {
        ["id": id, "n": "Road \(id)", "w": "A to B", "c": "Los Angeles County", "st": state, "mi": 8.2,
         "s": ["twisty": twisty, "quiet": 20], "g": encode([(lat, lon), (lat + 0.02, lon + 0.01), (lat + 0.04, lon)]),
         "cpm": 12.4, "tpm": 3.0, "up": 1234, "top": 3456, "srf": surface, "tr": 1.3, "v": 0.8, "season": "04/01-11/30"]
    }

    private func tile(_ rows: [[String: Any]]) -> Data {
        try! JSONSerialization.data(withJSONObject: ["v": 1, "roads": rows])
    }

    private func catalog(_ rows: [[String: Any]]) throws -> BayAreaRoads {
        let c = BayAreaRoads()
        c.add(try XCTUnwrap(RoadSquares.parse(tile(rows))))
        return c
    }

    func testParsesARoad() throws {
        let l = try XCTUnwrap(RoadSquares.parse(tile([row("x", 34.2, -118.1, twisty: 80)])))
        let r = try XCTUnwrap(l.roads.first)
        XCTAssertEqual(r.region, "Los Angeles County, CA")
        XCTAssertEqual(r.moods, [.twisty], "a weak fit doesn't put a road in a mood")
        XCTAssertEqual(r.twisty, 5)
        XCTAssertEqual(l.shapes["x"]?.cornersPerMile, 12.4)
        XCTAssertTrue(r.note.contains("Climbs about 1200 ft, up to 3450 ft"), r.note)
        XCTAssertTrue(r.cautions.contains { $0.contains("04/01-11/30") })
        let p = try XCTUnwrap(l.lines["x"]?.coordinates)
        XCTAssertEqual(p.count, 3)
        XCTAssertEqual(p[2].latitude, 34.24, accuracy: 1e-5)
        XCTAssertEqual(p[1].longitude, -118.09, accuracy: 1e-5)
    }

    func testSouthernCaliforniaSeesOnlyRoadsNearby() throws {
        var rows = (0..<12).map { row("la\($0)", 34.2 + Double($0) * 0.02, -118.2, twisty: 60 + $0) }
        rows.append(row("texas", 30.3, -98.0, twisty: 100, state: "TX"))
        rows.append(row("dirt", 34.2, -118.2, twisty: 99, surface: "unpaved"))
        let c = try catalog(rows)
        let near = c.nearby(.twisty, from: la, radiusMi: 50)
        XCTAssertEqual(near.roads.count, 12)
        XCTAssertTrue(near.roads.allSatisfy { $0.id.hasPrefix("la") }, "no Bay Area, Texas or dirt roads")
        XCTAssertTrue(near.roads.allSatisfy { (c.distanceMi($0, from: la) ?? 999) <= 50 })
        XCTAssertTrue(c.nearby(.twisty, from: la, radiusMi: 50, unpaved: true).roads.contains { $0.id == "dirt" })
        // Free: five roads near Los Angeles, not the Bay Area five.
        let free = c.free(for: .twisty, near: la)
        XCTAssertEqual(free.count, 5)
        XCTAssertTrue(free.allSatisfy { $0.id.hasPrefix("la") })
        XCTAssertTrue(c.isFree(free[0], near: la))
        XCTAssertFalse(c.isFree(try XCTUnwrap(c.road("la0")), near: la))
        // Asking in words stays nearby too.
        let picks = RoadQuery.parse("twisty mountain road").rank(c, origin: la)
        XCTAssertFalse(picks.isEmpty)
        XCTAssertTrue(picks.allSatisfy { $0.found != nil && $0.id != "texas" })
        XCTAssertFalse(RoadQuery.why(picks[0], RoadQuery.parse("few pedestrians and cyclists")).contains("few"), "never claims what isn't known")
    }

    func testBayAreaKeepsItsRoads() {
        let c = BayAreaRoads()
        let near = c.nearby(.twisty, from: sanJose, radiusMi: 50)
        XCTAssertGreaterThanOrEqual(near.roads.count, 10)
        XCTAssertEqual(c.free(for: .twisty, near: sanJose).map(\.id), c.preview(for: .twisty).map(\.id))
    }

    func testLooksFartherOnlyWhenThereAreFewRoads() throws {
        let c = try catalog([row("far", 35.1, -118.2, twisty: 70)])       // about 72 miles away
        let near = c.nearby(.twisty, from: la, radiusMi: 25)
        XCTAssertEqual(near.roads.map(\.id), ["far"])
        XCTAssertEqual(near.radiusMi, 100)
    }

    func testSuggestsMoodsWithMoreRoads() throws {
        let c = try catalog((0..<12).map { row("r\($0)", 34.1 + Double($0) / 100, -118.2, twisty: 80) })
        XCTAssertEqual(c.betterMoods(than: .calm, near: la).map(\.mood), [.twisty])
        XCTAssertEqual(c.betterMoods(than: .calm, near: la).first?.count, 12)
        XCTAssertTrue(c.betterMoods(than: .twisty, near: la).isEmpty)
    }

    func testSquaresAroundASpot() {
        XCTAssertEqual(Set(USRoads.squares(around: la, radiusMi: 10)), ["33_-119", "34_-119"])
        XCTAssertTrue(USRoads.squares(around: .init(latitude: 34.5, longitude: -118.5), radiusMi: 5) == ["34_-119"])
    }

    func testReadsTheServersAnswer() throws {
        let g = try RoadSquares.grant(Data(#"{"squares":{"34_-119":{"hash":"abc","roads":3}},"limited":true}"#.utf8))
        XCTAssertEqual(g, .init(hashes: ["34_-119": "abc"], limited: true))
    }

    func testKeepsSquaresForOffline() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let data = tile([row("x", 34.2, -118.1, twisty: 80)])
        let online = RoadSquares(folder: folder, source: .init(
            ask: { _ in .init(hashes: ["34_-119": "abc"], limited: false) }, fetch: { _ in data }))
        let a = await online.load(["34_-119", "10_10"])
        XCTAssertFalse(a.failed)
        XCTAssertEqual(a.squares["34_-119"]?.roads.count, 1)
        XCTAssertEqual(a.squares["10_10"]?.roads.count, 0, "a square with no roads isn't an error")
        let offline = RoadSquares(folder: folder, source: .init(
            ask: { _ in throw URLError(.notConnectedToInternet) }, fetch: { _ in throw URLError(.notConnectedToInternet) }))
        let b = await offline.load(["34_-119", "35_-119"])
        XCTAssertTrue(b.failed)
        XCTAssertEqual(b.squares["34_-119"]?.roads.first?.id, "x", "saved squares work with no signal")
        XCTAssertNil(b.squares["35_-119"])
    }

    func testDailyLimitKeepsWhatYouHave() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let data = tile([row("x", 34.2, -118.1, twisty: 80)])
        let s = RoadSquares(folder: folder, source: .init(
            ask: { _ in .init(hashes: ["34_-119": "abc"], limited: true) }, fetch: { _ in data }))
        let got = await s.load(["34_-119", "40_-100"])
        XCTAssertTrue(got.limited)
        XCTAssertFalse(got.failed)
        XCTAssertEqual(got.squares["34_-119"]?.roads.count, 1)
        XCTAssertNil(got.squares["40_-100"], "not mistaken for a place without roads")
    }

    /// Counts what's asked for, and can be switched offline.
    private actor FakeServer {
        var asked: [[String]] = [], offline = false
        let tiles: [String: Data]
        init(_ tiles: [String: Data]) { self.tiles = tiles }
        func set(offline: Bool) { self.offline = offline }
        func ask(_ n: [String]) throws -> RoadSquares.Grant {
            if offline { throw URLError(.notConnectedToInternet) }
            asked.append(n)
            return .init(hashes: Dictionary(uniqueKeysWithValues: n.filter { tiles[$0] != nil }.map { ($0, "v1") }), limited: false)
        }
        func get(_ n: String) throws -> Data {
            guard let d = tiles[n] else { throw URLError(.fileDoesNotExist) }
            return d
        }
    }

    @MainActor
    private func catalog(with server: FakeServer, folder: URL) -> BayAreaRoads {
        let c = BayAreaRoads(roads: [])
        c.store = RoadSquares(folder: folder, source: .init(ask: { try await server.ask($0) }, fetch: { try await server.get($0) }))
        return c
    }

    @MainActor
    func testDownloadsTheWiderAreaOnlyWhenNeeded() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let many = tile((0..<12).map { row("r\($0)", 34.1 + Double($0) / 100, -118.2, twisty: 80) })
        let server = FakeServer(["34_-119": many])
        let c = catalog(with: server, folder: folder)
        await c.load(for: .twisty, near: la, radiusMi: 50)
        var asked = await server.asked
        XCTAssertEqual(asked.map(Set.init), [Set(USRoads.squares(around: la, radiusMi: 50))], "plenty close by")
        await c.load(for: .coast, near: la, radiusMi: 50)
        asked = await server.asked
        XCTAssertEqual(asked.count, 2, "no coast roads close by, so it looks farther")
        XCTAssertEqual(Set(asked.joined()), Set(USRoads.squares(around: la, radiusMi: 100)))
        XCTAssertEqual(asked.joined().count, Set(asked.joined()).count, "never the same square twice")
    }

    /// Leaving a mood while its roads download must not lose or repeat the download.
    @MainActor
    func testChangingMoodKeepsTheDownload() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let data = tile([row("x", 34.2, -118.1, twisty: 80)])
        let count = Counter()
        let s = RoadSquares(folder: folder, source: .init(
            ask: { _ in .init(hashes: ["34_-119": "abc"], limited: false) },
            fetch: { _ in await count.add(); try await Task.sleep(for: .milliseconds(300)); return data }))
        let first = Task { await s.load(["34_-119"]) }
        try await Task.sleep(for: .milliseconds(100))
        first.cancel()
        let got = await s.load(["34_-119"])
        XCTAssertFalse(got.failed)
        XCTAssertEqual(got.squares["34_-119"]?.roads.count, 1)
        let n = await count.n
        XCTAssertEqual(n, 1)
    }
    private actor Counter { var n = 0; func add() { n += 1 } }

    /// Someone in Atlanta with no roads loaded yet isn't shown the Bay Area's.
    func testNoRoadsFromAnotherStateWhileLoading() {
        XCTAssertTrue(BayAreaRoads().free(for: .twisty, near: .init(latitude: 33.75, longitude: -84.39)).isEmpty)
    }

    @MainActor
    func testTryAgainAfterNoSignal() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let server = FakeServer(["34_-119": tile([row("x", 34.2, -118.1, twisty: 80)])])
        let c = catalog(with: server, folder: folder)
        await c.load(near: la, radiusMi: 50)
        await server.set(offline: true)
        await c.load(for: .twisty, near: la, radiusMi: 50)
        XCTAssertTrue(c.loadFailed)
        await server.set(offline: false)
        await c.load(for: .twisty, near: la, radiusMi: 50)
        XCTAssertFalse(c.loadFailed)
        XCTAssertEqual(c.roads.count, 1)
        let asked = await server.asked
        XCTAssertEqual(Set(asked.joined()), Set(USRoads.squares(around: la, radiusMi: 100)))
    }

    func testCaltransDistricts() {
        XCTAssertTrue(ConditionsService.districts(for: [la]).contains(7))
        XCTAssertFalse(ConditionsService.districts(for: [la]).contains(4))
        XCTAssertTrue(ConditionsService.districts(for: [sanJose]).contains(4))
    }
}
