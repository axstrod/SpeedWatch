import SwiftUI
import WatchConnectivity
import WatchKit

/// SpeedWatch on Apple Watch: haptic taps for speed cameras and corner
/// call-outs from the phone, your speed against the limit, and a lap timer
/// that starts and stops with runs (or by hand).
@main
struct SpeedWatchWatchApp: App {
    @State private var model = WatchModel.shared
    var body: some Scene {
        WindowGroup {
            TabView {
                DrivePage(model: model)
                LapTimerPage(model: model)
            }
            .tabViewStyle(.verticalPage)
        }
    }
}

/// What the phone sends, as plain dictionaries (same keys in WatchBridge on the phone):
/// t = "camera" (text, over), "cue" (text, side), "run" (state start|stop, name), "speed" (mph, limit).
@MainActor
@Observable
final class WatchModel: NSObject, WCSessionDelegate {
    static let shared = WatchModel()

    var speedMph: Int?
    var limit: Int?
    var lastAlert: String?
    var lastAlertAt: Date?
    var nextCue: String?
    var runName: String?
    var runStart: Date?
    var laps: [TimeInterval] = []
    var lapStart: Date?
    var stoppedElapsed: TimeInterval = 0
    var phoneReachable = false

    override init() {
        super.init()
        if WCSession.isSupported() {
            WCSession.default.delegate = self
            WCSession.default.activate()
        }
    }

    // MARK: Lap timer

    var running: Bool { runStart != nil }
    func elapsed(at now: Date) -> TimeInterval { runStart.map { now.timeIntervalSince($0) } ?? stoppedElapsed }
    func currentLap(at now: Date) -> TimeInterval { lapStart.map { now.timeIntervalSince($0) } ?? 0 }

    func startTimer(name: String? = nil) {
        runName = name ?? runName
        runStart = Date(); lapStart = runStart; laps = []; stoppedElapsed = 0
        WKInterfaceDevice.current().play(.start)
    }

    func lap() {
        guard let s = lapStart else { return }
        let now = Date()
        laps.insert(now.timeIntervalSince(s), at: 0)
        lapStart = now
        WKInterfaceDevice.current().play(.click)
    }

    func stopTimer() {
        guard let s = runStart else { return }
        stoppedElapsed = Date().timeIntervalSince(s)
        if let l = lapStart, !laps.isEmpty { laps.insert(Date().timeIntervalSince(l), at: 0) }
        runStart = nil; lapStart = nil
        WKInterfaceDevice.current().play(.stop)
    }

    // MARK: From the phone

    func handle(_ m: [String: Any]) {
        switch m["t"] as? String {
        case "camera":
            lastAlert = m["text"] as? String
            lastAlertAt = Date()
            let over = (m["over"] as? Bool) ?? false
            WKInterfaceDevice.current().play(over ? .failure : .notification)
        case "cue":
            nextCue = m["text"] as? String
            // Left: two light taps. Right: a rising tap.
            if (m["side"] as? String) == "left" {
                WKInterfaceDevice.current().play(.click)
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(180))
                    WKInterfaceDevice.current().play(.click)
                }
            } else {
                WKInterfaceDevice.current().play(.directionUp)
            }
        case "run":
            if (m["state"] as? String) == "start" { startTimer(name: m["name"] as? String) } else { stopTimer() }
        case "speed":
            speedMph = m["mph"] as? Int
            limit = m["limit"] as? Int
        default:
            break
        }
    }

    nonisolated func session(_ s: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        let reachable = s.isReachable
        Task { @MainActor in self.phoneReachable = reachable }
    }

    nonisolated func sessionReachabilityDidChange(_ s: WCSession) {
        let reachable = s.isReachable
        Task { @MainActor in self.phoneReachable = reachable }
    }

    nonisolated func session(_ s: WCSession, didReceiveMessage message: [String: Any]) {
        let box = MessageBox(message)
        Task { @MainActor in self.handle(box.value) }
    }

    nonisolated func session(_ s: WCSession, didReceiveApplicationContext context: [String: Any]) {
        let box = MessageBox(context)
        Task { @MainActor in self.handle(box.value) }
    }
}

/// Carries a message dictionary across to the main actor.
private struct MessageBox: @unchecked Sendable {
    let value: [String: Any]
    init(_ v: [String: Any]) { value = v }
}

struct DrivePage: View {
    let model: WatchModel

    var body: some View {
        VStack(spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(model.speedMph.map(String.init) ?? "--")
                    .font(.system(size: 52, weight: .bold, design: .rounded))
                    .foregroundStyle(over ? .red : .primary)
                Text("mph").font(.footnote).foregroundStyle(.secondary)
            }
            if let l = model.limit {
                Text("LIMIT \(l)").font(.caption.weight(.bold))
                    .padding(.horizontal, 8).padding(.vertical, 2)
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(.white, lineWidth: 1.5))
            }
            if let a = model.lastAlert, let at = model.lastAlertAt, Date().timeIntervalSince(at) < 30 {
                Label(a, systemImage: "camera.fill").font(.footnote).foregroundStyle(.orange).lineLimit(2)
            } else if let c = model.nextCue {
                Text(c.capitalized).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
            }
            if !model.phoneReachable {
                Text("Open SpeedWatch on your iPhone").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .navigationTitle("SpeedWatch")
    }

    private var over: Bool { (model.speedMph ?? 0) > (model.limit ?? 999) }
}

struct LapTimerPage: View {
    let model: WatchModel

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.1)) { ctx in
            VStack(spacing: 6) {
                if let n = model.runName { Text(n).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
                Text(Self.format(model.elapsed(at: ctx.date)))
                    .font(.system(size: 34, weight: .semibold, design: .monospaced))
                if model.running {
                    Text("Lap \(model.laps.count + 1): \(Self.format(model.currentLap(at: ctx.date)))")
                        .font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                    HStack {
                        Button("Lap") { model.lap() }
                        Button("Stop") { model.stopTimer() }.tint(.red)
                    }
                } else {
                    Button("Start") { model.startTimer() }.tint(.green)
                }
                ForEach(Array(model.laps.prefix(3).enumerated()), id: \.offset) { i, l in
                    Text("Lap \(model.laps.count - i): \(Self.format(l))").font(.caption2.monospacedDigit())
                }
            }
        }
    }

    static func format(_ t: TimeInterval) -> String {
        let m = Int(t) / 60, s = Int(t) % 60, d = Int((t * 10).truncatingRemainder(dividingBy: 10))
        return String(format: "%d:%02d.%d", m, s, d)
    }
}
