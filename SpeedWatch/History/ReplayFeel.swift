import SwiftUI

/// The pushes felt at one moment of a replay, in g. Pure.
struct ReplayForces: Equatable {
    /// Positive in a right-hand corner.
    var side = 0.0
    /// Positive speeding up, negative braking.
    var forward = 0.0

    /// Degrees the picture leans in the hardest corners.
    static let maxLean = 3.0
    /// How much bigger the map is drawn, so its corners never show while it leans.
    static let overscan = 1.16

    /// Leaning into a right-hander tips the world to the left.
    var lean: Double { -side / 0.4 * Self.maxLean }
    /// Degrees the view tips: down under braking, up a touch when speeding up.
    var dip: Double { forward < 0 ? forward / 0.4 * 5 : forward / 0.4 * 1.5 }
    /// The camera closes in under braking and falls back when speeding up.
    var stretch: Double { 1 + forward / 0.4 * 0.08 }
}

extension FlyoverPath {
    /// How sharply the road bends at `m`, in radians a metre. Positive to the right.
    func bend(at m: Double, span: Double = 30) -> Double {
        guard m > span, m < total - span else { return 0 }
        let here = point(at: m)
        let diff = (Self.bearing(here, point(at: m + span)) - Self.bearing(point(at: m - span), here) + 540)
            .truncatingRemainder(dividingBy: 360) - 180
        return diff * .pi / 180 / span
    }
}

extension ReplayTimeline {
    /// Worked out from the saved path and times, and the g-force saved with each hard brake and launch.
    func forces(at t: Double, path: FlyoverPath, events: [DriveDetail.Event] = []) -> ReplayForces {
        guard stop(at: t) == nil else { return .init() }
        let v = mph(at: t) * 0.44704
        var f = ReplayForces(side: v * v * path.bend(at: along(at: t)) / 9.81,
                             forward: (mph(at: t + 1.5) - mph(at: t - 1.5)) * 0.44704 / 3 / 9.81)
        // Points are too far apart to show a short, hard push.
        for e in events where abs(e.t - t) < 1.2 {
            if e.kind == .brake { f.forward = min(f.forward, -e.value) }
            if e.kind == .launch { f.forward = max(f.forward, e.value) }
        }
        f.side = min(max(f.side, -0.4), 0.4)
        f.forward = min(max(f.forward, -0.4), 0.4)
        return f
    }
}

/// How the air looked: light from the sun's real height, the rest from the drive's saved weather. Each is 0 to 1. Pure.
struct ReplayLook: Equatable {
    var dark = 0.0, warm = 0.0, rain = 0.0, snow = 0.0, fog = 0.0, grey = 0.0

    init(sunElevation: Double, weather: DriveWeather.Sample? = nil) {
        dark = min(max(-sunElevation / 12, 0), 1)                 // dark once the sun is 12 degrees down
        warm = max(0, 1 - abs(sunElevation - 2) / 8)
        let t = weather?.text.lowercased() ?? ""
        guard !t.isEmpty else { return }
        let amount = t.contains("light") ? 0.4 : t.contains("heavy") ? 1 : 0.7
        // "In vicinity" is weather somewhere else.
        if !t.contains("vicinity") {
            if t.contains("snow") || t.contains("flurries") { snow = amount }
            else if ["rain", "drizzle", "shower", "thunder"].contains(where: { t.contains($0) }) { rain = t.contains("drizzle") ? 0.3 : amount }
        }
        if t.contains("fog") || t.contains("mist") { fog = min(max(1 - (weather?.visibilityMiles ?? 2) / 5, 0.35), 0.9) }
        else if t.contains("haze") || t.contains("smoke") { fog = 0.35 }
        if t.contains("overcast") || t.contains("mostly cloudy") || rain > 0 || snow > 0 { grey = 1; warm = 0 }
        if fog > 0 { warm = 0 }
    }

    init(_ trip: TripRecord, at t: Double, lat: Double, lng: Double) {
        let sun = SunCalc.position(at: trip.start.addingTimeInterval(t), lat: lat, lng: lng).elevation
        self.init(sunElevation: sun, weather: trip.weather?.at(t))
    }
}

/// Which extras a person wants, kept between replays.
enum ReplayExtras {
    static let motion = "replayMotion", sound = "replaySound", sky = "replaySky"
}

/// Tips the map in corners. A modifier, so each frame moves the finished map instead of building it again.
struct ReplayLean: ViewModifier {
    let player: FlyoverPlayer
    let on: Bool
    func body(content: Content) -> some View {
        content
            .scaleEffect(on ? ReplayForces.overscan : 1)
            .rotationEffect(.degrees(on ? player.lean : 0))
    }
}

/// Night, low sun, fog, rain and snow, drawn over the 3D map.
struct ReplaySky: View {
    let player: FlyoverPlayer
    let trip: TripRecord
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        let p = player.path.point(at: player.shownAlong)
        let look = ReplayLook(trip, at: player.shownClock, lat: p[0], lng: p[1])
        ZStack {
            Color(white: 0.5).opacity(0.18 * look.grey)
            Color.orange.opacity(0.16 * look.warm)
            // Thickest far away, which is the top of the picture.
            LinearGradient(colors: [0.95, 0.6, 0.15].map { Color(white: 0.85 - 0.5 * look.dark).opacity($0 * look.fog) },
                           startPoint: .top, endPoint: .bottom)
            // Lighter where the headlights reach.
            RadialGradient(colors: [0.25, 0.48, 0.66].map { Color(red: 0.02, green: 0.03, blue: 0.10).opacity($0 * look.dark) },
                           center: .init(x: 0.5, y: 0.5), startRadius: 10, endRadius: 320)
            if look.rain + look.snow > 0, !still {
                ReplayFall(rain: look.rain, snow: look.snow, mph: player.replayMph, playing: player.isPlaying)
            }
        }
        .animation(.linear(duration: 0.5), value: look)
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Falling rain or snow. Every drop's place comes from the time, so there is nothing to keep.
private struct ReplayFall: View {
    let rain, snow, mph: Double
    let playing: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !playing)) { context in
            let now = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 10_000)
            Canvas { g, size in
                let snowing = snow > 0, amount = max(rain, snow)
                var drops = Path()
                for i in 0..<Int(30 + 90 * amount) {
                    let a = Self.scatter(i, 12.9898), b = Self.scatter(i, 78.233), c = Self.scatter(i, 37.719)
                    let fall = (snowing ? 0.18 : 1.5) + 0.5 * c * (snowing ? 0.3 : 1)      // screens a second
                    let y = (b + now * fall).truncatingRemainder(dividingBy: 1) * (size.height + 60) - 30
                    // Driving makes it spread out from the middle of the picture.
                    let push = (a - 0.5) * min(mph, 70) / 70
                    let x = a * size.width + push * y * 0.5
                    if snowing {
                        let r = 1.5 + 2 * c
                        drops.addEllipse(in: CGRect(x: x, y: y, width: r, height: r))
                    } else {
                        let long = 14 + 16 * c
                        drops.move(to: CGPoint(x: x, y: y))
                        drops.addLine(to: CGPoint(x: x + push * long * 0.5, y: y + long))
                    }
                }
                if snowing { g.fill(drops, with: .color(.white.opacity(0.8))) }
                else { g.stroke(drops, with: .color(.white.opacity(0.35)), lineWidth: 1.2) }
            }
        }
    }

    /// The same number from 0 to 1 every time for a drop.
    private static func scatter(_ i: Int, _ k: Double) -> Double {
        let s = sin(Double(i + 1) * k) * 43_758.5453
        return s - s.rounded(.down)
    }
}
