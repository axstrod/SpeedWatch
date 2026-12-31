import AVFoundation
import CoreTransferable
import Foundation
import Observation
import UIKit
import UniformTypeIdentifiers

/// Your own preview video of one road or route.
struct RoadVideo: Codable, Hashable, Identifiable {
    var key: String
    var name: String
    var file: String
    var seconds: Double
    var bytes: Int64
    var addedAt = Date()
    var id: String { key }

    var thumbnailFile: String { (file as NSString).deletingPathExtension + ".jpg" }

    var caption: String {
        "\(Self.clock(seconds)) · \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))"
    }

    /// 4:05, or 1:04:05 from an hour up.
    static func clock(_ s: Double) -> String {
        let t = Int(max(0, s.isFinite ? s : 0).rounded())
        return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60)
                         : String(format: "%d:%02d", t / 60, t % 60)
    }

    // Built-in templates get a new `id` each launch, and copies of them keep
    // `templateID`, so only the template itself is filed under it.
    static func key(_ r: SavedRoute) -> String {
        if let t = r.templateID, RouteTemplates.all.contains(where: { $0.id == r.id }) { return "route:" + t }
        return "route:" + r.id.uuidString
    }
}

/// The videos on this phone, one per road. Never uploaded.
@MainActor
@Observable
final class RoadVideoStore {
    static let shared: RoadVideoStore = {
        RoadVideoImport.clearScratch()       // left over if the app closed during an import
        let base = try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                appropriateFor: nil, create: true)
        return RoadVideoStore(folder: base?.appendingPathComponent("road-videos", isDirectory: true))
    }()

    enum Failure: Error { case noFolder }

    @ObservationIgnored private let folder: URL?
    private(set) var videos: [String: RoadVideo] = [:]

    init(folder: URL?) {
        self.folder = folder
        guard var folder else { return }
        let fm = FileManager.default
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        // Too big for an iCloud backup.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
        guard let data = try? Data(contentsOf: index), let all = try? JSONDecoder().decode([RoadVideo].self, from: data) else { return }
        for v in all where fm.fileExists(atPath: folder.appendingPathComponent(v.file).path) { videos[v.key] = v }
        // Files no road uses: the app closed between saving a file and listing it.
        let used = Set(videos.values.flatMap { [$0.file, $0.thumbnailFile] } + [index.lastPathComponent])
        for f in (try? fm.contentsOfDirectory(atPath: folder.path)) ?? [] where !used.contains(f) {
            try? fm.removeItem(at: folder.appendingPathComponent(f))
        }
    }

    private var index: URL { (folder ?? URL(fileURLWithPath: "/dev/null")).appendingPathComponent("index.json") }

    var all: [RoadVideo] { videos.values.sorted { $0.addedAt > $1.addedAt } }
    var totalBytes: Int64 { videos.values.reduce(0) { $0 + $1.bytes } }

    func url(_ v: RoadVideo) -> URL? { folder?.appendingPathComponent(v.file) }
    func thumbnail(_ v: RoadVideo) -> UIImage? {
        folder.flatMap { UIImage(contentsOfFile: $0.appendingPathComponent(v.thumbnailFile).path) }
    }

    /// Takes over a finished video file. The road's old video goes only once the new one is saved.
    @discardableResult
    func add(_ source: URL, key: String, name: String, seconds: Double, thumbnail: Data?) throws -> RoadVideo {
        guard let folder else { throw Failure.noFolder }
        let fm = FileManager.default
        let size = (try fm.attributesOfItem(atPath: source.path)[.size] as? NSNumber)?.int64Value ?? 0
        let v = RoadVideo(key: key, name: name, file: "\(UUID().uuidString).mov", seconds: seconds, bytes: size)
        try fm.moveItem(at: source, to: folder.appendingPathComponent(v.file))
        try? thumbnail?.write(to: folder.appendingPathComponent(v.thumbnailFile))
        let old = videos[key]
        videos[key] = v
        do { try save() } catch {
            videos[key] = old
            removeFiles(v)
            throw error
        }
        if let old { removeFiles(old) }
        return v
    }

    func delete(_ key: String) {
        guard let v = videos.removeValue(forKey: key) else { return }
        try? save()
        removeFiles(v)
    }

    private func save() throws { try JSONEncoder().encode(all).write(to: index, options: .atomic) }

    private func removeFiles(_ v: RoadVideo) {
        guard let folder else { return }
        for f in [v.file, v.thumbnailFile] { try? FileManager.default.removeItem(at: folder.appendingPathComponent(f)) }
    }
}

/// What saving a clip will do to it, and how much room it needs.
struct RoadVideoPlan: Equatable {
    /// Small enough already: cut without re-encoding.
    let keepsOriginal: Bool
    let bytes: Int64

    static let savedBitsPerSecond = 10e6      // about what a 1080p copy takes
    static let spare: Int64 = 500_000_000     // leave the phone some room

    init(size: CGSize, bitsPerSecond: Double, seconds: Double) {
        keepsOriginal = max(size.width, size.height) <= 1920 && min(size.width, size.height) <= 1080
            && bitsPerSecond <= Self.savedBitsPerSecond * 1.2
        // A shrunk copy can be bigger than a very compressed original.
        let rate = keepsOriginal ? bitsPerSecond : Self.savedBitsPerSecond
        bytes = Int64(max(0, seconds) * rate / 8)
    }

    func fits(free: Int64) -> Bool { bytes + Self.spare <= free }
}

/// A picked clip, before it's saved.
struct PickedClip: Equatable {
    let url: URL
    let seconds: Double
    let size: CGSize
    let bitsPerSecond: Double

    enum Problem: Error { case notPlayable }

    init(url: URL) async throws {
        let asset = AVURLAsset(url: url)
        guard try await asset.load(.isPlayable), let track = try await asset.loadTracks(withMediaType: .video).first else {
            throw Problem.notPlayable
        }
        let length = try await asset.load(.duration).seconds
        guard length.isFinite, length > 0 else { throw Problem.notPlayable }
        let bytes = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.doubleValue ?? 0
        self.url = url
        seconds = length
        size = try await track.load(.naturalSize)
        bitsPerSecond = bytes * 8 / length
    }

    func plan(_ range: ClosedRange<Double>) -> RoadVideoPlan {
        RoadVideoPlan(size: size, bitsPerSecond: bitsPerSecond, seconds: range.upperBound - range.lowerBound)
    }
}

/// Hands over a video from Photos as a file, so a long 4K clip never sits in memory.
struct PickedMovie: Transferable {
    let url: URL
    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { PickedMovie(url: try RoadVideoImport.adopt($0.file)) }
    }
}

enum RoadVideoImport {
    static let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("road-video", isDirectory: true)

    static func clearScratch() { try? FileManager.default.removeItem(at: scratch) }

    private static func newFile(_ ext: String) throws -> URL {
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        return scratch.appendingPathComponent("\(UUID().uuidString).\(ext)")
    }

    /// Copies a file we only have for a moment. On the same disk this takes no extra room.
    static func adopt(_ url: URL) throws -> URL {
        let to = try newFile(url.pathExtension.isEmpty ? "mov" : url.pathExtension)
        try FileManager.default.copyItem(at: url, to: to)
        return to
    }

    /// From the Files app. iCloud files download first.
    static func adoptFromFiles(_ url: URL) async throws -> URL {
        try await Task.detached {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            var result: Result<URL, Error>?
            var problem: NSError?
            NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &problem) { u in
                result = Result { try adopt(u) }
            }
            if let problem { throw problem }
            guard let result else { throw CocoaError(.fileReadUnknown) }
            return try result.get()
        }.value
    }

    static func freeBytes() -> Int64 {
        let v = try? FileManager.default.temporaryDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return v?.volumeAvailableCapacityForImportantUsage ?? .max
    }

    /// Cuts the clip and saves it at 1080p at most, off the main thread.
    static func export(_ clip: PickedClip, range: ClosedRange<Double>,
                       progress: @escaping @MainActor (Double) -> Void) async throws -> URL {
        let asset = AVURLAsset(url: clip.url)
        let encode = [AVAssetExportPresetHEVC1920x1080, AVAssetExportPreset1920x1080]
        let presets = clip.plan(range).keepsOriginal ? [AVAssetExportPresetPassthrough] + encode : encode
        var last: Error = CocoaError(.fileWriteUnknown)
        for preset in presets {
            try Task.checkCancellation()
            guard let session = AVAssetExportSession(asset: asset, presetName: preset), session.supportedFileTypes.contains(.mov) else { continue }
            nonisolated(unsafe) let s = session      // cancelExport may be called from any thread
            let out = try newFile("mov")
            s.outputURL = out
            s.outputFileType = .mov
            s.timeRange = CMTimeRange(start: CMTime(seconds: range.lowerBound, preferredTimescale: 600),
                                      end: CMTime(seconds: range.upperBound, preferredTimescale: 600))
            let watcher = Task { @MainActor in
                while !Task.isCancelled {
                    progress(Double(s.progress))
                    try? await Task.sleep(for: .milliseconds(200))
                }
            }
            await withTaskCancellationHandler { await s.export() } onCancel: { s.cancelExport() }
            watcher.cancel()
            if s.status == .completed { return out }
            try? FileManager.default.removeItem(at: out)
            if s.status == .cancelled { throw CancellationError() }
            if let e = s.error { last = e }
            // Trying another format won't help with these.
            if let e = s.error as? AVError, [.operationInterrupted, .diskFull].contains(e.code) { throw e }
        }
        throw last
    }

    static func thumbnail(_ url: URL, seconds: Double) async -> Data? {
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        g.appliesPreferredTrackTransform = true
        g.maximumSize = CGSize(width: 800, height: 800)
        guard let image = try? await g.image(at: CMTime(seconds: seconds * 0.1, preferredTimescale: 600)).image else { return nil }
        return UIImage(cgImage: image).jpegData(compressionQuality: 0.8)
    }

    static func message(for error: Error, saving: Bool = false) -> String {
        switch error {
        case let e as AVError where e.code == .operationInterrupted:
            return "Saving stopped because CurveCrew left the screen. Try again and keep the app open."
        case let e as AVError where e.code == .diskFull:
            return "This iPhone ran out of space. Free some up, or save a shorter part."
        case let e as CocoaError where e.code == .fileWriteOutOfSpace:
            return "This iPhone ran out of space. Free some up, or save a shorter part."
        case is PickedClip.Problem:
            return "This file can't be played as a video on iPhone. Try an MP4 or MOV."
        default:
            if saving { return "That part couldn't be saved. Try again, or pick another clip." }
            return "That video couldn't be opened. If it's in iCloud, check your connection and try again."
        }
    }
}
