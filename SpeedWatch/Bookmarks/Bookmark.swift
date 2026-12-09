import CoreLocation
import Foundation
import Observation

/// A saved place: one tap in the bookmarks bar plans a route there.
struct Bookmark: SyncedRecord, Hashable {
    var id = UUID()
    var createdAt = Date()
    var updatedAt = Date()
    var syncState: SyncState = .localOnly
    var name: String
    var lat: Double
    var lng: Double
    /// SF Symbol shown on the chip.
    var symbol = "star.fill"

    var coordinate: CLLocationCoordinate2D { .init(latitude: lat, longitude: lng) }

    static let symbols = ["star.fill", "house.fill", "wrench.and.screwdriver.fill", "fuelpump.fill",
                          "mountain.2.fill", "flag.checkered", "camera.fill", "cup.and.saucer.fill"]
}

/// Bookmarks on the phone, behind the `RecordStore` seam.
@MainActor
@Observable
final class BookmarkStore: RecordStore {
    static let shared = BookmarkStore()

    private(set) var records: [Bookmark]
    @ObservationIgnored private let file: LocalRecordFile<Bookmark>

    /// `filename: nil` keeps bookmarks in memory (previews, tests).
    init(filename: String? = "bookmarks.json") {
        file = LocalRecordFile(filename: filename)
        records = file.load().sorted { $0.createdAt < $1.createdAt }
    }

    func upsert(_ record: Bookmark) {
        records = LocalRecordFile.upserting(record, into: records)
        file.save(records)
    }

    func delete(id: UUID) {
        records.removeAll { $0.id == id }
        file.save(records)
    }

    func move(from source: IndexSet, to destination: Int) {
        records.move(fromOffsets: source, toOffset: destination)
        file.save(records)
    }

    /// True when a bookmark already sits within ~50 m of the coordinate.
    func contains(_ c: CLLocationCoordinate2D) -> Bool {
        records.contains { abs($0.lat - c.latitude) < 0.0005 && abs($0.lng - c.longitude) < 0.0005 }
    }
}
