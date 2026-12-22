import CoreLocation
import Observation
import SwiftUI

/// A past drive replayed in real time: where you were at this many seconds
/// into the same trip last time. Pure, so it can be tested.
struct GhostTrack: Equatable {
    var tripID: UUID
    var date: Date
    var points: [CLLocationCoordinate2D]
    /// Seconds since the start, one per point, increasing.
    var times: [Double]
    var duration: Double { times.last ?? 0 }

    static func == (a: GhostTrack, b: GhostTrack) -> Bool { a.tripID == b.tripID }

    /// Nil when the trip has no timing (recorded before ghosts existed).
    init?(_ t: TripRecord) {
        let timed = t.path.filter { $0.count >= 3 }
        guard timed.count >= 2, timed.count == t.path.count else { return nil }
        tripID = t.id
        date = t.start
        points = timed.map { .init(latitude: $0[0], longitude: $0[1]) }
        var ts: [Double] = []
        for p in timed { ts.append(max(p[2], ts.last ?? 0)) }
        times = ts
        guard duration > 30 else { return nil }
    }

    /// Where the ghost is `t` seconds in (parked at the end after that).
    func position(at t: Double) -> CLLocationCoordinate2D {
        guard let last = points.last else { return kCLLocationCoordinate2DInvalid }
        if t <= 0 { return points[0] }
        guard t < duration else { return last }
        var hi = times.firstIndex { $0 >= t } ?? times.count - 1
        hi = max(hi, 1)
        let lo = hi - 1
        let span = times[hi] - times[lo]
        let f = span > 0 ? (t - times[lo]) / span : 1
        let a = points[lo], b = points[hi]
        return .init(latitude: a.latitude + (b.latitude - a.latitude) * f,
                     longitude: a.longitude + (b.longitude - a.longitude) * f)
    }

    /// When the ghost passed the point nearest to `p` (searching from `from`
    /// so loops and out-and-backs don't jump), and how far off the path `p` is.
    func timeNear(_ p: CLLocationCoordinate2D, from: Int = 0, window: Int = 400) -> (time: Double, index: Int, offM: Double) {
        let here = CLLocation(latitude: p.latitude, longitude: p.longitude)
        var best = (time: 0.0, index: from, offM: Double.infinity)
        let end = min(points.count, from + window)
        for i in max(0, from)..<end {
            let d = here.distance(from: CLLocation(latitude: points[i].latitude, longitude: points[i].longitude))
            if d < best.offM { best = (times[i], i, d) }
        }
        return best
    }

    /// The most recent recorded trip (car or motorcycle) that started near
    /// `origin` and ended near `destination`.
    static func find(in trips: [TripRecord], from origin: CLLocationCoordinate2D, to destination: CLLocationCoordinate2D,
                     within m: Double = 400) -> GhostTrack? {
        let o = CLLocation(latitude: origin.latitude, longitude: origin.longitude)
        let d = CLLocation(latitude: destination.latitude, longitude: destination.longitude)
        return trips
            .filter { $0.kind.roadAlerts }
            .filter { o.distance(from: CLLocation(latitude: $0.startLat, longitude: $0.startLng)) <= m }
            .filter { d.distance(from: CLLocation(latitude: $0.endLat, longitude: $0.endLng)) <= m }
            .sorted { $0.start > $1.start }
            .lazy.compactMap(GhostTrack.init).first
    }
}

/// The live Ghost during navigation (Premium). Shows a marker where your last
/// drive on this trip was at the same moment, and the time gap. Visual only:
/// no score, no voice, and it pauses after a speed alert.
@MainActor
@Observable
final class GhostSession {
    static let shared = GhostSession()
    static let enabledKey = "ghostOn"

    /// The Ghost switch on the route card and the navigation banner.
    var isOn: Bool = UserDefaults.standard.bool(forKey: GhostSession.enabledKey) {
        didSet { UserDefaults.standard.set(isOn, forKey: Self.enabledKey) }
    }
    private(set) var track: GhostTrack?
    private(set) var ghost: CLLocationCoordinate2D?
    /// Seconds: positive = the ghost is ahead of you.
    private(set) var gap: Double?
    private(set) var paused = false
    private(set) var offRoute = false

    @ObservationIgnored private var startedAt: Date?
    @ObservationIgnored private var cursor = 0
    @ObservationIgnored private var overLimitSeen = 0
    @ObservationIgnored private var pausedUntil: Date?
    @ObservationIgnored private var timer: Timer?

    var isAvailable: Bool { track != nil }
    var isShowing: Bool { isOn && track != nil && Premium.isActive }

    /// Looks for a past drive matching this trip (call when a route is planned).
    func prepare(from origin: CLLocationCoordinate2D?, to destination: CLLocationCoordinate2D, history: HistoryStore = .shared) {
        stop()
        guard let origin else { track = nil; return }
        track = GhostTrack.find(in: history.trips, from: origin, to: destination)
    }

    func start(overLimitCount: Int) {
        guard track != nil else { return }
        startedAt = Date()
        cursor = 0
        overLimitSeen = overLimitCount
        ghost = track?.points.first
        gap = nil
        timer?.invalidate()
        // Moves the ghost smoothly between GPS fixes.
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    func stop() {
        timer?.invalidate(); timer = nil
        startedAt = nil; ghost = nil; gap = nil; paused = false; offRoute = false
    }

    private func tick() {
        guard let track, let startedAt else { return }
        ghost = track.position(at: Date().timeIntervalSince(startedAt))
        if let until = pausedUntil, Date() > until { pausedUntil = nil; paused = false }
    }

    /// Each GPS fix while navigating.
    func update(_ l: CLLocation, overLimitCount: Int) {
        guard let track, let startedAt else { return }
        if overLimitCount > overLimitSeen {
            overLimitSeen = overLimitCount
            paused = true
            pausedUntil = Date().addingTimeInterval(30)
        }
        let m = track.timeNear(l.coordinate, from: max(0, cursor - 20))
        offRoute = m.offM > 150
        guard !offRoute else { gap = nil; return }
        cursor = m.index
        let elapsed = l.timestamp.timeIntervalSince(startedAt)
        gap = elapsed - m.time
    }

    static func gapText(_ g: Double) -> String {
        let s = Int(abs(g).rounded())
        let t = s < 60 ? "\(s) s" : "\(s / 60):\(String(format: "%02d", s % 60))"
        if s < 2 { return "Even with the ghost" }
        return g > 0 ? "Ghost \(t) ahead" : "You're \(t) ahead"
    }
}

/// The Ghost switch, with the date of the drive it replays.
struct GhostToggle: View {
    @State private var ghost = GhostSession.shared
    @State private var showPaywall = false
    var compact = false

    var body: some View {
        if let t = ghost.track {
            if Premium.isActive {
                Toggle(isOn: $ghost.isOn) {
                    Label {
                        VStack(alignment: .leading, spacing: 0) {
                            Text("Ghost").font(.subheadline.weight(.semibold))
                            if !compact {
                                Text("Your drive here on \(t.date.formatted(date: .abbreviated, time: .omitted)) · \(TripMath.duration(t.duration))")
                                    .font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                    } icon: { Image(systemName: "figure.walk.motion").foregroundStyle(.cyan) }
                }
                .tint(.cyan)
                .accessibilityIdentifier("ghostToggle")
            } else {
                Button { showPaywall = true } label: {
                    Label("Ghost: replay your last drive here (Premium)", systemImage: "crown.fill")
                        .font(.caption).foregroundStyle(.orange)
                }
                .buttonStyle(.plain)
                .sheet(isPresented: $showPaywall) { PaywallSheet(feature: .ghost) }
            }
        }
    }
}

/// "Ghost 12 s ahead", shown under the navigation banner.
struct GhostPill: View {
    @State private var ghost = GhostSession.shared

    var body: some View {
        if ghost.isShowing {
            HStack(spacing: 8) {
                Image(systemName: "figure.walk.motion").foregroundStyle(.cyan)
                Text(label).font(.subheadline.weight(.semibold).monospacedDigit())
                Spacer(minLength: 4)
                Button { ghost.isOn = false } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    .accessibilityLabel("Turn off Ghost")
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(.ultraThinMaterial, in: Capsule())
            .padding(.horizontal)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("ghostPill")
        }
    }

    private var label: String {
        if ghost.paused { return "Ghost paused: speed alert" }
        if ghost.offRoute { return "Ghost: different route from last time" }
        guard let g = ghost.gap else { return "Ghost is with you" }
        return GhostSession.gapText(g)
    }
}
