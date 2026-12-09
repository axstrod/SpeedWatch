import Foundation

/// Where a record stands relative to the (future) server.
/// Everything is `localOnly` until the backend lands before phase 4.
enum SyncState: String, Codable, Hashable, Sendable {
    case localOnly, pendingUpload, synced, pendingDelete
}

/// Every user-created record carries the sync seam: a UUID, creation and
/// update times, and a sync state. Reference data (cameras, roads, spot seeds)
/// is read-only and keeps its source id instead.
protocol SyncedRecord: Codable, Identifiable, Equatable where ID == UUID {
    var id: UUID { get }
    var createdAt: Date { get }
    var updatedAt: Date { get set }
    var syncState: SyncState { get set }
}

/// A collection of synced records. `LocalRecordFile` backs it today; a syncing
/// store will wrap the same protocol once there is a server.
@MainActor
protocol RecordStore<Record>: AnyObject {
    associatedtype Record: SyncedRecord
    var records: [Record] { get }
    func upsert(_ record: Record)
    func delete(id: UUID)
}

/// JSON-file persistence for a list of records in Application Support,
/// written atomically with complete-until-first-unlock protection.
/// `url: nil` keeps everything in memory (previews, tests).
struct LocalRecordFile<Record: SyncedRecord> {
    let url: URL?

    init(filename: String?) {
        url = filename.flatMap { name in
            try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                         appropriateFor: nil, create: true)
                .appendingPathComponent(name)
        }
    }

    func load() -> [Record] {
        guard let url, let data = try? Data(contentsOf: url) else { return [] }
        return (try? Self.decoder.decode([Record].self, from: data)) ?? []
    }

    func save(_ records: [Record]) {
        guard let url, let data = try? Self.encoder.encode(records) else { return }
        try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    /// Inserts or replaces by id, stamping `updatedAt`. Local edits stay
    /// `localOnly` until a server exists; then they become `pendingUpload`.
    static func upserting(_ record: Record, into list: [Record], now: Date = Date()) -> [Record] {
        var r = record
        r.updatedAt = now
        if r.syncState == .synced { r.syncState = .pendingUpload }
        var out = list
        if let i = out.firstIndex(where: { $0.id == r.id }) { out[i] = r } else { out.append(r) }
        return out
    }

    static var encoder: JSONEncoder {
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = [.sortedKeys]; return e
    }
    static var decoder: JSONDecoder {
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d
    }
}

// MARK: - Backward-compatible decoding

/// Supplies a value for a key that older files don't have.
protocol DefaultValueProvider {
    associatedtype Value: Codable
    static var value: Value { get }
}

enum DefaultNow: DefaultValueProvider { static var value: Date { Date() } }
enum DefaultLocalOnly: DefaultValueProvider { static var value: SyncState { .localOnly } }

/// Lets a synthesized `Codable` type gain fields without breaking files
/// written before they existed: a missing key decodes to `Provider.value`.
@propertyWrapper
struct Defaulted<Provider: DefaultValueProvider>: Codable {
    var wrappedValue: Provider.Value
    init(wrappedValue: Provider.Value) { self.wrappedValue = wrappedValue }
    init(from decoder: Decoder) throws {
        wrappedValue = try decoder.singleValueContainer().decode(Provider.Value.self)
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(wrappedValue)
    }
}

extension Defaulted: Equatable where Provider.Value: Equatable {}
extension Defaulted: Hashable where Provider.Value: Hashable {}

extension KeyedDecodingContainer {
    func decode<P>(_ type: Defaulted<P>.Type, forKey key: Key) throws -> Defaulted<P> {
        try decodeIfPresent(type, forKey: key) ?? Defaulted(wrappedValue: P.value)
    }
}
