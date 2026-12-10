import Foundation

/// Something the driver hears about on a run, at a distance along the route.
struct RunCue: Equatable, Identifiable {
    enum Kind: Equatable {
        case corner(direction: Corner.Direction, grade: Int, tightening: Bool, long: Bool)
        case junction(instruction: String, road: String)
        case camera(street: String, limitMph: Int?)
        case rally(name: String)
        case straight(lengthM: Double)
        case finish
    }
    var along: Double
    var kind: Kind
    /// Coordinate as [lat, lng] (junctions and rally points are rerouting targets).
    var point: [Double]
    var id: String { "\(Int(along))-\(label)" }

    /// Short text for the banner: "LEFT 3", "STAY ON SKYLINE BLVD", "CAMERA 35".
    var label: String {
        switch kind {
        case .corner(let d, let g, let t, let l):
            return [l ? "long" : nil, d.rawValue, g == 1 ? "hairpin" : "\(g)", t ? "tightening" : nil]
                .compactMap { $0 }.joined(separator: " ")
        case .junction(let i, _): return i
        case .camera(let s, let lim): return "Camera \(lim.map { "\($0)" } ?? "") \(s)".replacingOccurrences(of: "  ", with: " ")
        case .rally(let n): return "Rally: \(n)"
        case .straight(let m): return "Long straight \(Int(m * 3.28084 / 100) * 100) ft"
        case .finish: return "Finish"
        }
    }

    var isJunction: Bool { if case .junction = kind { return true }; return false }
    var isCorner: Bool { if case .corner = kind { return true }; return false }
}

/// Run-mode guidance: corner-level call-outs, junction discipline, camera
/// call-outs in the same countdown, GPS-loss freeze. Pure, so it is unit-tested.
struct RunGuide {
    enum Event: Equatable {
        case speak(String)
        /// A corner call-out placed left or right in the stereo field (-1 left … +1 right).
        case callout(String, pan: Double)
        case chime                       // missed turn
        case missedTurn(target: [Double], name: String)
        case signalLost
        case arrived
    }

    // Tunables
    static let countdownM = 91.44                 // 300 ft: switch to the visual bar
    static let cornerLeadSeconds = 4.5
    static let minCornerLeadM = 70.0
    static let junctionFarM = 400.0
    static let cameraLeadM = 250.0
    static let rallyLeadM = 300.0
    static let chainM = 60.0                      // corners this close are said together
    static let gpsLostAfter: TimeInterval = 6
    static let badAccuracyM = 65.0
    static let missedLookbackM = 500.0

    private(set) var progress: RouteProgress
    let cues: [RunCue]
    let firstRoad: String

    private(set) var next = 0
    private(set) var frozen = false
    private(set) var lastFixAt: Date?
    private(set) var stayOn: String
    private(set) var missedTurns = 0
    private var spoken: Set<String> = []
    private var lostAnnounced = false
    private var lastSpeed = 0.0

    init(points: [[Double]], cues: [RunCue], firstRoad: String) {
        progress = RouteProgress(points: points, maneuvers: [])
        self.cues = cues.sorted { $0.along < $1.along }
        self.firstRoad = firstRoad
        stayOn = firstRoad
    }

    // MARK: Read-outs

    var along: Double { progress.along }
    var total: Double { progress.total }
    var nextCue: RunCue? { next < cues.count ? cues[next] : nil }
    var distanceToNext: Double? { nextCue.map { max(0, $0.along - progress.along) } }
    /// 0…1 fill of the countdown bar inside 300 ft, nil further out.
    var countdown: Double? {
        guard let d = distanceToNext, d <= Self.countdownM else { return nil }
        return 1 - d / Self.countdownM
    }
    var nextRally: RunCue? {
        cues.first { if case .rally = $0.kind { return $0.along > progress.along }; return false }
    }
    var arrived: Bool { progress.arrived }

    // MARK: Updates

    /// A new GPS fix. `accuracy` is horizontal accuracy in metres (negative = invalid).
    mutating func update(lat: Double, lng: Double, speedMps: Double, accuracy: Double, now: Date) -> [Event] {
        if accuracy < 0 || accuracy > Self.badAccuracyM {
            return tick(now: now, badFix: true)
        }
        lastFixAt = now
        lastSpeed = speedMps
        if frozen { frozen = false; lostAnnounced = false }     // resume silently
        var events: [Event] = []
        for e in progress.update(.init(lat: lat, lng: lng), now: now) {
            switch e {
            case .arrived:
                return [.speak("Finish. Nice run."), .arrived]
            case .reroute:
                if let missed = missedJunction() {
                    missedTurns += 1
                    return [.chime, .missedTurn(target: missed.point, name: Self.road(from: missed))]
                }
                events.append(.chime)
            case .speak:
                break
            }
        }
        // Drop cues we've passed; junctions update "stay on".
        while let c = nextCue, c.along < progress.along - 10 {
            if case .junction(_, let road) = c.kind, !road.isEmpty { stayOn = road }
            next += 1
        }
        events += announcements(speedMps: speedMps)
        return events
    }

    /// Called on a timer: detects GPS loss when fixes stop (6 s) or go bad (2 s).
    mutating func tick(now: Date, badFix: Bool = false) -> [Event] {
        // Stopped (lights, regroup): iOS may pause fixes; that isn't lost signal.
        guard let last = lastFixAt, lastSpeed > 3 else { return [] }
        let gap = now.timeIntervalSince(last)
        guard badFix ? gap > 2 : gap > Self.gpsLostAfter else { return [] }
        frozen = true
        guard !lostAnnounced else { return [] }
        lostAnnounced = true
        return [.signalLost, .speak("Signal lost")]
    }

    /// After a missed turn, the detour reached the junction again: carry on.
    mutating func resume(at lat: Double, lng: Double, now: Date) {
        _ = progress.update(.init(lat: lat, lng: lng), now: now)
    }

    // MARK: Internals

    private mutating func announcements(speedMps: Double) -> [Event] {
        guard let c = nextCue, let d = distanceToNext else { return [] }
        var out: [Event] = []
        switch c.kind {
        case .junction(let instruction, _):
            if d <= Self.junctionFarM, d > 120, spoken.insert("\(c.id)#far").inserted {
                out.append(.speak("In \(RouteProgress.spokenDistance(d)), \(RouteProgress.lowerFirst(instruction))"))
            }
            if d <= max(Self.minCornerLeadM, speedMps * Self.cornerLeadSeconds), spoken.insert("\(c.id)#near").inserted {
                spoken.insert("\(c.id)#far")
                out.append(.speak(instruction))
            }
        case .corner:
            let lead = max(Self.minCornerLeadM, speedMps * Self.cornerLeadSeconds)
            if d <= lead, spoken.insert(c.id).inserted {
                var text = c.label
                // Chain the following corner if it comes right after: "left 3 into right 4".
                if next + 1 < cues.count, cues[next + 1].isCorner, cues[next + 1].along - c.along < Self.chainM {
                    text += " into " + cues[next + 1].label
                    spoken.insert(cues[next + 1].id)
                }
                out.append(.callout(text, pan: Self.pan(for: c)))
            }
        case .camera:
            break   // shown in the countdown; the camera alert engine does the speaking (heading-gated)
        case .rally(let name):
            if d <= Self.rallyLeadM, spoken.insert(c.id).inserted {
                out.append(.speak("Rally point ahead, \(name)"))
            }
        case .straight:
            if d <= 30, spoken.insert(c.id).inserted {
                out.append(.speak("Long straight. Pass only on the dashed yellow."))
            }
        case .finish:
            break
        }
        return out
    }

    /// The junction we most likely missed: the last one at or just behind us.
    private func missedJunction() -> RunCue? {
        cues.last { $0.isJunction && $0.along <= progress.along + 80 && $0.along >= progress.along - Self.missedLookbackM }
    }

    /// Where a corner call-out sits: left corners on the left, right on the right;
    /// hairpins and grade 2 hard over, the rest partly so speech stays clear.
    static func pan(for cue: RunCue) -> Double {
        guard case .corner(let d, let g, _, _) = cue.kind else { return 0 }
        let amount = g <= 2 ? 1.0 : 0.7
        return d == .left ? -amount : amount
    }

    static func road(from cue: RunCue) -> String {
        if case .junction(_, let r) = cue.kind { return r }
        return ""
    }

    /// "Turn right onto Skyline Blvd" → "Skyline Blvd".
    static func roadName(in instruction: String) -> String {
        for marker in [" onto ", " on ", " toward "] {
            if let r = instruction.range(of: marker) {
                return String(instruction[r.upperBound...]).trimmingCharacters(in: .whitespaces)
            }
        }
        return ""
    }
}
