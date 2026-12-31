import AVFoundation

/// How loud each part of the replay's sound is. Pure.
struct ReplayMix: Equatable {
    var road = 0.0, wind = 0.0, rain = 0.0

    init(mph: Double, rain: Double = 0) {
        let v = min(max(mph, 0), 90)
        road = v < 1 ? 0 : 0.15 + 0.55 * min(v / 60, 1)
        wind = 0.7 * pow(v / 90, 2)
        self.rain = 0.5 * rain
    }
}

/// Tire, wind and rain noise made on the phone: nothing is recorded or downloaded.
enum ReplayNoise: CaseIterable {
    case road, wind, rain

    /// A few seconds that repeat without a click. Pure.
    func samples(rate: Double, seconds: Double = 5) -> [Float] {
        let n = Int(rate * seconds), fade = Int(rate * 0.25)
        var seed: UInt64 = 0x9E37_79B9_7F4A_7C15
        func white() -> Double {
            seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17
            return Double(seed >> 11) / Double(1 << 53) * 2 - 1
        }
        func step(_ hz: Double) -> Double { 1 - exp(-2 * .pi * hz / rate) }
        let low = step(self == .rain ? 2500 : self == .wind ? 180 : 60), high = step(self == .wind ? 700 : 260)
        var a = 0.0, b = 0.0
        var out = [Double](repeating: 0, count: n + fade)
        for i in out.indices {
            let w = white()
            a += (w - a) * low; b += (w - b) * high
            switch self {
            case .road: out[i] = a * 2 + b
            case .wind: out[i] = (b - a) * (1 + 0.35 * sin(2 * .pi * 2 * Double(i) / Double(n)))   // two slow gusts each time round
            case .rain: out[i] = w - a
            }
        }
        // Blend the extra end into the start, so the last sample leads into the first.
        for i in 0..<fade {
            let f = Double(i) / Double(fade) * .pi / 2
            out[i] = out[i] * sin(f) + out[n + i] * cos(f)
        }
        out.removeLast(fade)
        let rms = (out.reduce(0) { $0 + $1 * $1 } / Double(n)).squareRoot()
        return out.map { Float(min(max($0 / max(rms, 1e-9) * 0.16, -1), 1)) }
    }
}

/// Plays the noise during a replay. Never while a real drive is on: spoken alerts own the sound then.
@MainActor
final class ReplaySound {
    private let engine = AVAudioEngine()
    private var nodes: [ReplayNoise: AVAudioPlayerNode] = [:]
    private var before: (AVAudioSession.Category, AVAudioSession.Mode, AVAudioSession.CategoryOptions)?
    private var loading = false
    private var wanted = false
    private var lastTry = Date.distantPast

    func update(_ mix: ReplayMix, on: Bool) {
        wanted = on
        guard on else { stop(); return }
        guard !nodes.isEmpty else { load(); return }
        if !engine.isRunning { start() }
        nodes[.road]?.volume = Float(mix.road)
        nodes[.wind]?.volume = Float(mix.wind)
        nodes[.rain]?.volume = Float(mix.rain)
    }

    /// Hands the sound back the way it was, so alerts work as before.
    func stop() {
        wanted = false
        guard let b = before else { return }
        before = nil
        nodes.values.forEach { $0.pause() }
        engine.pause()
        let s = AVAudioSession.sharedInstance()
        try? s.setActive(false, options: .notifyOthersOnDeactivation)
        try? s.setCategory(b.0, mode: b.1, options: b.2)
    }

    private func load() {
        guard !loading, let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1) else { return }
        loading = true
        Task {
            let all = await Task.detached(priority: .userInitiated) {
                ReplayNoise.allCases.map { ($0, $0.samples(rate: 44_100)) }
            }.value
            for (kind, s) in all {
                guard let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(s.count)), let to = b.floatChannelData?[0] else { continue }
                b.frameLength = AVAudioFrameCount(s.count)
                for i in s.indices { to[i] = s[i] }
                let node = AVAudioPlayerNode()
                engine.attach(node)
                engine.connect(node, to: engine.mainMixerNode, format: format)
                node.volume = 0
                node.scheduleBuffer(b, at: nil, options: .loops, completionHandler: nil)
                nodes[kind] = node
            }
            loading = false
            if wanted { start() }
        }
    }

    private func start() {
        // A phone call or unplugged headphones can stop it: try again, but not many times a second.
        guard Date.now.timeIntervalSince(lastTry) > 1 else { return }
        lastTry = .now
        let s = AVAudioSession.sharedInstance()
        if before == nil { before = (s.category, s.mode, s.categoryOptions) }
        // Plays along with music and stays quiet in Silent Mode.
        try? s.setCategory(.ambient, mode: .default, options: [.mixWithOthers])
        try? s.setActive(true)
        do { try engine.start() } catch { return }
        nodes.values.forEach { $0.play() }
        print("SpeedWatch REPLAY sound on"); fflush(stdout)
    }
}
