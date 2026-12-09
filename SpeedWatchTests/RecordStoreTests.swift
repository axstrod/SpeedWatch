import XCTest
@testable import SpeedWatch

/// The sync seam: UUIDs, createdAt/updatedAt, syncState, local store.
final class RecordStoreTests: XCTestCase {

    /// history.json written before v2 has none of the seam keys and must still load.
    func testLegacyTripDecodesWithSeamDefaults() throws {
        let json = """
        [{"id":"6F1C2E0A-1111-4444-8888-000000000001","start":"2026-12-01T10:00:00Z","end":"2026-12-01T10:30:00Z",
          "miles":12.5,"startLat":37.3,"startLng":-121.9,"endLat":37.25,"endLng":-122.1,
          "isBusiness":false,"purpose":"","cameraPasses":1,"overLimitAlerts":0,"maxSpeedMph":48,"path":[]}]
        """.data(using: .utf8)!
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
        let trips = try d.decode([TripRecord].self, from: json)
        XCTAssertEqual(trips.count, 1)
        XCTAssertEqual(trips[0].syncState, .localOnly)
        XCTAssertEqual(trips[0].miles, 12.5)
        XCTAssertLessThan(abs(trips[0].createdAt.timeIntervalSinceNow), 60)
    }

    func testSeamFieldsRoundTrip() throws {
        var v = Vehicle(name: "GTI")
        v.syncState = .synced
        let data = try LocalRecordFile<Vehicle>.encoder.encode([v])
        XCTAssertTrue(String(data: data, encoding: .utf8)!.contains("\"syncState\":\"synced\""))
        let back = try LocalRecordFile<Vehicle>.decoder.decode([Vehicle].self, from: data)
        XCTAssertEqual(back.first?.id, v.id)
        XCTAssertEqual(back.first?.syncState, .synced)
    }

    func testUpsertStampsAndMarksSyncedRecordsPending() {
        let t0 = Date(timeIntervalSince1970: 1_000)
        var b = Bookmark(name: "Four Corners", lat: 37.2583, lng: -122.1214)
        b.updatedAt = t0
        var list = LocalRecordFile.upserting(b, into: [], now: t0.addingTimeInterval(5))
        XCTAssertEqual(list.count, 1)
        XCTAssertEqual(list[0].updatedAt, t0.addingTimeInterval(5))
        XCTAssertEqual(list[0].syncState, .localOnly)

        var synced = list[0]; synced.syncState = .synced; synced.name = "4 Corners"
        list = LocalRecordFile.upserting(synced, into: list, now: t0.addingTimeInterval(9))
        XCTAssertEqual(list.count, 1, "same id replaces")
        XCTAssertEqual(list[0].name, "4 Corners")
        XCTAssertEqual(list[0].syncState, .pendingUpload)
        XCTAssertEqual(list[0].createdAt, b.createdAt, "createdAt never changes")
    }

    @MainActor
    func testBookmarkStoreInMemory() {
        let s = BookmarkStore(filename: nil)
        s.upsert(Bookmark(name: "Hicks Staging", lat: 37.2285, lng: -121.88))
        s.upsert(Bookmark(name: "Home", lat: 37.3382, lng: -121.8863))
        XCTAssertEqual(s.records.map(\.name), ["Hicks Staging", "Home"])
        XCTAssertTrue(s.contains(.init(latitude: 37.22852, longitude: -121.88002)))
        s.delete(id: s.records[0].id)
        XCTAssertEqual(s.records.map(\.name), ["Home"])
    }
}
