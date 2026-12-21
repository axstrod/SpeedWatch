import AVFoundation
import UIKit

@MainActor
final class AlertPlayer: NSObject, AVSpeechSynthesizerDelegate {
    private let speech = AVSpeechSynthesizer()
    private let session = AVAudioSession.sharedInstance()

    override init() {
        super.init()
        speech.delegate = self
        // .duckOthers dips the user's podcast instead of stopping it.
        try? session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers, .mixWithOthers])
    }

    nonisolated static func text(for event: AlertEngine.Event) -> String {
        switch event {
        case .approach(let c, let z):
            return c.limit(in: z).map { "Speed camera ahead, \($0) mile per hour limit" }
                ?? "Speed camera ahead"
        case .overLimit(let c, let z, let mph):
            return "Speed camera. \(Int(mph.rounded())) in a \(c.limit(in: z) ?? 0). Slow down"
        }
    }

    func play(_ event: AlertEngine.Event) {
        switch event {
        case .approach: UINotificationFeedbackGenerator().notificationOccurred(.warning)
        case .overLimit: UINotificationFeedbackGenerator().notificationOccurred(.error)
        }
        say(Self.text(for: event))
    }

    /// Speak any text (navigation prompts share the same ducking behaviour).
    /// `pan` places corner call-outs left (-1) or right (+1) when the spatial
    /// co-driver is on; centred speech uses the plain synthesizer.
    func say(_ text: String, pan: Double = 0) {
        guard Voice.shared.mode.speaksAlerts else { return }   // "Voice off": haptics only
        // Activate only while speaking: an active ducking session keeps other
        // audio ducked, so it is released again in didFinish.
        try? session.setActive(true)
        if pan != 0, SpatialVoice.enabled {
            spatial.speak(text, pan: Float(pan)) { [weak self] in
                guard let self, !self.speech.isSpeaking, !self.spatial.isPlaying else { return }
                try? self.session.setActive(false, options: .notifyOthersOnDeactivation)
            }
            return
        }
        speech.speak(Self.utterance(text))
    }

    private let spatial = SpatialVoice()

    nonisolated static func utterance(_ text: String) -> AVSpeechUtterance {
        let u = AVSpeechUtterance(string: text)
        u.rate = 0.52
        return u
    }

    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in
            guard !self.speech.isSpeaking, !self.spatial.isPlaying else { return }
            try? self.session.setActive(false, options: .notifyOthersOnDeactivation)
        }
    }
}

/// The spatial co-driver: renders speech to audio buffers and plays them
/// through a panned player node, so "left 3" comes from the left speaker.
/// Works best on headphones or a car stereo; the phone speaker is near-mono.
@MainActor
final class SpatialVoice {
    static let defaultsKey = "spatialCoDriver"
    static var enabled: Bool { UserDefaults.standard.object(forKey: defaultsKey) as? Bool ?? true }

    private let synth = AVSpeechSynthesizer()
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private var format: AVAudioFormat?
    private var pending = 0
    private(set) var isPlaying = false

    init() { engine.attach(node) }

    func speak(_ text: String, pan: Float, done: @escaping () -> Void) {
        var buffers: [AVAudioPCMBuffer] = []
        let u = AlertPlayer.utterance(text)
        synth.write(u) { [weak self] buf in
            guard let pcm = buf as? AVAudioPCMBuffer else { return }
            if pcm.frameLength > 0 {
                if let f = Self.float(pcm) { buffers.append(f) }
                return
            }
            // A zero-length buffer marks the end of the utterance.
            let all = buffers
            Task { @MainActor in self?.play(all, text: text, pan: pan, done: done) }
        }
    }

    private func play(_ buffers: [AVAudioPCMBuffer], text: String, pan: Float, done: @escaping () -> Void) {
        guard let first = buffers.first else {
            // Rendering failed (some simulators): fall back to plain speech.
            synth.speak(AlertPlayer.utterance(text)); done(); return
        }
        if format != first.format {
            engine.stop()
            engine.disconnectNodeOutput(node)
            engine.connect(node, to: engine.mainMixerNode, format: first.format)
            format = first.format
        }
        if !engine.isRunning { try? engine.start() }
        guard engine.isRunning else { synth.speak(AlertPlayer.utterance(text)); done(); return }
        node.pan = max(-1, min(1, pan))
        isPlaying = true
        pending += buffers.count
        for b in buffers {
            node.scheduleBuffer(b) { [weak self] in
                Task { @MainActor in
                    guard let self else { return }
                    self.pending -= 1
                    if self.pending == 0 { self.isPlaying = false; done() }
                }
            }
        }
        node.play()
    }

    /// Speech arrives as mono Int16 or Float32; the player node wants standard float.
    nonisolated static func float(_ b: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        if b.format.commonFormat == .pcmFormatFloat32, !b.format.isInterleaved { return b }
        guard let target = AVAudioFormat(standardFormatWithSampleRate: b.format.sampleRate,
                                         channels: b.format.channelCount),
              let conv = AVAudioConverter(from: b.format, to: target),
              let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: b.frameLength) else { return nil }
        var fed = false
        var err: NSError?
        conv.convert(to: out, error: &err) { _, status in
            if fed { status.pointee = .noDataNow; return nil }
            fed = true; status.pointee = .haveData; return b
        }
        return err == nil ? out : nil
    }
}
