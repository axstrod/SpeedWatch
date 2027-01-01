import AVFoundation
import XCTest
@testable import SpeedWatch

@MainActor
final class RoadVideoTests: XCTestCase {
    private var folder: URL!
    /// A mountain road from the air, 2560×1440, 8 seconds, with sound.
    private let clip = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("road-clip.mp4")

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("rv-\(UUID().uuidString)")
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    private func file(_ bytes: Int = 1000) throws -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).mov")
        try Data(count: bytes).write(to: u)
        return u
    }
    private func files() throws -> Set<String> { Set(try FileManager.default.contentsOfDirectory(atPath: folder.path)) }

    func testPlanShrinksBigVideosOnly() {
        let gopro = RoadVideoPlan(size: CGSize(width: 3840, height: 2160), bitsPerSecond: 100e6, seconds: 600)
        XCTAssertFalse(gopro.keepsOriginal)
        XCTAssertEqual(gopro.bytes, 750_000_000)
        XCTAssertTrue(gopro.fits(free: 1_250_000_000))
        XCTAssertFalse(gopro.fits(free: 1_249_999_999))
        XCTAssertTrue(RoadVideoPlan(size: CGSize(width: 1080, height: 1920), bitsPerSecond: 8e6, seconds: 60).keepsOriginal)
        XCTAssertFalse(RoadVideoPlan(size: CGSize(width: 1920, height: 1080), bitsPerSecond: 45e6, seconds: 60).keepsOriginal)
        XCTAssertFalse(RoadVideoPlan(size: CGSize(width: 1440, height: 1440), bitsPerSecond: 8e6, seconds: 60).keepsOriginal)
    }

    func testClock() {
        XCTAssertEqual(RoadVideo.clock(5.4), "0:05")
        XCTAssertEqual(RoadVideo.clock(245), "4:05")
        XCTAssertEqual(RoadVideo.clock(3845), "1:04:05")
        XCTAssertEqual(RoadVideo.clock(.nan), "0:00")
    }

    func testReplacingAndDeletingLeavesNoFiles() throws {
        let store = RoadVideoStore(folder: folder)
        let a = try store.add(file(), key: "road:a", name: "A", seconds: 5, thumbnail: Data([1]))
        try store.add(file(), key: "road:b", name: "B", seconds: 5, thumbnail: Data([1]))
        let a2 = try store.add(file(2000), key: "road:a", name: "A", seconds: 6, thumbnail: nil)
        XCTAssertFalse(try files().contains(a.file))
        XCTAssertFalse(try files().contains(a.thumbnailFile))
        XCTAssertEqual(store.totalBytes, 3000)

        // A new launch finds them again, without the files no road uses.
        try Data([1]).write(to: folder.appendingPathComponent("stray.mov"))
        let again = RoadVideoStore(folder: folder)
        XCTAssertEqual(again.videos["road:a"]?.file, a2.file)
        XCTAssertEqual(again.videos.count, 2)
        XCTAssertFalse(try files().contains("stray.mov"))
        XCTAssertEqual(try folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)

        again.delete("road:a"); again.delete("road:b")
        XCTAssertEqual(try files(), ["index.json"])
    }

    func testMissingFileOrBadListIsSafe() throws {
        let store = RoadVideoStore(folder: folder)
        let v = try store.add(file(), key: "road:a", name: "A", seconds: 5, thumbnail: nil)
        // An unreadable list must never delete the videos themselves.
        let list = folder.appendingPathComponent("index.json"), good = try Data(contentsOf: list)
        try Data("?".utf8).write(to: list)
        XCTAssertTrue(RoadVideoStore(folder: folder).videos.isEmpty)
        XCTAssertTrue(try files().contains(v.file))
        try good.write(to: list)
        try FileManager.default.removeItem(at: folder.appendingPathComponent(v.file))
        XCTAssertTrue(RoadVideoStore(folder: folder).videos.isEmpty)
    }

    func testTemplateAndItsCopyHaveTheirOwnVideos() throws {
        let t = try XCTUnwrap(RouteTemplates.all.first)
        var copy = t
        copy.id = UUID()
        XCTAssertEqual(RoadVideo.key(t), "route:" + (t.templateID ?? ""))
        XCTAssertEqual(RoadVideo.key(copy), "route:" + copy.id.uuidString)
    }

    /// A short cut: the slow test Macs need about 10 s per second of video, and a test may take 2 minutes.
    func testCutsAndShrinksARealClip() async throws {
        let url = try await RoadVideoImport.adoptFromFiles(clip)
        let picked = try await PickedClip(url: url)
        XCTAssertEqual(picked.seconds, 8, accuracy: 0.2)
        XCTAssertFalse(picked.plan(0...8).keepsOriginal)
        let out = try await RoadVideoImport.export(picked, range: 2...4) { _ in }
        let small = try await PickedClip(url: out)
        XCTAssertEqual(small.seconds, 2, accuracy: 0.2)
        XCTAssertLessThanOrEqual(small.size.width, 1920)
        XCTAssertLessThanOrEqual(small.size.height, 1080)
        XCTAssertLessThanOrEqual(small.bitsPerSecond, RoadVideoPlan.savedBitsPerSecond * 1.2, "bigger than the cutting screen said")
        let picture = await RoadVideoImport.thumbnail(out, seconds: small.seconds)
        XCTAssertNotNil(picture.flatMap(UIImage.init(data:)))

        // Small enough now, so the next cut keeps its quality.
        if small.plan(0...2).keepsOriginal {
            let cut = try await RoadVideoImport.export(small, range: 0.5...1.5) { _ in }
            let again = try await PickedClip(url: cut)
            XCTAssertEqual(again.seconds, 1, accuracy: 0.3)
            XCTAssertEqual(again.size, small.size)
        }
    }

    func testRefusesAFileThatIsNotAVideo() async throws {
        do { _ = try await PickedClip(url: file()); XCTFail("accepted junk") } catch {}
    }

    func testCancelStopsTheExport() async throws {
        let picked = try await PickedClip(url: clip)
        let job = Task { try await RoadVideoImport.export(picked, range: 0...8) { _ in } }
        try await Task.sleep(for: .milliseconds(150))
        job.cancel()
        do { _ = try await job.value; XCTFail("finished anyway") } catch is CancellationError {}
    }
}
