import Foundation
import WatchConnectivity

/// Sends camera alerts, corner call-outs, run start/stop and speed to the
/// Apple Watch app, which taps your wrist. Keys match WatchModel on the watch.
/// Does nothing when no watch is paired or the watch app isn't installed.
final class WatchBridge: NSObject, WCSessionDelegate {
    static let shared = WatchBridge()
    private var lastSpeedSent = Date.distantPast

    func activate() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    private var ready: Bool {
        WCSession.isSupported() && WCSession.default.activationState == .activated
            && WCSession.default.isPaired && WCSession.default.isWatchAppInstalled
    }

    private func send(_ m: [String: Any]) {
        guard ready else { return }
        if WCSession.default.isReachable {
            WCSession.default.sendMessage(m, replyHandler: nil, errorHandler: nil)
        } else if m["t"] as? String == "run" {
            try? WCSession.default.updateApplicationContext(m)   // delivered when the watch app opens
        }
    }

    func camera(_ text: String, over: Bool) { send(["t": "camera", "text": text, "over": over]) }
    func cue(_ text: String, pan: Double) { send(["t": "cue", "text": text, "side": pan < 0 ? "left" : "right"]) }
    func run(started: Bool, name: String) { send(["t": "run", "state": started ? "start" : "stop", "name": name]) }

    /// At most once a second.
    func speed(_ mph: Double?, limit: Int?) {
        guard Date().timeIntervalSince(lastSpeedSent) >= 1 else { return }
        lastSpeedSent = Date()
        var m: [String: Any] = ["t": "speed"]
        if let mph { m["mph"] = Int(mph.rounded()) }
        if let limit { m["limit"] = limit }
        send(m)
    }

    func session(_ s: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {}
    func sessionDidBecomeInactive(_ s: WCSession) {}
    func sessionDidDeactivate(_ s: WCSession) { s.activate() }
}
