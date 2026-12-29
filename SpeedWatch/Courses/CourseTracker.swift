import Foundation

/// Follows one custom drive from its start to its finish and scores how gently
/// it was driven. Pure: no CoreLocation, so it can be tested.
///
/// The road is cut into checkpoints about every 330 feet. They have to be
/// passed in order, in the direction the drive was made, with almost none
/// missed, so shortcuts and driving it backwards don't count. There is no
/// clock: stopping for a view, a cyclist or a photo costs nothing.
struct CourseTracker {
    struct Fix {
        var lat: Double, lng: Double
        var mps: Double
        var course: Double
        var time: Date
        var speedAccuracy: Double = -1
    }

    struct Result: Equatable {
        /// 0 to 100, or nil when there was too little braking and turning to score.
        var smooth: Double?
        var inputs: Int
        var movingSeconds: Double
        var maxMph: Double
    }

    enum Event: Equatable { case started, finished(Result), left }

    static let spacing = 100.0, reach = 60.0
    /// This far without passing the next checkpoint means you've left the drive.
    static let lostM = 1609.344
    static let missShare = 0.05

    let checkpoints: [[Double]]
    /// Next checkpoint to pass; 0 = not at the start yet.
    private(set) var next = 0
    private(set) var missed = 0
    private(set) var isFinished = false
    private var driven = 0.0            // metres since the last checkpoint
    private var last: Fix?
    private var scorer = DriveSmoothness()
    private var movingSeconds = 0.0
    private var maxMps = 0.0

    init(line: [[Double]]) { checkpoints = CourseMath.checkpoints(line, spacing: Self.spacing) }

    var isRunning: Bool { next > 0 && !isFinished }
    var fraction: Double { checkpoints.count > 1 ? Double(max(0, next - 1)) / Double(checkpoints.count - 1) : 0 }

    mutating func update(_ f: Fix) -> Event? {
        guard !isFinished, checkpoints.count > 1 else { return nil }
        let prev = last
        last = f
        let here = [f.lat, f.lng]

        // At the start line (also while waiting there): begin from here.
        if next <= 1, RouteProgress.metres(here, checkpoints[0]) <= Self.reach {
            let first = next == 0
            begin()
            score(f, after: nil)
            return first ? .started : nil
        }
        guard next > 0, let prev else { return nil }

        let from = [prev.lat, prev.lng]
        let step = RouteProgress.metres(from, here)
        driven += step
        score(f, after: prev)
        pass(from, here, step: step)

        if next == checkpoints.count {
            guard Double(missed) <= max(1, Double(checkpoints.count) * Self.missShare) else { next = 0; return .left }
            isFinished = true
            let r = scorer.result()
            return .finished(Result(smooth: r?.score, inputs: r?.inputs ?? 0, movingSeconds: movingSeconds,
                                    maxMph: maxMps * 2.236936))
        }
        if driven > Self.lostM { next = 0; return .left }
        return nil
    }

    /// Ticks off checkpoints near the stretch just driven. One further along
    /// only counts once you've driven about that far, so the other side of a
    /// hairpin can't be mistaken for progress.
    private mutating func pass(_ a: [Double], _ b: [Double], step: Double) {
        var j = next
        while j < checkpoints.count, driven >= 0.5 * Self.spacing * Double(j - next + 1) {
            let c = RouteProgress.Fix(lat: checkpoints[j][0], lng: checkpoints[j][1])
            if RouteProgress.distanceToSegment(c, a, b).0 <= Self.reach {
                missed += j - next
                driven = min(max(0, driven - Self.spacing * Double(j - next + 1)), step)
                next = j + 1
            }
            j += 1
            if j < next { j = next }
        }
    }

    private mutating func begin() {
        next = 1; missed = 0; driven = 0
        scorer = DriveSmoothness(); movingSeconds = 0; maxMps = 0
    }

    private mutating func score(_ f: Fix, after prev: Fix?) {
        scorer.add(mps: f.mps, course: f.course, at: f.time, speedAccuracy: f.speedAccuracy)
        guard f.mps >= 0, f.speedAccuracy <= TripRecorder.maxSpeedAccuracy else { return }
        if let prev, f.mps >= TripRecorder.movingMps {
            movingSeconds += min(10, max(0, f.time.timeIntervalSince(prev.time)))
        }
        // Two readings in a row, so one GPS spike isn't a speed.
        if let prev, prev.mps >= 0 { maxMps = max(maxMps, min(prev.mps, f.mps)) }
    }
}

/// One finished run of a custom drive, kept on the phone.
struct CourseRun: SyncedRecord {
    enum Counts: String, Codable {
        case yes, wrongVehicle, speeding, tooSlow, noScore
        var reason: String {
            switch self {
            case .yes: "Counts for the course record."
            case .wrongVehicle: "Only cars and motorcycles count."
            case .speeding: "Speeding on this run, so it doesn't count."
            case .tooSlow: "Much slower than normal traffic, so it doesn't count."
            case .noScore: "Too little braking and turning to score."
            }
        }
    }

    var id = UUID()
    /// The saved drive or the published one.
    var courseID: UUID
    /// Set when it should go on the published drive's leaderboard.
    var serverID: UUID?
    var finishedAt: Date
    var smooth: Double?
    var inputs: Int
    var counts: Counts
    /// Only for your own page. Never sent, never ranked.
    var movingSeconds: Double
    var maxMph: Double
    var createdAt = Date()
    var updatedAt = Date()
    /// pendingUpload until the leaderboard has it.
    var syncState: SyncState = .localOnly

    /// Never faster is better: going over the limit or over 90 mph rules a run
    /// out, and crawling to protect a score does too.
    static func judge(_ r: CourseTracker.Result, kind: VehicleKind, overLimit: Int, expectedSeconds: Double) -> Counts {
        guard kind == .car || kind == .motorcycle else { return .wrongVehicle }
        guard overLimit == 0, r.maxMph <= DriverBoard.maxMph else { return .speeding }
        guard r.smooth != nil else { return .noScore }
        guard expectedSeconds <= 0 || r.movingSeconds <= expectedSeconds * 2.5 else { return .tooSlow }
        return .yes
    }
}
