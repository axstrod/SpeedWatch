import ActivityKit
import Foundation

/// Starts, updates and ends the lock-screen / Dynamic Island drive card.
/// Updates are throttled: only when something visible changes, at most
/// every 2 seconds (speed jitter of 1 mph doesn't count).
@MainActor
final class DriveLiveActivity {
    static let shared = DriveLiveActivity()
    static let defaultsKey = "liveActivity"

    private var activity: Activity<DriveActivityAttributes>?
    private var last: DriveActivityAttributes.ContentState?
    private var lastSent = Date.distantPast
    /// Set by navigation and runs; shown under the speed.
    var next: String?
    /// Distance to `next`, from navigation.
    var nextIn: String?
    var title = "Driving"

    var enabled: Bool { UserDefaults.standard.object(forKey: Self.defaultsKey) as? Bool ?? true }

    func start(title: String = "Driving") {
        self.title = title
        guard enabled, activity == nil, ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let state = DriveActivityAttributes.ContentState(speedMph: 0, limitMph: nil, over: false, alert: nil, next: next, nextIn: nextIn)
        do {
            activity = try Activity.request(attributes: DriveActivityAttributes(title: title),
                                            content: .init(state: state, staleDate: nil))
            last = state
            print("SpeedWatch LIVE ACTIVITY started"); fflush(stdout)
        } catch {
            print("SpeedWatch LIVE ACTIVITY unavailable: \(error.localizedDescription)"); fflush(stdout)
        }
    }

    func update(speedMph: Double?, limitMph: Int?, over: Bool, alert: String?, now: Date = Date()) {
        guard let activity else { return }
        let state = DriveActivityAttributes.ContentState(speedMph: Int((speedMph ?? 0).rounded()), limitMph: limitMph,
                                                         over: over, alert: alert, next: next, nextIn: nextIn)
        guard Self.shouldSend(state, after: last, lastSent: lastSent, now: now) else { return }
        last = state; lastSent = now
        Task { await activity.update(.init(state: state, staleDate: now.addingTimeInterval(120))) }
    }

    func end() {
        guard let a = activity else { return }
        activity = nil; last = nil; next = nil; nextIn = nil
        Task { await a.end(nil, dismissalPolicy: .immediate) }
    }

    /// Something the driver would notice changed, and not more than every 2 s
    /// (alerts and over-limit go out at once).
    nonisolated static func shouldSend(_ s: DriveActivityAttributes.ContentState, after prev: DriveActivityAttributes.ContentState?,
                                       lastSent: Date, now: Date) -> Bool {
        guard let p = prev else { return true }
        if s.alert != p.alert || s.over != p.over || s.next != p.next { return true }
        guard now.timeIntervalSince(lastSent) >= 2 else { return false }
        return abs(s.speedMph - p.speedMph) >= 2 || s.limitMph != p.limitMph || s.nextIn != p.nextIn
    }
}
