import AVFoundation
import CoreLocation
import CoreMotion
import Observation
import SwiftUI

/// Finds jumps in the phone's accelerometer: in the air everything falls
/// together, so total acceleration drops toward 0 g until the landing.
/// Pure, so it can be tested with synthetic samples.
struct AirTimeDetector {
    struct Jump: Codable, Hashable, Identifiable {
        var id = UUID()
        var date: Date
        var seconds: Double
        var lat: Double?
        var lng: Double?
        /// Height of a straight up-and-down hop with this hang time.
        var feet: Double { 9.81 * seconds * seconds / 8 * 3.28084 }
    }

    /// Below this total acceleration (g) counts as falling.
    static let freeFall = 0.35
    /// Back above this ends the jump (landing).
    static let landed = 0.7
    /// Shorter is a bump, not air.
    static let minAir = 0.15
    /// Longer is a dropped or thrown phone, not a vehicle.
    static let maxAir = 3.0
    /// Moving at least this fast (m/s) at take-off: rules out a phone dropped while parked.
    static let minSpeed = 2.5

    private var start: Double?
    private var speedAtStart = 0.0

    /// Feed each sample: time (s), total acceleration (g), GPS speed (m/s, -1 unknown).
    /// Returns hang time in seconds when a jump lands.
    mutating func add(t: Double, g: Double, speed: Double) -> Double? {
        if let s = start {
            guard g >= Self.landed else { return nil }
            start = nil
            let air = t - s
            guard air >= Self.minAir, air <= Self.maxAir, speedAtStart >= Self.minSpeed else { return nil }
            return air
        }
        if g < Self.freeFall { start = t; speedAtStart = speed }
        return nil
    }
}

/// Off-road mode: listens for jumps and calls out "AIR TIME!". Runs while the
/// app is open (phone mounted, screen on). Stays quiet during navigation,
/// because jumps belong in OHV parks and on private land, not public roads.
@MainActor
@Observable
final class OffroadSession {
    static let shared = OffroadSession()
    static let jumpsKey = "airJumps"

    private(set) var isOn = false
    private(set) var jumps: [AirTimeDetector.Jump] = []
    private(set) var last: AirTimeDetector.Jump?
    var voiceOn: Bool = UserDefaults.standard.object(forKey: "airVoice") as? Bool ?? true {
        didSet { UserDefaults.standard.set(voiceOn, forKey: "airVoice") }
    }

    /// Also call out jumps while navigating (off by default; for private land).
    var duringNavigation: Bool = UserDefaults.standard.bool(forKey: "airDuringNav") {
        didSet { UserDefaults.standard.set(duringNavigation, forKey: "airDuringNav") }
    }

    var best: AirTimeDetector.Jump? { jumps.max { $0.seconds < $1.seconds } }
    var totalAir: Double { jumps.reduce(0) { $0 + $1.seconds } }

    @ObservationIgnored private let motion = CMMotionManager()
    @ObservationIgnored private var detector = AirTimeDetector()
    @ObservationIgnored private let synth = AVSpeechSynthesizer()

    init() {
        if let d = UserDefaults.standard.data(forKey: Self.jumpsKey),
           let j = try? JSONDecoder().decode([AirTimeDetector.Jump].self, from: d) { jumps = j }
    }

    func setOn(_ on: Bool) {
        isOn = on
        if on { start() } else { motion.stopDeviceMotionUpdates(); UIApplication.shared.isIdleTimerDisabled = false }
    }

    private func start() {
        guard motion.isDeviceMotionAvailable else { return }
        detector = AirTimeDetector()
        UIApplication.shared.isIdleTimerDisabled = true
        motion.deviceMotionUpdateInterval = 1.0 / 50
        motion.startDeviceMotionUpdates(to: .main) { [weak self] m, _ in
            guard let m else { return }
            MainActor.assumeIsolated {
                let a = m.userAcceleration, gr = m.gravity
                let total = sqrt(pow(a.x + gr.x, 2) + pow(a.y + gr.y, 2) + pow(a.z + gr.z, 2))
                self?.sample(t: m.timestamp, g: total)
            }
        }
    }

    private func sample(t: Double, g: Double) {
        let fix = AppModel.shared.trip.location.fix
        guard let air = detector.add(t: t, g: g, speed: fix?.speed ?? -1) else { return }
        guard duringNavigation || AppModel.shared.nav.phase != .navigating else { return }
        record(air, at: fix?.coordinate)
    }

    func record(_ seconds: Double, at c: CLLocationCoordinate2D?) {
        let wasBest = best?.seconds ?? 0
        let j = AirTimeDetector.Jump(date: Date(), seconds: seconds, lat: c?.latitude, lng: c?.longitude)
        jumps.insert(j, at: 0)
        jumps = Array(jumps.prefix(200))
        last = j
        if let d = try? JSONEncoder().encode(jumps) { UserDefaults.standard.set(d, forKey: Self.jumpsKey) }
        print("SpeedWatch AIRTIME \(String(format: "%.2f", seconds)) s"); fflush(stdout)
        guard voiceOn else { return }
        var line = "AIR TIME! " + String(format: "%.1f seconds!", seconds)
        if seconds > wasBest, wasBest > 0 { line += " New air record!" }
        let u = AVSpeechUtterance(string: line)
        u.rate = 0.52
        synth.speak(u)
    }

    func clear() {
        jumps = []; last = nil
        UserDefaults.standard.removeObject(forKey: Self.jumpsKey)
    }
}

/// Garage › Off-road: the switch, the last and best jump, and history.
struct OffroadScreen: View {
    @State private var s = OffroadSession.shared

    var body: some View {
        List {
            Section {
                Toggle(isOn: Binding(get: { s.isOn }, set: { s.setOn($0) })) {
                    Label("Off-road mode", systemImage: "truck.pickup.side.fill")
                }
                .accessibilityIdentifier("offroadToggle")
                Toggle(isOn: $s.voiceOn) { Label("Say \"AIR TIME!\" out loud", systemImage: "speaker.wave.2.fill") }
                Toggle(isOn: $s.duringNavigation) {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Also during navigation")
                            Text("For private land and OHV parks with a route running.").font(.caption).foregroundStyle(.secondary)
                        }
                    } icon: { Image(systemName: "location.north.line.fill") }
                }
                .accessibilityIdentifier("airDuringNav")
            } footer: {
                Text("Mount your phone and keep SpeedWatch open. It listens for the moment your truck leaves the ground and times the hang. Turn on “Also during navigation” to hear call-outs with a route running.")
            }
            Section {
                HStack {
                    tile(s.last.map { String(format: "%.2f s", $0.seconds) } ?? "--", "last jump")
                    tile(s.best.map { String(format: "%.2f s", $0.seconds) } ?? "--", "best air")
                    tile(String(format: "%.1f s", s.totalAir), "total air")
                }
                if s.isOn {
                    Label("Listening for air…", systemImage: "waveform.path.ecg").foregroundStyle(.orange)
                }
            }
            if !s.jumps.isEmpty {
                Section("Jumps") {
                    ForEach(s.jumps) { j in
                        HStack {
                            Text(String(format: "%.2f s", j.seconds)).font(Theme.instrument(17)).foregroundStyle(.orange)
                            Text(String(format: "≈ %.1f ft hop", j.feet)).font(.caption).foregroundStyle(.secondary)
                            Spacer()
                            Text(j.date.formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Button("Clear jumps", role: .destructive) { s.clear() }
                }
            }
            Section {
                Label("Only jump at off-highway vehicle parks or on private land with permission. Never on public roads. Jumps are hard on suspension, frames and tires; build up slowly and wear your belt.", systemImage: "exclamationmark.shield.fill")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .appBackground()
        .navigationTitle("Off-road")
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = s.isOn }
    }

    private func tile(_ v: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(v).font(Theme.instrument(20)).minimumScaleFactor(0.6).lineLimit(1)
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}
