import Network
import Observation
import CoreMotion
import Foundation

/// How smoothly each corner was driven, from the phone's motion sensor.
/// Smooth driving means acceleration changes gently (low "jerk"): brake
/// before the corner, steady through it, ease back on. Speed doesn't score;
/// abrupt inputs lose points. Works best with the phone in a mount.
struct CornerScore: Codable, Hashable, Identifiable {
    var index: Int
    var along: Double
    var label: String
    var lat: Double
    var lng: Double
    var score: Int
    var id: Int { index }
}

enum SmoothnessScorer {
    /// One filtered motion sample: time, metres along the route, and
    /// user acceleration (gravity removed) in g on the phone's axes.
    struct Sample { var t: Double; var along: Double; var a: [Double] }

    /// Jerk (g/s) at which a corner scores ~37. Smooth road driving sits
    /// well under 0.1 g/s; stabbing the brakes mid-corner goes past 0.5.
    static let jerkScale = 0.35
    /// Metres before and after a corner's apex that count toward it.
    static let window = 60.0

    /// Low-pass filter (exponential, about 1.5 Hz at 25 Hz sampling) so road
    /// buzz and phone rattle don't count as the driver's inputs.
    static func filter(_ raw: [[Double]], alpha: Double = 0.3) -> [[Double]] {
        var out: [[Double]] = []
        var prev: [Double]?
        for a in raw {
            let f = prev.map { p in zip(p, a).map { $0 + alpha * ($1 - $0) } } ?? a
            out.append(f); prev = f
        }
        return out
    }

    /// RMS jerk magnitude (g/s) over consecutive samples.
    static func rmsJerk(_ s: [Sample]) -> Double? {
        guard s.count >= 3 else { return nil }
        var sum = 0.0, n = 0
        for i in 1..<s.count {
            let dt = s[i].t - s[i - 1].t
            guard dt > 0.005, dt < 0.5 else { continue }
            let j = sqrt(zip(s[i].a, s[i - 1].a).map { pow(($0 - $1) / dt, 2) }.reduce(0, +))
            sum += j * j; n += 1
        }
        return n > 1 ? sqrt(sum / Double(n)) : nil
    }

    static func score(jerk: Double) -> Int { Int((100 * exp(-jerk / jerkScale)).rounded()) }

    /// Scores every corner that has enough samples around it.
    static func corners(_ cues: [RunCue], samples: [Sample]) -> [CornerScore] {
        let sorted = samples.sorted { $0.along < $1.along }
        var out: [CornerScore] = []
        for (i, c) in cues.filter(\.isCorner).enumerated() {
            let inWin = sorted.filter { abs($0.along - c.along) <= window }.sorted { $0.t < $1.t }
            guard let j = rmsJerk(inWin), c.point.count == 2 else { continue }
            out.append(CornerScore(index: i + 1, along: c.along, label: c.label, lat: c.point[0], lng: c.point[1], score: score(jerk: j)))
        }
        return out
    }

    /// Overall: the average corner score, weighted so one bad corner shows.
    static func overall(_ scores: [CornerScore]) -> Int? {
        guard !scores.isEmpty else { return nil }
        let mean = Double(scores.map(\.score).reduce(0, +)) / Double(scores.count)
        let worst = Double(scores.map(\.score).min() ?? 0)
        return Int((mean * 0.8 + worst * 0.2).rounded())
    }
}

/// Records device motion during a run and maps each sample to a position
/// along the route using the GPS fixes in between.
@MainActor
final class MotionRecorder {
    private let manager = CMMotionManager()
    private var raw: [(t: Double, a: [Double])] = []
    private var fixes: [(t: Double, along: Double)] = []

    var isAvailable: Bool { manager.isDeviceMotionAvailable }

    func start() {
        raw = []; fixes = []
        guard manager.isDeviceMotionAvailable else { return }
        manager.deviceMotionUpdateInterval = 1.0 / 25
        manager.startDeviceMotionUpdates(to: .main) { [weak self] m, _ in
            guard let m else { return }
            MainActor.assumeIsolated {
                guard let self, self.raw.count < 200_000 else { return }   // ~2 h cap
                self.raw.append((m.timestamp, [m.userAcceleration.x, m.userAcceleration.y, m.userAcceleration.z]))
            }
        }
    }

    /// Call on each GPS fix with the guide's along-route position.
    func mark(along: Double) {
        fixes.append((ProcessInfo.processInfo.systemUptime, along))
    }

    func stop() { manager.stopDeviceMotionUpdates() }

    func samples() -> [SmoothnessScorer.Sample] {
        guard fixes.count >= 2, !raw.isEmpty else { return [] }
        let filtered = SmoothnessScorer.filter(raw.map(\.a))
        var out: [SmoothnessScorer.Sample] = []
        var k = 0
        for (i, r) in raw.enumerated() {
            while k + 1 < fixes.count, fixes[k + 1].t < r.t { k += 1 }
            guard k + 1 < fixes.count, fixes[k].t <= r.t else { continue }
            let f0 = fixes[k], f1 = fixes[k + 1]
            let u = (r.t - f0.t) / max(0.001, f1.t - f0.t)
            out.append(.init(t: r.t, along: f0.along + u * (f1.along - f0.along), a: filtered[i]))
        }
        return out
    }
}


/// Whether the phone has a data connection, for the run screen's offline
/// badge. Runs keep working without data: the route, corners and call-outs
/// are computed before the start and GPS needs no signal.
@MainActor
@Observable
final class NetworkStatus {
    static let shared = NetworkStatus()
    private(set) var isOnline = true
    @ObservationIgnored private let monitor = NWPathMonitor()

    private init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            Task { @MainActor in self?.isOnline = online }
        }
        monitor.start(queue: DispatchQueue(label: "SpeedWatch.network"))
    }
}


/// Braking from GPS speed: deceleration between fixes, lightly smoothed.
/// Orientation-free (the phone can sit any way in its mount). A "hard stop"
/// is a stretch past 0.35 g, counted once until braking eases below 0.2 g.
struct BrakeMeter {
    static let hard = 0.35, reset = 0.2
    private(set) var peakG = 0.0
    private(set) var hardStops = 0
    private var last: (v: Double, t: Date)?
    private var smoothed = 0.0
    private var inHard = false

    mutating func add(speedMps v: Double, at t: Date, accuracy: Double = 5) {
        guard v >= 0, accuracy >= 0, accuracy < 30 else { last = nil; return }
        defer { last = (v, t) }
        guard let p = last else { return }
        let dt = t.timeIntervalSince(p.t)
        guard dt >= 0.5, dt <= 3 else { return }
        let g = max(0, (p.v - v) / dt / 9.80665)
        guard g < 1.5 else { return }                 // GPS glitch, not a car
        smoothed = smoothed * 0.4 + g * 0.6
        peakG = max(peakG, smoothed)
        if !inHard, smoothed >= Self.hard { inHard = true; hardStops += 1 }
        if inHard, smoothed < Self.reset { inHard = false }
    }
}
