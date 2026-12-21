import Observation
import SwiftUI

/// What SpeedWatch says out loud while you drive. One tap on the speaker
/// button cycles it, like Apple Maps: everything, alerts only (no turn
/// directions), or nothing (haptics still fire on camera alerts).
enum VoiceMode: String, CaseIterable {
    case all, alertsOnly, off

    var speaksTurns: Bool { self == .all }
    var speaksAlerts: Bool { self != .off }

    var next: VoiceMode {
        switch self { case .all: .alertsOnly; case .alertsOnly: .off; case .off: .all }
    }
    var icon: String {
        switch self { case .all: "speaker.wave.2.fill"; case .alertsOnly: "speaker.badge.exclamationmark.fill"; case .off: "speaker.slash.fill" }
    }
    var title: String {
        switch self { case .all: "Voice on"; case .alertsOnly: "Alerts only"; case .off: "Voice off" }
    }
    var detail: String {
        switch self {
        case .all: "Turn directions and alerts are spoken."
        case .alertsOnly: "Turn directions are silent. Camera and police alerts are still spoken."
        case .off: "Nothing is spoken. Camera alerts still vibrate."
        }
    }
}

@MainActor
@Observable
final class Voice {
    static let shared = Voice()
    static let key = "voiceMode"
    private(set) var mode: VoiceMode = VoiceMode(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .all

    func set(_ m: VoiceMode) {
        mode = m
        UserDefaults.standard.set(m.rawValue, forKey: Self.key)
    }
    func cycle() { set(mode.next) }
}

/// Big speaker button for the driving screens.
struct VoiceButton: View {
    @State private var voice = Voice.shared
    @State private var showLabel = false

    var body: some View {
        Button {
            voice.cycle()
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            showLabel = true
            Task { try? await Task.sleep(for: .seconds(2)); showLabel = false }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: voice.mode.icon).font(.title3.weight(.semibold))
                    .contentTransition(.symbolEffect(.replace))
                if showLabel { Text(voice.mode.title).font(.subheadline.weight(.semibold)).fixedSize() }
            }
            .frame(minWidth: 44, minHeight: 44)
            .padding(.horizontal, showLabel ? 10 : 0)
            .foregroundStyle(voice.mode == .all ? Color.primary : Color.orange)
        }
        .buttonStyle(.bordered)
        .animation(.easeInOut(duration: 0.2), value: showLabel)
        .accessibilityLabel("Voice: \(voice.mode.title). \(voice.mode.detail)")
        .accessibilityHint("Double tap to change")
        .accessibilityIdentifier("voiceMode")
    }
}
