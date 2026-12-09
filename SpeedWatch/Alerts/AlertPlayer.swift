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
    func say(_ text: String) {
        // Activate only while speaking: an active ducking session keeps other
        // audio ducked, so it is released again in didFinish.
        try? session.setActive(true)
        let u = AVSpeechUtterance(string: text)
        u.rate = 0.52
        speech.speak(u)
    }

    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in
            guard !self.speech.isSpeaking else { return }
            try? self.session.setActive(false, options: .notifyOthersOnDeactivation)
        }
    }
}
