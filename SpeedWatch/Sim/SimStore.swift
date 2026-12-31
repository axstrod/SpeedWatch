import Foundation
import Observation
import CoreTransferable
import UniformTypeIdentifiers

/// One saved sim drive, or just a gameplay video. Never a TripRecord, on purpose.
struct SimSession: Codable, Identifiable, Hashable {
    var id = UUID()
    var date = Date()
    var title: String
    var car = ""
    var seconds = 0.0
    var miles = 0.0
    var topMph = 0.0
    var laps: [SimLap] = []
    /// Little outline for the list, [[x, z]].
    var outline: [[Float]] = []
    var hasDrive = true
    var isDemo = false
    /// File name of the video in the sim folder.
    var clip: String?

    var bestLap: SimLap? { laps.min { $0.ms < $1.ms } }
}

@MainActor
@Observable
final class SimStore {
    static let shared = SimStore()
    private(set) var sessions: [SimSession] = []
    @ObservationIgnored private let dir: URL

    init(folder: URL? = nil) {
        dir = folder ?? URL.applicationSupportDirectory.appendingPathComponent("sim", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let d = try? Data(contentsOf: index), let s = try? JSONDecoder().decode([SimSession].self, from: d) { sessions = s }
    }

    private var index: URL { dir.appendingPathComponent("sessions.json") }
    private func drive(_ id: UUID) -> URL { dir.appendingPathComponent("\(id.uuidString).drive") }
    private func persist() {
        if let d = try? JSONEncoder().encode(sessions) { try? d.write(to: index, options: .atomic) }
    }

    /// Keeps anything longer than five seconds of driving.
    @discardableResult
    func add(_ r: SimRecorder, isDemo: Bool = false) -> SimSession? {
        guard r.samples.count >= 50, r.meters > 20 else { return nil }
        let step = max(1, r.samples.count / 90)
        let s = SimSession(title: r.info.trackTitle, car: r.info.carTitle, seconds: r.seconds, miles: r.meters / 1609.344,
                           topMph: r.topMph, laps: r.laps,
                           outline: stride(from: 0, to: r.samples.count, by: step).map { [r.samples[$0].x, r.samples[$0].z] },
                           isDemo: isDemo)
        do { try SimSample.encode(r.samples).write(to: drive(s.id), options: .atomic) } catch { return nil }
        sessions.insert(s, at: 0)
        persist()
        return s
    }

    func samples(_ id: UUID) -> [SimSample] {
        (try? Data(contentsOf: drive(id))).map(SimSample.decode) ?? []
    }

    func rename(_ id: UUID, _ title: String) {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, let i = sessions.firstIndex(where: { $0.id == id }) else { return }
        sessions[i].title = String(t.prefix(60))
        persist()
    }

    // MARK: Videos

    func clipURL(_ s: SimSession) -> URL? { s.clip.map { dir.appendingPathComponent($0) } }

    /// Moves a picked video in. With no session, the video gets an entry of its own.
    func addClip(_ file: URL, to id: UUID?) throws {
        var target = dir.appendingPathComponent("\(UUID().uuidString).\(file.pathExtension.isEmpty ? "mov" : file.pathExtension)")
        try FileManager.default.moveItem(at: file, to: target)
        // Videos are big and still in Photos: keep them out of the phone's backup.
        var v = URLResourceValues(); v.isExcludedFromBackup = true
        try? target.setResourceValues(v)
        if let id, let i = sessions.firstIndex(where: { $0.id == id }) {
            removeClipFile(sessions[i])
            sessions[i].clip = target.lastPathComponent
        } else {
            sessions.insert(SimSession(title: "Gameplay video", hasDrive: false, clip: target.lastPathComponent), at: 0)
        }
        persist()
    }

    func removeClip(_ id: UUID) {
        guard let i = sessions.firstIndex(where: { $0.id == id }) else { return }
        removeClipFile(sessions[i])
        sessions[i].clip = nil
        persist()
    }

    private func removeClipFile(_ s: SimSession) {
        if let u = clipURL(s) { try? FileManager.default.removeItem(at: u) }
    }

    func delete(_ ids: Set<UUID>) {
        for s in sessions where ids.contains(s.id) {
            removeClipFile(s)
            try? FileManager.default.removeItem(at: drive(s.id))
        }
        sessions.removeAll { ids.contains($0.id) }
        persist()
    }
}

/// A video from Photos, copied to a file (never loaded into memory).
struct SimMovie: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { got in
            let copy = URL.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).\(got.file.pathExtension)")
            try FileManager.default.copyItem(at: got.file, to: copy)
            return SimMovie(url: copy)
        }
    }
}
