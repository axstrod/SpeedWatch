import Foundation

/// How gently a whole drive was driven, from GPS alone, so it works wherever
/// the phone sits and on every recorded drive.
///
/// Each time the driver brakes, speeds up or turns is one "input", scored by
/// its strongest moment: a gentle one is worth about 90, a hard one under 40.
/// The drive's score is the average input, so cruising on a freeway adds
/// nothing and going faster never helps: more speed only means more g-force.
///
/// Runs in The Twisties also have a corner score from the motion sensor
/// (`SmoothnessScorer`). That one ranks a single road; this one ranks a week.
struct DriveSmoothness {
    struct Result: Equatable {
        var score: Double
        var inputs: Int
        /// Real turns (45 degrees or more), which trains don't make.
        var turns: Int
    }

    // Tunables (g, seconds, m/s)
    static let scale = 0.42
    static let startG = 0.08, countG = 0.10, endG = 0.05
    static let maxGap = 6.0
    static let minTurnMps = 3.0
    static let glitchG = 1.2                  // no road car: a GPS jump
    static let turnDeg = 45.0
    /// Fewer inputs than this isn't enough to score a drive.
    static let minInputs = 5

    /// One brake, one push on the gas or one turn, while it lasts.
    private struct Track {
        var smoothed = 0.0
        var sign = 0.0
        var peak = 0.0
        var degrees = 0.0
        /// Where and when it was strongest.
        var at: (lat: Double, lng: Double, time: Date) = (0, 0, .distantPast)

        /// Adds a reading; returns the input that just ended, if one did.
        mutating func add(_ g: Double, degrees d: Double = 0, at p: (lat: Double, lng: Double, time: Date)) -> Track? {
            smoothed = smoothed * 0.4 + g * 0.6
            var ended: Track?
            if sign != 0, smoothed * sign < DriveSmoothness.endG { ended = close() }
            if sign == 0, abs(smoothed) >= DriveSmoothness.startG { sign = smoothed > 0 ? 1 : -1 }
            if sign != 0 {
                if abs(smoothed) > peak { peak = abs(smoothed); at = p }
                degrees += d
            }
            return ended
        }

        mutating func close() -> Track? {
            defer { sign = 0; peak = 0; degrees = 0 }
            return sign != 0 && peak >= DriveSmoothness.countG ? self : nil
        }
    }

    private var last: (mps: Double, course: Double, time: Date)?
    private var pedal = Track()
    private var wheel = Track()
    private var sum = 0.0
    private(set) var inputs = 0
    private(set) var turns = 0
    /// Hard moments, the strongest of each kind and what cost points (event
    /// times count from 1970 until TripRecorder makes them relative).
    private(set) var detail = DriveDetail()

    /// `mps` and `course` as GPS reports them; negative means unknown.
    mutating func add(mps: Double, course: Double, at time: Date, speedAccuracy: Double = -1, lat: Double = 0, lng: Double = 0) {
        guard mps >= 0, speedAccuracy <= TripRecorder.maxSpeedAccuracy else { breakOff(); return }
        defer { last = (mps, course, time) }
        guard let p = last else { return }
        let dt = time.timeIntervalSince(p.time)
        guard dt >= 0.3, dt <= Self.maxGap else { settle(); return }
        let g = (mps - p.mps) / dt / 9.80665
        guard abs(g) < Self.glitchG else { settle(); return }
        count(pedal.add(g, at: (lat, lng, time)))

        let v = (mps + p.mps) / 2
        guard course >= 0, p.course >= 0, v >= Self.minTurnMps else { count(wheel.close(), turn: true); wheel.smoothed = 0; return }
        var d = (course - p.course).truncatingRemainder(dividingBy: 360)
        if d > 180 { d -= 360 }
        if d < -180 { d += 360 }
        let side = v * d * .pi / 180 / dt / 9.80665
        guard abs(side) < Self.glitchG else { count(wheel.close(), turn: true); wheel.smoothed = 0; return }
        count(wheel.add(side, degrees: d, at: (lat, lng, time)), turn: true)
    }

    /// The drive's score, or nil when there was too little to go on.
    func result() -> Result? {
        var s = self
        s.settle()
        guard s.inputs >= Self.minInputs else { return nil }
        return Result(score: s.sum / Double(s.inputs), inputs: s.inputs, turns: s.turns)
    }

    /// The private numbers, with a brake or turn still going when the drive ended.
    func finishedDetail() -> DriveDetail {
        var s = self
        s.settle()
        return s.detail
    }

    static func score(peakG: Double) -> Double { 100 * exp(-pow(peakG / scale, 2)) }

    private mutating func breakOff() { settle(); last = nil }

    private mutating func settle() {
        count(pedal.close())
        count(wheel.close(), turn: true)
        pedal.smoothed = 0; wheel.smoothed = 0
    }

    private mutating func count(_ t: Track?, turn: Bool = false) {
        guard let t else { return }
        sum += Self.score(peakG: t.peak)
        inputs += 1
        let lost = 100 - Self.score(peakG: t.peak)
        let kind: DriveDetail.Kind = turn ? .corner : t.sign < 0 ? .brake : .launch
        switch kind {
        case .brake: detail.lostBrake += lost; detail.peakBrake = max(detail.peakBrake, t.peak)
        case .launch: detail.lostLaunch += lost; detail.peakLaunch = max(detail.peakLaunch, t.peak)
        default: detail.lostCorner += lost; detail.peakCorner = max(detail.peakCorner, t.peak)
        }
        if let limit = DriveDetail.limits[kind], t.peak >= limit {
            detail.events.append(.init(kind: kind, t: t.at.time.timeIntervalSince1970, lat: t.at.lat, lng: t.at.lng, value: t.peak))
        }
        if turn, abs(t.degrees) >= Self.turnDeg { turns += 1 }
    }
}
