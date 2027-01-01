import XCTest
@testable import SpeedWatch

final class SimTests: XCTestCase {
    // Packets built here from the published field list, not captured from the game.
    static func hello(car: String, track: String, layout: String = "") -> Data {
        func text(_ s: String) -> Data {
            var d = Data()
            for u in Array((s + "%").utf16) { d.append(UInt8(u & 255)); d.append(UInt8(u >> 8)) }
            d.append(Data(repeating: 0x41, count: 100 - d.count))   // leftovers after the end mark
            return d
        }
        var d = text(car) + text("Driver")
        for v in [Int32(4242), 1] { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        return d + text(track) + text(layout)
    }

    static func update(_ f: SimFrame) -> Data {
        var d = Data(repeating: 0, count: 328)
        func put(_ o: Int, _ v: Int) { withUnsafeBytes(of: Int32(v).littleEndian) { d.replaceSubrange(o..<o + 4, with: $0) } }
        func put(_ o: Int, _ v: Double) { withUnsafeBytes(of: Float(v).bitPattern.littleEndian) { d.replaceSubrange(o..<o + 4, with: $0) } }
        d[0] = UInt8(ascii: "a")
        put(4, 328); put(8, f.mph * 1.609344); put(12, f.mph); put(40, f.lapMs); put(44, f.lastMs); put(48, f.bestMs)
        put(52, f.lapCount); put(56, f.gas); put(60, f.brake); put(68, f.rpm); put(76, f.gear); put(316, f.x); put(324, f.z)
        return d
    }

    func testRequestIsThreeLittleEndianNumbers() {
        XCTAssertEqual([UInt8](SimProtocol.request(.subscribe)), [1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0])
    }

    func testHelloStopsAtTheEndMark() {
        let i = SimProtocol.info(Self.hello(car: "ks_my_car", track: "hill_road", layout: "long"))
        XCTAssertEqual(i, SimInfo(car: "ks_my_car", track: "hill_road", layout: "long"))
        XCTAssertEqual(i?.carTitle, "My Car")
        XCTAssertEqual(i?.trackTitle, "Hill Road (Long)")
        XCTAssertNil(SimProtocol.info(Data(repeating: 0, count: 407)))
    }

    func testUpdateReadsBackAndRejectsDamage() throws {
        let f = SimFrame(mph: 88.5, rpm: 6500, gear: 4, gas: 0.75, brake: 0.25, lapMs: 61_234, lastMs: 90_001, bestMs: 89_000,
                         lapCount: 3, x: -120.5, z: 44.25)
        XCTAssertEqual(SimProtocol.frame(Self.update(f)), f)
        XCTAssertNil(SimProtocol.frame(Self.update(f).dropLast()))
        var bad = f; bad.x = .nan
        XCTAssertNil(SimProtocol.frame(Self.update(bad)))
        var wrongSize = Self.update(f); wrongSize[4] = 1
        XCTAssertNil(SimProtocol.frame(wrongSize))
    }

    func testRecorderCountsLapsAndDistance() {
        let lap = SimDemo.lapSeconds, count = Int((lap * 25).rounded())
        XCTAssertEqual(lap, 100, accuracy: 10)   // the real file, not the stand-in
        let r = SimDemo.recorded(seconds: lap * 2.5)
        XCTAssertEqual(r.laps, [1, 2].map { SimLap(number: $0, ms: Int((lap * 1000).rounded())) })
        XCTAssertEqual(Double(r.samples.count), Double(count), accuracy: 1)
        XCTAssertEqual(Double(r.samples.filter { $0.lap == 1 }.count), lap * 10, accuracy: 1)
        XCTAssertEqual(r.meters / 2.5, 3561, accuracy: 150)   // the circuit's length
        // Distance matches average speed over the time.
        let byspeed = r.samples.map { Double($0.mph) }.reduce(0, +) / Double(r.samples.count) * 0.44704 * lap * 2.5
        XCTAssertEqual(r.meters, byspeed, accuracy: byspeed * 0.02)
    }

    func testPauseTeleportAndRestart() {
        var r = SimRecorder(info: SimDemo.info)
        var f = SimFrame(mph: 60, lapMs: 100, lapCount: 1)
        XCTAssertEqual(r.add(f, at: 0), .ok)
        f.mph = 0
        for i in 1...50 { XCTAssertEqual(r.add(f, at: Double(i)), .ok) }   // paused
        XCTAssertEqual(r.samples.count, 1)
        f.mph = 60; f.lapMs = 200; f.x = 5000                             // sent back to the pits
        XCTAssertEqual(r.add(f, at: 51), .ok)
        XCTAssertEqual(r.meters, 0)
        f.lapCount = 0
        XCTAssertEqual(r.add(f, at: 52), .startNew)
    }

    /// The photo, the traced lap and the map must agree, or the car drives beside the road.
    func testDemoLapLiesOnItsPhoto() throws {
        let photo = try XCTUnwrap(SimDemo.photo)
        XCTAssertEqual(photo.size.width / photo.size.height, SimDemo.photoMeters.width / SimDemo.photoMeters.height, accuracy: 0.002)
        var paved = 0
        let image = try XCTUnwrap(photo.cgImage), w = image.width, h = image.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = try XCTUnwrap(CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let s = SimDemo.recorded(seconds: SimDemo.lapSeconds).samples
        for p in s {
            let c = SimFit.photo.point(p.x, p.z, in: CGSize(width: w, height: h))
            let o = (Int(c.y) * w + Int(c.x)) * 4
            if Int(px[o]) - Int(px[o + 2]) < 18 { paved += 1 }   // asphalt is gray, the ground is warm
        }
        XCTAssertGreaterThan(Double(paved) / Double(s.count), 0.9)
        let edge = SimDemo.coordinate(0, -1113.1949)
        XCTAssertEqual(edge[0] - SimDemo.coordinate(0, 0)[0], 0.01, accuracy: 1e-6)
    }

    func testSamplesSurviveTheFile() {
        let s = SimDemo.recorded(seconds: 20).samples
        XCTAssertEqual(SimSample.decode(SimSample.encode(s)), s)
        XCTAssertEqual(SimSample.decode(Data([1, 2, 3])), [])
    }

    func testOnlyHomeNetworksAreSearched() {
        let n = SimSocket.neighbors(of: "192.168.1.20")
        XCTAssertEqual(n.count, 253)
        XCTAssertFalse(n.contains("192.168.1.20"))
        XCTAssertTrue(SimSocket.neighbors(of: "8.8.8.8").isEmpty)
        XCTAssertTrue(SimSocket.neighbors(of: "172.32.0.1").isEmpty)
    }

    @MainActor
    func testStoreKeepsDrivesAndVideosApartFromRealOnes() throws {
        let dir = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let real = HistoryStore.shared.trips.count
        let store = SimStore(folder: dir)
        XCTAssertNil(store.add(SimDemo.recorded(seconds: 2)))
        let s = try XCTUnwrap(store.add(SimDemo.recorded(seconds: 70)))
        let movie = URL.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).mov")
        try Data([1]).write(to: movie)
        try store.addClip(movie, to: s.id)
        let again = SimStore(folder: dir)
        XCTAssertEqual(again.sessions, store.sessions)
        XCTAssertEqual(again.samples(s.id).count, 700)
        let clip = try XCTUnwrap(again.clipURL(again.sessions[0]))
        XCTAssertTrue(FileManager.default.fileExists(atPath: clip.path))
        again.delete([s.id])
        XCTAssertFalse(FileManager.default.fileExists(atPath: clip.path))
        XCTAssertTrue(again.samples(s.id).isEmpty)
        XCTAssertEqual(HistoryStore.shared.trips.count, real)
    }

    /// The whole conversation over a real socket, with a stand-in for the game.
    @MainActor
    func testLinkTalksToAStandInGame() async throws {
        let game = try FakeGame()
        defer { game.stop() }
        let dir = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = SimStore(folder: dir)
        let link = SimLink(store: store)
        link.connect(typed: "127.0.0.1", port: game.port)
        XCTAssertEqual(link.state, .searching)
        for _ in 0..<200 where link.sampleCount < 60 { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertEqual(link.state, .live)
        XCTAssertEqual(link.info?.trackTitle, "Test Track")
        XCTAssertGreaterThan(link.frame?.mph ?? 0, 10)
        let saved = try XCTUnwrap(link.stop())
        XCTAssertEqual(link.state, .off)
        XCTAssertEqual(saved.title, "Test Track")
        XCTAssertGreaterThan(saved.miles, 0.05)
        for _ in 0..<30 where !game.wasToldToStop { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertTrue(game.wasToldToStop)
    }
}

/// Answers hello, streams 100 updates a second after a subscribe, like the published protocol.
final class FakeGame: @unchecked Sendable {
    let port: UInt16
    private let fd: Int32
    private let lock = NSLock()
    private var running = true
    private var stopped = false
    var wasToldToStop: Bool { lock.withLock { stopped } }

    init() throws {
        let s = socket(AF_INET, SOCK_DGRAM, 0)
        var a = sockaddr_in()
        a.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        a.sin_family = sa_family_t(AF_INET)
        a.sin_addr.s_addr = inet_addr("127.0.0.1")
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let ok = withUnsafeMutablePointer(to: &a) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(s, $0, len) == 0 && getsockname(s, $0, &len) == 0 }
        }
        guard s >= 0, ok else { throw CocoaError(.fileReadUnknown) }
        var wait = timeval(tv_sec: 0, tv_usec: 10_000)
        setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
        fd = s
        port = UInt16(bigEndian: a.sin_port)
        Thread.detachNewThread { [self] in run() }
    }

    func stop() { lock.withLock { running = false } }

    private func run() {
        var phone: sockaddr_in?
        let start = Date()
        while lock.withLock({ running }) {
            var from = sockaddr_in()
            var len = socklen_t(MemoryLayout<sockaddr_in>.size)
            var b = [UInt8](repeating: 0, count: 64)
            let n = withUnsafeMutablePointer(to: &from) { p in
                p.withMemoryRebound(to: sockaddr.self, capacity: 1) { recvfrom(fd, &b, b.count, 0, $0, &len) }
            }
            if n == 12 {
                switch b[8] {
                case 0: send(SimTests.hello(car: "test_car", track: "test_track"), to: from)
                case 1: phone = from
                default: phone = nil; lock.withLock { stopped = true }
                }
            }
            if let phone { send(SimTests.update(SimDemo.frame(Date().timeIntervalSince(start))), to: phone) }
        }
        close(fd)
    }

    private func send(_ d: Data, to: sockaddr_in) {
        var a = to
        _ = d.withUnsafeBytes { raw in
            withUnsafePointer(to: &a) { p in
                p.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    sendto(fd, raw.baseAddress, raw.count, 0, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
    }
}
