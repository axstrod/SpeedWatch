import AVFoundation
import CoreLocation
import CoreMotion
import Foundation
import Observation
import SwiftUI
import simd

/// One call-out on a trail line, placed by distance from the line's first point.
struct BikeCue: Hashable {
    enum Kind: String { case turn, tight, switchback, steep, jump }
    enum Side: String { case left, right, none }
    var kind: Kind
    var side: Side
    var atM: Double

    /// What the coach says, as a local would call it.
    var text: String {
        switch kind {
        case .switchback: "Switchback \(side.rawValue)"
        case .tight: "Tight \(side.rawValue)"
        case .turn: side == .left ? "Left" : "Right"
        case .steep: "Steep drop"
        case .jump: "Jump"
        }
    }

    var pan: Double { side == .left ? -0.8 : side == .right ? 0.8 : 0 }

    /// The same cue seen riding the line the other way.
    func reversed(length: Double) -> BikeCue {
        BikeCue(kind: kind, side: side == .left ? .right : side == .right ? .left : .none, atM: length - atM)
    }
}

/// Pure geometry for the ride coach, so it can be unit-tested.
enum BikeCoachMath {
    static let step = 5.0            // resample spacing (m)
    static let window = 3            // points each side for heading change → 15 m
    static let turnDeg = 45.0        // heading change over the window that counts as a turn
    static let tightDeg = 75.0
    static let switchbackDeg = 120.0
    static let steepGrade = -0.25    // 25 % downhill over 20 m

    /// Local metres around the first point.
    static func project(_ line: [[Double]]) -> [SIMD2<Double>] {
        guard let o = line.first else { return [] }
        let kx = 111_320 * cos(o[0] * .pi / 180), ky = 110_540.0
        return line.map { SIMD2(($0[1] - o[1]) * kx, ($0[0] - o[0]) * ky) }
    }

    static func resample(_ p: [SIMD2<Double>], step: Double = step) -> [SIMD2<Double>] {
        guard var prev = p.first else { return [] }
        var out = [prev]
        var carry = 0.0
        for q in p.dropFirst() {
            var seg = simd_length(q - prev)
            var a = prev
            while carry + seg >= step {
                let need = step - carry
                let f = need / seg
                a = a + (q - a) * f
                out.append(a)
                seg -= need
                carry = 0
            }
            carry += seg
            prev = q
        }
        if let last = p.last, simd_length(last - out.last!) > step / 2 { out.append(last) }
        return out
    }

    static func wrap(_ d: Double) -> Double {
        var d = d
        while d > 180 { d -= 360 }
        while d < -180 { d += 360 }
        return d
    }

    /// Turns and switchbacks along a line, in the line's own direction.
    static func corners(_ line: [[Double]]) -> [BikeCue] {
        let p = resample(project(line))
        guard p.count > 2 * window + 2 else { return [] }
        // Plain steps: Xcode 26 gives up type-checking this as one map expression.
        var h: [Double] = []
        h.reserveCapacity(p.count - 1)
        for k in 1..<p.count {
            let dx: Double = p[k].x - p[k - 1].x
            let dy: Double = p[k].y - p[k - 1].y
            h.append(atan2(dy, dx) * 180.0 / Double.pi)
        }
        let n = h.count - window
        guard n > 0 else { return [] }
        var d: [Double] = []
        d.reserveCapacity(n)
        for k in 0..<n { d.append(wrap(h[k + window] - h[k])) }
        var cues: [BikeCue] = []
        var i = 0
        while i < d.count {
            guard abs(d[i]) >= turnDeg else { i += 1; continue }
            let sign = d[i] > 0 ? 1.0 : -1.0
            var j = i
            while j + 1 < d.count, d[j + 1] * sign >= turnDeg * 0.6 { j += 1 }
            let total = abs(wrap(h[min(h.count - 1, j + window)] - h[i]))
            let peak = (i...j).map { abs(d[$0]) }.max() ?? 0
            let turn = max(total, peak)
            let kind: BikeCue.Kind = turn >= switchbackDeg ? .switchback : turn >= tightDeg ? .tight : .turn
            // left = counter-clockwise in a north-up x/y frame
            let side: BikeCue.Side = sign > 0 ? .left : .right
            cues.append(BikeCue(kind: kind, side: side, atM: Double(i) * step))
            i = j + window
        }
        return cues
    }

    /// Steep downhill pitches from a [miles, feet] profile, in the line's direction.
    static func steeps(profile: [[Double]], lengthM: Double) -> [BikeCue] {
        guard profile.count > 2 else { return [] }
        let pts = profile.map { (m: $0[0] * 1609.344, ft: $0[1]) }
        var cues: [BikeCue] = []
        var lastAt = -1000.0
        var j = 0
        for i in 0..<pts.count {
            while j < pts.count - 1, pts[j].m - pts[i].m < 20 { j += 1 }
            let run = pts[j].m - pts[i].m
            guard run >= 15 else { continue }
            let grade = (pts[j].ft - pts[i].ft) * 0.3048 / run
            if grade <= steepGrade, pts[i].m - lastAt > 60 {
                cues.append(BikeCue(kind: .steep, side: .none, atM: min(lengthM, pts[i].m)))
                lastAt = pts[i].m
            }
        }
        return cues
    }

    static func length(_ p: [SIMD2<Double>]) -> Double {
        zip(p, p.dropFirst()).reduce(0) { $0 + simd_length($1.1 - $1.0) }
    }

    /// Distance along the line of the closest point to `q`, and how far off the line `q` is.
    static func locate(_ q: SIMD2<Double>, on p: [SIMD2<Double>]) -> (along: Double, off: Double) {
        var best = (along: 0.0, off: Double.infinity)
        var run = 0.0
        for (a, b) in zip(p, p.dropFirst()) {
            let ab = b - a
            let l2 = simd_length_squared(ab)
            let t = l2 > 0 ? max(0, min(1, simd_dot(q - a, ab) / l2)) : 0
            let c = a + ab * t
            let dist = simd_length(q - c)
            if dist < best.off { best = (run + sqrt(l2) * t, dist) }
            run += sqrt(l2)
        }
        return best
    }
}

/// A jump the rider caught air on, remembered so the coach can call it next time.
struct BikeJumpSpot: Codable, Hashable {
    var trailID: String
    var lat: Double
    var lng: Double
    var seconds: Double
}

/// Premium ride coach: while a ride is recording, finds the trail you're on and calls the
/// turns, switchbacks, steep drops and jumps coming up, panned left or right.
@MainActor
@Observable
final class BikeCoach {
    static let shared = BikeCoach()
    static let jumpsKey = "bikeJumpSpots"

    var enabled: Bool { didSet { defaults.set(enabled, forKey: "bikeCoach") } }
    var callTurns: Bool { didSet { defaults.set(callTurns, forKey: "bikeCoachTurns") } }
    var callSteep: Bool { didSet { defaults.set(callSteep, forKey: "bikeCoachSteep") } }
    var callJumps: Bool { didSet { defaults.set(callJumps, forKey: "bikeCoachJumps") } }
    /// Spoken call-outs. Off = calls show on screen with a tap on the wrist (phone buzz) only,
    /// for riders listening to music. When on, speech only dips the music (it never stops it).
    var voiceOn: Bool { didSet { defaults.set(voiceOn, forKey: "bikeCoachVoice") } }

    private(set) var trailName: String?
    private(set) var lastCue: String?
    private(set) var jumpSpots: [BikeJumpSpot]

    /// Bike plans or the app-wide premium preview.
    var available: Bool { availableOverride ?? (BikePass.shared.tier != .none || Premium.isActive) }
    /// Tests set this instead of a real plan.
    @ObservationIgnored var availableOverride: Bool?
    var active: Bool { enabled && available }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored var speak: (String, Double) -> Void
    @ObservationIgnored private var track: Track?
    @ObservationIgnored private var lastAlong: Double?
    @ObservationIgnored private var forward = true
    @ObservationIgnored private var spoken: Set<String> = []
    @ObservationIgnored private let motion = CMMotionManager()
    @ObservationIgnored private var air = AirTimeDetector()
    @ObservationIgnored private var lastFix: (lat: Double, lng: Double, speed: Double)?

    private struct Track {
        var trail: BikeTrail
        var line: [[Double]]
        var origin: [Double]
        var points: [SIMD2<Double>]
        var length: Double
        var cues: [BikeCue]          // in the line's own direction
    }

    init(defaults: UserDefaults = .standard, speak: ((String, Double) -> Void)? = nil) {
        self.defaults = defaults
        enabled = defaults.object(forKey: "bikeCoach") as? Bool ?? false
        callTurns = defaults.object(forKey: "bikeCoachTurns") as? Bool ?? true
        callSteep = defaults.object(forKey: "bikeCoachSteep") as? Bool ?? true
        callJumps = defaults.object(forKey: "bikeCoachJumps") as? Bool ?? true
        voiceOn = defaults.object(forKey: "bikeCoachVoice") as? Bool ?? true
        if let d = defaults.data(forKey: Self.jumpsKey), let j = try? JSONDecoder().decode([BikeJumpSpot].self, from: d) {
            jumpSpots = j
        } else { jumpSpots = [] }
        if let speak { self.speak = speak } else {
            let player = AlertPlayer()
            self.speak = { text, pan in player.say(text, pan: pan) }
        }
    }

    // MARK: Ride lifecycle

    func rideStarted() {
        track = nil; lastAlong = nil; forward = true; spoken = []; trailName = nil; lastCue = nil
        guard active, callJumps, motion.isDeviceMotionAvailable else { return }
        air = AirTimeDetector()
        motion.deviceMotionUpdateInterval = 1.0 / 50
        motion.startDeviceMotionUpdates(to: .main) { [weak self] m, _ in
            guard let m else { return }
            MainActor.assumeIsolated {
                let a = m.userAcceleration, g = m.gravity
                let total = sqrt(pow(a.x + g.x, 2) + pow(a.y + g.y, 2) + pow(a.z + g.z, 2))
                self?.motionSample(t: m.timestamp, g: total)
            }
        }
    }

    func rideEnded() {
        motion.stopDeviceMotionUpdates()
        track = nil; trailName = nil
    }

    private func motionSample(t: Double, g: Double) {
        guard let s = air.add(t: t, g: g, speed: lastFix?.speed ?? -1), let f = lastFix, let tr = track else { return }
        learnJump(trailID: tr.trail.id, lat: f.lat, lng: f.lng, seconds: s)
    }

    /// Saves a jump spot (merging with one already within 10 m) and rebuilds the cues.
    func learnJump(trailID: String, lat: Double, lng: Double, seconds: Double) {
        let near = jumpSpots.firstIndex { $0.trailID == trailID && BikeRideMath.dist([$0.lat, $0.lng], [lat, lng]) < 10 }
        if let i = near { jumpSpots[i].seconds = max(jumpSpots[i].seconds, seconds) } else {
            jumpSpots.append(BikeJumpSpot(trailID: trailID, lat: lat, lng: lng, seconds: seconds))
        }
        if let d = try? JSONEncoder().encode(jumpSpots) { defaults.set(d, forKey: Self.jumpsKey) }
        if let tr = track, let t = build(tr.trail, line: tr.line) { track = t }
    }

    func forgetJumps() {
        jumpSpots = []
        defaults.removeObject(forKey: Self.jumpsKey)
    }

    // MARK: Live

    /// Feed each GPS fix while recording.
    func update(lat: Double, lng: Double, speed: Double, trails: [BikeTrail]) {
        lastFix = (lat, lng, speed)
        guard active else { return }
        if track == nil || offTrack(lat, lng) { pickTrack(lat, lng, trails: trails) }
        guard let tr = track else { return }
        let q = local(lat, lng, origin: tr.origin)
        let along = BikeCoachMath.locate(q, on: tr.points).along
        if let last = lastAlong {
            if along - last > 3 { forward = true } else if last - along > 3 { forward = false } else { return }
        }
        lastAlong = along
        let look = max(25, min(60, speed * 4))
        for c in tr.cues {
            let key = "\(c.kind.rawValue)\(Int(c.atM))"
            guard !spoken.contains(key), wanted(c.kind) else { continue }
            let ahead = forward ? c.atM - along : along - c.atM
            guard ahead > 0, ahead <= look else { continue }
            let cue = forward ? c : c.reversed(length: tr.length)
            spoken.insert(key)
            lastCue = cue.text
            say(cue.text, cue.pan)
            print("SpeedWatch BIKE coach \(tr.trail.id) \(cue.text) at \(Int(c.atM)) m"); fflush(stdout)
        }
    }

    private func say(_ text: String, _ pan: Double) {
        if voiceOn { speak(text, pan) } else { buzz() }
    }

    @ObservationIgnored var buzz: () -> Void = { UIImpactFeedbackGenerator(style: .heavy).impactOccurred() }

    private func wanted(_ k: BikeCue.Kind) -> Bool {
        switch k {
        case .turn, .tight, .switchback: callTurns
        case .steep: callSteep
        case .jump: callJumps
        }
    }

    private func offTrack(_ lat: Double, _ lng: Double) -> Bool {
        guard let tr = track else { return true }
        return BikeCoachMath.locate(local(lat, lng, origin: tr.origin), on: tr.points).off > 30
    }

    private func pickTrack(_ lat: Double, _ lng: Double, trails: [BikeTrail]) {
        let c = CLLocationCoordinate2D(latitude: lat, longitude: lng)
        var best: (BikeTrail, [[Double]], Double)?
        for t in trails where availableOverride != nil || BikePass.shared.isUnlocked(t) {
            for line in t.lines {
                let d = BikeGeo.distance(from: c, toLine: line)
                if d < 20, d < (best?.2 ?? .infinity) { best = (t, line, d) }
            }
        }
        guard let (t, line, _) = best else {
            if track != nil { track = nil; trailName = nil }
            return
        }
        if track?.trail.id == t.id, track?.origin == line.first { return }
        track = build(t, line: line)
        lastAlong = nil; spoken = []
        trailName = t.name
        say("On \(t.name)", 0)
        print("SpeedWatch BIKE coach on \(t.id)"); fflush(stdout)
    }

    private func build(_ t: BikeTrail, line: [[Double]]?) -> Track? {
        let l = line ?? t.lines.max { $0.count < $1.count } ?? []
        guard let o = l.first else { return nil }
        let p = BikeCoachMath.project(l)
        let len = BikeCoachMath.length(p)
        var cues = BikeCoachMath.corners(l)
        if t.lines.count == 1, let prof = t.elevationFt { cues += BikeCoachMath.steeps(profile: prof, lengthM: len) }
        for j in jumpSpots where j.trailID == t.id {
            let r = BikeCoachMath.locate(local(j.lat, j.lng, origin: o), on: p)
            if r.off < 15 { cues.append(BikeCue(kind: .jump, side: .none, atM: r.along)) }
        }
        return Track(trail: t, line: l, origin: o, points: p, length: len, cues: cues.sorted { $0.atM < $1.atM })
    }

    private func local(_ lat: Double, _ lng: Double, origin o: [Double]) -> SIMD2<Double> {
        let kx = 111_320 * cos(o[0] * .pi / 180), ky = 110_540.0
        return SIMD2((lng - o[1]) * kx, (lat - o[0]) * ky)
    }
}

// MARK: - Views

/// Settings for the ride coach (Info tab).
struct BikeCoachSettings: View {
    @State private var coach = BikeCoach.shared

    var body: some View {
        Section {
            Toggle(isOn: $coach.enabled) {
                Label("Ride coach", systemImage: "headphones")
            }
            .disabled(!coach.available)
            .accessibilityIdentifier("bikeCoachToggle")
            if coach.enabled && coach.available {
                Toggle(isOn: $coach.voiceOn) { Label("Voice call-outs", systemImage: coach.voiceOn ? "speaker.wave.2.fill" : "speaker.slash.fill") }
                    .accessibilityIdentifier("bikeCoachVoice")
                Toggle("Turns and switchbacks", isOn: $coach.callTurns)
                Toggle("Steep drops", isOn: $coach.callSteep)
                Toggle("Jumps", isOn: $coach.callJumps)
                if !coach.jumpSpots.isEmpty {
                    Button("Forget my \(coach.jumpSpots.count) saved jump\(coach.jumpSpots.count == 1 ? "" : "s")", role: .destructive) { coach.forgetJumps() }
                }
            }
        } header: {
            Text("Ride coach")
        } footer: {
            if coach.available {
                Text("Hit Record and the coach figures out which trail you're on, then calls the turns, switchbacks and steep drops before you get there. Jumps get learned: catch air with the phone on you and it calls that jump on your next lap. Playing music? The voice just dips it for a second. Voice off = calls show on screen and the phone buzzes instead. Both switches are also on the record bar.")
            } else {
                Text("Part of Trail Pass and All Access. Calls the turns, switchbacks, steep drops and jumps on the trail you're riding.")
            }
        }
    }
}

/// Small coach status shown in the recording bar.
struct BikeCoachBadge: View {
    @State private var coach = BikeCoach.shared
    var body: some View {
        if coach.active {
            VStack(alignment: .leading, spacing: 0) {
                Label(coach.trailName ?? "Finding trail…", systemImage: "headphones").font(.caption.weight(.semibold)).lineLimit(1)
                if let c = coach.lastCue { Text(c).font(.caption2).foregroundStyle(.secondary) }
            }
            .accessibilityIdentifier("bikeCoachBadge")
        }
    }
}

/// Coach on/off and voice on/off, right on the record bar.
struct BikeCoachQuickToggles: View {
    @State private var coach = BikeCoach.shared
    var body: some View {
        if coach.available {
            HStack(spacing: 6) {
                Button { coach.enabled.toggle() } label: {
                    Image(systemName: coach.enabled ? "headphones" : "headphones.slash")
                }
                .accessibilityLabel(coach.enabled ? "Ride coach on" : "Ride coach off")
                .accessibilityIdentifier("bikeCoachQuick")
                if coach.enabled {
                    Button { coach.voiceOn.toggle() } label: {
                        Image(systemName: coach.voiceOn ? "speaker.wave.2.fill" : "speaker.slash.fill")
                    }
                    .accessibilityLabel(coach.voiceOn ? "Coach voice on" : "Coach voice off")
                    .accessibilityIdentifier("bikeCoachVoiceQuick")
                }
            }
            .buttonStyle(.bordered)
            .font(.subheadline.weight(.semibold))
        }
    }
}
