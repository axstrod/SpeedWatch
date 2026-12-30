import SwiftUI
import Foundation
import QuartzCore
import MapKit
import Observation

/// Position and heading at any distance along a route. Pure.
struct FlyoverPath {
    let points: [[Double]]
    let cumulative: [Double]
    let maneuvers: [RouteProgress.Maneuver]
    var total: Double { cumulative.last ?? 0 }

    struct Pose: Equatable { var lat, lng, heading: Double }

    init(points: [[Double]], maneuvers: [RouteProgress.Maneuver] = []) {
        self.points = points
        var c: [Double] = [0]
        for i in 1..<max(1, points.count) { c.append(c[i - 1] + RouteProgress.metres(points[i - 1], points[i])) }
        cumulative = c
        self.maneuvers = maneuvers
    }

    /// The point `m` metres along the route (clamped to the ends).
    var coordinates: [CLLocationCoordinate2D] { points.map { .init(latitude: $0[0], longitude: $0[1]) } }

    func point(at m: Double) -> [Double] {
        guard points.count > 1 else { return points.first ?? [0, 0] }
        let d = min(max(0, m), total)
        var lo = 0, hi = cumulative.count - 1
        while hi - lo > 1 { let mid = (lo + hi) / 2; if cumulative[mid] <= d { lo = mid } else { hi = mid } }
        let seg = cumulative[hi] - cumulative[lo]
        let f = seg > 0 ? (d - cumulative[lo]) / seg : 0
        let a = points[lo], b = points[hi]
        return [a[0] + (b[0] - a[0]) * f, a[1] + (b[1] - a[1]) * f]
    }

    /// Camera pose: heading looks from a little behind to further ahead, so turns are smooth.
    func pose(at m: Double, lookBehind: Double = 40, lookAhead: Double = 120) -> Pose {
        let p = point(at: m)
        var a = point(at: m - lookBehind), b = point(at: m + lookAhead)
        if a == b { a = point(at: total - 50); b = point(at: total) }
        return Pose(lat: p[0], lng: p[1], heading: Self.bearing(a, b))
    }

    /// Next maneuver after `m` metres, with the distance to it.
    func upcoming(after m: Double) -> (RouteProgress.Maneuver, Double)? {
        maneuvers.first { $0.along > m + 5 }.map { ($0, $0.along - m) }
    }

    static func bearing(_ a: [Double], _ b: [Double]) -> Double {
        let rad = Double.pi / 180
        let y = sin((b[1] - a[1]) * rad) * cos(b[0] * rad)
        let x = cos(a[0] * rad) * sin(b[0] * rad) - sin(a[0] * rad) * cos(b[0] * rad) * cos((b[1] - a[1]) * rad)
        let deg = atan2(y, x) / rad
        return (deg + 360).truncatingRemainder(dividingBy: 360)
    }
}

/// Plays a route as a 3D drive-through: the camera follows the road at a chosen speed.
@MainActor
@Observable
final class FlyoverPlayer {
    static let speeds: [Double] = [2, 4, 8, 16]      // × a 45 mph drive
    static let baseMps = 20.0

    /// First person: windshield view. Backside: close follow cam behind the
    /// car. Bird view: high aerial looking down the road.
    enum Mode: String, CaseIterable, Identifiable {
        case driver, chase, bird
        var id: Self { self }
        var title: String {
            switch self { case .driver: "First person"; case .chase: "Backside"; case .bird: "Bird view" }
        }
    }

    let path: FlyoverPath
    let destinationName: String
    /// Set for a replay: the car follows the drive's own times instead of a steady speed.
    let timeline: ReplayTimeline?
    private(set) var mode: Mode = .chase

    func setMode(_ m: Mode) {
        mode = m
        if m != .bird, speed > 4 { speed = 4 }   // close-up 3D tiles need time to load
        heading = nil
        updateCamera(dt: 0)
    }
    /// Exact position, changed every frame. Not observed: only the map and
    /// the car need per-frame updates (via `camera`, `car` and `tick`); the
    /// controls read `shownAlong`, which changes at most 8 times a second.
    @ObservationIgnored private(set) var along = 0.0
    private(set) var shownAlong = 0.0
    /// Replay only: seconds into the drive.
    @ObservationIgnored private(set) var clock = 0.0
    private(set) var shownClock = 0.0
    private(set) var isPlaying = false
    var speed = 4.0
    private(set) var camera: MapCamera
    private(set) var car: CLLocationCoordinate2D
    /// Bumped once per rendered frame; the map view watches this.
    private(set) var tick = 0
    /// Replay only: lean in corners and dip under braking, and the drive's hard moments that call for it.
    @ObservationIgnored var motion = false { didSet { if motion != oldValue { updateCamera(dt: 0) } } }
    @ObservationIgnored var events: [DriveDetail.Event] = []
    /// Degrees the picture is tipped right now.
    private(set) var lean = 0.0
    @ObservationIgnored private var felt = ReplayForces()

    @ObservationIgnored private var link: CADisplayLink?
    @ObservationIgnored private var lastFrame: CFTimeInterval?
    @ObservationIgnored private var heading: Double?
    @ObservationIgnored private var lastShown: CFTimeInterval = 0

    init(path: FlyoverPath, destinationName: String, timeline: ReplayTimeline? = nil) {
        self.path = path
        self.timeline = timeline
        self.destinationName = destinationName
        camera = Self.camera(for: path, at: 0, mode: .chase)
        let p = path.point(at: 0)
        car = .init(latitude: p[0], longitude: p[1])
    }

    /// Simulated speed in mph for the dashboard readout.
    var displayMph: Double { Self.baseMps * 2.236936 * (isPlaying ? 1 : 0) }

    /// The recorded speed at this moment of a replay.
    var replayMph: Double { timeline?.mph(at: shownClock) ?? 0 }

    var progress: Double { path.total > 0 ? along / path.total : 0 }
    var shownProgress: Double {
        if let timeline { return shownClock / timeline.duration }
        return path.total > 0 ? shownAlong / path.total : 0
    }
    var finished: Bool { timeline.map { clock >= $0.duration } ?? (along >= path.total) }
    var coordinate: CLLocationCoordinate2D {
        let p = path.point(at: along); return .init(latitude: p[0], longitude: p[1])
    }

    func play() {
        if finished { seek(toFraction: 0) }
        isPlaying = true
        link?.invalidate()
        let l = CADisplayLink(target: LinkTarget { [weak self] link in self?.frame(link) },
                              selector: #selector(LinkTarget.fire(_:)))
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 24, maximum: 30, preferred: 30)
        l.add(to: .main, forMode: .common)
        link = l
        lastFrame = nil
    }

    func pause() { isPlaying = false; link?.invalidate(); link = nil; shownAlong = along; shownClock = clock }
    func toggle() { isPlaying ? pause() : play() }

    func seek(toFraction f: Double) {
        if let timeline {
            clock = timeline.duration * min(max(0, f), 1)
            along = timeline.along(at: clock)
        } else {
            along = path.total * min(max(0, f), 1)
        }
        heading = nil                                  // jump straight to the new direction
        updateCamera(dt: 0)
        shownAlong = along; shownClock = clock
    }

    /// Called every screen frame while playing: move a little and turn smoothly.
    private func frame(_ l: CADisplayLink) {
        let now = l.timestamp
        let dt = lastFrame.map { min(0.1, now - $0) } ?? 0
        lastFrame = now
        if let timeline {
            clock = timeline.advance(clock, by: dt, speed: speed)
            along = timeline.along(at: clock)
        } else {
            along = min(path.total, along + Self.baseMps * speed * dt)
        }
        updateCamera(dt: dt)
        if now - lastShown > 0.125 { lastShown = now; shownAlong = along; shownClock = clock }
        if finished { pause() }
    }

    private func updateCamera(dt: Double) {
        var cam = Self.camera(for: path, at: along, mode: mode)
        let target = cam.heading
        if let h = heading, dt > 0 {
            // Ease toward the road's direction (about a third of a second to settle).
            let diff = (target - h + 540).truncatingRemainder(dividingBy: 360) - 180
            heading = (h + diff * (1 - exp(-dt * 3)) + 360).truncatingRemainder(dividingBy: 360)
        } else {
            heading = target
        }
        cam.heading = heading ?? target
        feel(dt: dt)
        if felt != ReplayForces() {
            cam.pitch = min(cam.pitch + felt.dip, 80)
            cam.distance *= felt.stretch
        }
        camera = cam
        let p = path.point(at: along)
        car = .init(latitude: p[0], longitude: p[1])
        tick &+= 1
    }

    /// Eases toward the pushes at this moment. Bird view is too high up to feel any.
    private func feel(dt: Double) {
        var to = ReplayForces()
        if motion, mode != .bird, let timeline { to = timeline.forces(at: clock, path: path, events: events) }
        let k = dt > 0 ? 1 - exp(-dt * 3 * max(1, speed / 2)) : 1
        felt.side += (to.side - felt.side) * k
        felt.forward += (to.forward - felt.forward) * k
        if abs(lean - felt.lean) > 0.005 { lean = felt.lean }
    }

    static func camera(for path: FlyoverPath, at m: Double, mode: Mode) -> MapCamera {
        switch mode {
        case .chase:
            // Close follow cam: just behind and above the car, looking past it.
            let p = path.pose(at: m + 30, lookBehind: 60, lookAhead: 80)
            return MapCamera(centerCoordinate: .init(latitude: p.lat, longitude: p.lng),
                             distance: 230, heading: p.heading, pitch: 74)
        case .bird:
            let p = path.pose(at: m + 150, lookBehind: 200, lookAhead: 200)
            return MapCamera(centerCoordinate: .init(latitude: p.lat, longitude: p.lng),
                             distance: 1600, heading: p.heading, pitch: 30)
        case .driver:
            // The camera sits ~45 m up, roughly above the car, looking at a point
            // ~250 m ahead: centre on that point and face along the road. Lower
            // than this and it clips into hillsides on mountain roads.
            let ahead = path.pose(at: m + 250, lookBehind: 250, lookAhead: 60)
            return MapCamera(centerCoordinate: .init(latitude: ahead.lat, longitude: ahead.lng),
                             distance: 260, heading: ahead.heading, pitch: 80)
        }
    }

    static func make(route: MKRoute, destinationName: String) -> FlyoverPlayer {
        let progress = NavigationModel.progress(for: route)
        return FlyoverPlayer(path: FlyoverPath(points: progress.points, maneuvers: progress.maneuvers),
                             destinationName: destinationName)
    }
}


/// The car marker during Backside and Bird view (the camera faces along the
/// road, so the car always points up the screen).
struct FlyoverCar: MapContent {
    let player: FlyoverPlayer
    var body: some MapContent {
        if player.mode != .driver {
            Annotation("", coordinate: player.car, anchor: .center) {
                Image(systemName: player.mode == .chase ? "car.rear.fill" : "location.north.fill")
                    .font(.system(size: player.mode == .chase ? 30 : 22, weight: .bold))
                    .foregroundStyle(Theme.accent)
                    .shadow(color: .black.opacity(0.6), radius: 3)
                    .accessibilityHidden(true)
            }
            .annotationTitles(.hidden)
        }
    }
}

/// The 3D map for a preview drive, kept in its own small view so the
/// per-frame camera updates only re-render this, not the screen around it.
/// First person and Backside use plain imagery (no floating road labels,
/// less to draw); Bird view keeps the hybrid labels.
struct FlyoverMap: View {
    let player: FlyoverPlayer
    var line: [CLLocationCoordinate2D]
    /// Space kept clear of what matters, Apple's map credit included, for a replay that draws the map past the edges.
    var inset: EdgeInsets
    @State private var position: MapCameraPosition

    init(player: FlyoverPlayer, line: [CLLocationCoordinate2D], inset: EdgeInsets = .init()) {
        self.inset = inset
        self.player = player
        self.line = line
        _position = State(initialValue: .camera(player.camera))
    }

    var body: some View {
        Map(position: $position, interactionModes: []) {
            if line.count > 1 {
                MapPolyline(coordinates: line)
                    .stroke(Theme.accent.opacity(0.85), style: StrokeStyle(lineWidth: 6, lineCap: .round))
            }
            FlyoverCar(player: player)
        }
        .mapStyle(player.mode == .bird ? .hybrid(elevation: .realistic, pointsOfInterest: .excludingAll)
                                       : .imagery(elevation: .realistic))
        .mapControls { }
        .safeAreaPadding(inset)
        .onChange(of: player.tick) { _, _ in position = .camera(player.camera) }
    }
}

/// Controls shown while a route preview plays.
struct FlyoverControls: View {
    @Bindable var player: FlyoverPlayer
    var onLookAround: () -> Void
    var onClose: () -> Void
    var title: String?
    /// When set, shows a "Photos" button that switches to the Look Around photo drive.
    var onPhotoDrive: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title ?? "Preview drive to \(player.destinationName)").font(.headline).lineLimit(1)
                    if let (m, d) = player.path.upcoming(after: player.shownAlong) {
                        Label("\(RouteProgress.shortDistance(d)): \(m.instruction)", systemImage: maneuverIcon(m.instruction))
                            .font(.subheadline).lineLimit(2)
                    } else {
                        Label(player.finished ? "Arrived" : "Continue to the destination", systemImage: "flag.checkered")
                            .font(.subheadline)
                    }
                }
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark.circle.fill").font(.title2).foregroundStyle(.secondary)
                }
                .accessibilityLabel("Close preview")
                .accessibilityIdentifier("closeFlyover")
            }
            Picker("View", selection: Binding(get: { player.mode }, set: { player.setMode($0) })) {
                ForEach(FlyoverPlayer.Mode.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("flyoverMode")
            Slider(value: Binding(get: { player.shownProgress }, set: { player.seek(toFraction: $0) }))
                .accessibilityLabel("Preview position")
                .accessibilityValue("\(Int(player.shownProgress * 100)) percent")
            HStack {
                Button(action: player.toggle) {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.title2).frame(width: 44, height: 44)
                }
                .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
                .accessibilityIdentifier("flyoverPlay")
                Picker("Speed", selection: $player.speed) {
                    ForEach(FlyoverPlayer.speeds, id: \.self) { Text("\(Int($0))×").tag($0) }
                }
                .pickerStyle(.segmented)
                if let onPhotoDrive {
                    Button(action: onPhotoDrive) {
                        Image(systemName: "photo.stack.fill").font(.title3).frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Photo drive: street photos with your car")
                    .accessibilityIdentifier("photoDrive")
                }
                Button(action: onLookAround) {
                    Image(systemName: "binoculars.fill").font(.title3).frame(width: 44, height: 44)
                }
                .accessibilityLabel("Street-level view here")
            }
            Text(String(format: "%@ of %@", RouteProgress.shortDistance(player.shownAlong), RouteProgress.shortDistance(player.path.total)))
                .font(.caption).foregroundStyle(.secondary).monospacedDigit()
        }
        .padding(14)
        .background(.regularMaterial, in: .rect(cornerRadius: 16))
        .padding(.horizontal)
    }
}

/// Dashboard strip for the driver view, drawn just above the preview controls.
struct DriverDashOverlay: View {
    let mph: Double
    var body: some View {
        DashShape()
            .fill(LinearGradient(colors: [Color(white: 0.18), .black], startPoint: .top, endPoint: .bottom))
            .frame(height: 90)
            .overlay {
                HStack(spacing: 18) {
                    Image(systemName: "steeringwheel").font(.title)
                    VStack(spacing: 0) {
                        Text("\(Int(mph.rounded()))").font(.system(size: 28, weight: .semibold, design: .rounded))
                        Text("mph").font(.caption2)
                    }
                    .monospacedDigit()
                }
                .foregroundStyle(.white.opacity(0.85))
                .offset(y: 14)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

private struct DashShape: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: 0, y: r.height * 0.35))
        p.addQuadCurve(to: CGPoint(x: r.width, y: r.height * 0.35),
                       control: CGPoint(x: r.width / 2, y: -r.height * 0.25))
        p.addLine(to: CGPoint(x: r.width, y: r.height))
        p.addLine(to: CGPoint(x: 0, y: r.height))
        p.closeSubpath()
        return p
    }
}

/// CADisplayLink needs an NSObject target; this forwards each frame to a closure.
private final class LinkTarget: NSObject {
    let action: (CADisplayLink) -> Void
    init(_ action: @escaping (CADisplayLink) -> Void) { self.action = action }
    @objc func fire(_ link: CADisplayLink) { action(link) }
}
