import Foundation

/// One stored moment, about ten a second.
struct SimSample: Equatable, Sendable {
    var t: Float, x: Float, z: Float, mph: Float, gear: Float, rpm: Float, gas: Float, brake: Float
    /// Laps finished when this was taken, so lap 1 is 0.
    var lap: Float

    static let columns = 9

    static func encode(_ list: [SimSample]) -> Data {
        var flat: [Float] = []
        flat.reserveCapacity(list.count * columns)
        for s in list { flat += [s.t, s.x, s.z, s.mph, s.gear, s.rpm, s.gas, s.brake, s.lap] }
        return flat.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    static func decode(_ data: Data) -> [SimSample] {
        let n = data.count / (columns * 4)
        guard n > 0 else { return [] }
        var flat = [Float](repeating: 0, count: n * columns)
        _ = flat.withUnsafeMutableBytes { data.copyBytes(to: $0, count: n * columns * 4) }
        return (0..<n).map { i in
            let o = i * columns
            return SimSample(t: flat[o], x: flat[o + 1], z: flat[o + 2], mph: flat[o + 3], gear: flat[o + 4],
                             rpm: flat[o + 5], gas: flat[o + 6], brake: flat[o + 7], lap: flat[o + 8])
        }
    }
}

struct SimLap: Codable, Hashable, Identifiable {
    var number: Int
    var ms: Int
    var id: Int { number }
}

/// Turns the stream into a session. Pure, so it's unit-tested.
struct SimRecorder {
    let info: SimInfo
    private(set) var samples: [SimSample] = []
    private(set) var laps: [SimLap] = []
    private(set) var meters = 0.0
    private(set) var topMph = 0.0
    private(set) var seconds = 0.0
    private var last: SimFrame?
    private var lastAt: TimeInterval = 0
    private var pendingLap: Int?

    /// Two hours at ten a second.
    static let limit = 72_000
    init(info: SimInfo) { self.info = info }

    enum Outcome { case ok, startNew }

    /// `now` is any steady clock in seconds. `.startNew`: the race was restarted or this one is
    /// full, so save it and give the frame to a fresh recorder.
    mutating func add(_ f: SimFrame, at now: TimeInterval) -> Outcome {
        guard let p = last else { last = f; lastAt = now; append(f); return .ok }
        if f.lapCount < p.lapCount || samples.count >= Self.limit { return .startNew }
        // The finished lap's time is read one frame later, when the game has surely filled it in.
        if let n = pendingLap { closeLap(n, f.lastMs) }
        if f.lapCount > p.lapCount { pendingLap = f.lapCount }
        let dt = min(max(0, now - lastAt), 1)   // a pause in the game doesn't count
        lastAt = now
        last = f
        // Paused, or waiting in the pits: nothing new to keep.
        if f.mph < 1, f.lapMs == p.lapMs || abs(f.x - p.x) + abs(f.z - p.z) < 0.05 { return .ok }
        seconds += dt
        let step = hypot(f.x - p.x, f.z - p.z)
        if step < max(30, f.mph * 0.447 * dt * 3) { meters += step }   // not a jump back to the pits
        append(f)
        return .ok
    }

    /// Call when saving: a lap finished on the very last frame still counts.
    mutating func finish() {
        if let n = pendingLap, let f = last { closeLap(n, f.lastMs) }
    }

    private mutating func closeLap(_ n: Int, _ ms: Int) {
        pendingLap = nil
        if ms > 0 { laps.append(SimLap(number: n, ms: ms)) }
    }

    private mutating func append(_ f: SimFrame) {
        topMph = max(topMph, f.mph)
        samples.append(SimSample(t: Float(seconds), x: Float(f.x), z: Float(f.z), mph: Float(f.mph), gear: Float(f.gear),
                                 rpm: Float(f.rpm), gas: Float(min(1, max(0, f.gas))), brake: Float(min(1, max(0, f.brake))),
                                 lap: Float(f.lapCount)))
    }
}

/// A made-up car on a made-up track, for trying the page without the game.
enum SimDemo {
    static let info = SimInfo(car: "demo_coupe", track: "demo_circuit", layout: "")
    static let lapSeconds = 60.0

    private static func point(_ t: Double) -> (x: Double, z: Double) {
        let u = t / lapSeconds * 2 * .pi
        let a = u + 0.1 * sin(3 * u)
        let r = 1 + 0.24 * sin(3 * a + 0.6) + 0.13 * cos(5 * a)
        return (300 * r * cos(a), 185 * r * sin(a))
    }
    private static func speed(_ t: Double) -> Double {
        let p = point(t - 0.05), q = point(t + 0.05)
        return hypot(q.x - p.x, q.z - p.z) / 0.1 * 2.23694
    }

    static func frame(_ t: Double) -> SimFrame {
        let p = point(t), v = speed(t), dv = speed(t + 0.1) - speed(t - 0.1)
        let done = Int(t / lapSeconds)
        let first = min(5, Int(v / 28))
        return SimFrame(mph: v, rpm: 3200 + (v / 28 - Double(first)) * 4200, gear: first + 2,
                        gas: dv >= 0 ? min(1, 0.35 + dv / 4) : 0, brake: dv < 0 ? min(1, -dv / 5) : 0,
                        lapMs: Int((t - Double(done) * lapSeconds) * 1000),
                        lastMs: done > 0 ? Int(lapSeconds * 1000) : 0, bestMs: done > 0 ? Int(lapSeconds * 1000) : 0,
                        lapCount: done, x: p.x, z: p.z)
    }

    static func recorded(seconds: Double) -> SimRecorder {
        var r = SimRecorder(info: info)
        for i in 0..<Int(seconds * 10) { _ = r.add(frame(Double(i) / 10), at: Double(i) / 10) }
        r.finish()
        return r
    }
}
