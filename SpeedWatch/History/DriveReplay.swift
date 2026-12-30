import MapKit
import SwiftUI

/// Where the car was at each second of a recorded drive, along its path. Pure.
struct ReplayTimeline: Equatable {
    /// Seconds and metres, both never going down.
    private(set) var times: [Double] = []
    private(set) var alongs: [Double] = []
    private(set) var stops: [ClosedRange<Double>] = []
    let topMph: Double
    var duration: Double { times.last ?? 0 }

    /// Whether a drive has what a replay needs, without building one.
    static func possible(_ trip: TripRecord) -> Bool {
        trip.path.count > 1 && trip.miles > 0.05 && (trip.path.last?.last ?? 0) > 10 && trip.path.allSatisfy { $0.count > 2 }
    }

    /// Times are seconds since the drive began, the same as its events. nil when the drive was saved without times. `path` must be made from the same points.
    init?(_ trip: TripRecord, path: FlyoverPath) {
        guard trip.path.count >= 2, trip.path.allSatisfy({ $0.count > 2 }), path.cumulative.count == trip.path.count else { return nil }
        topMph = trip.maxSpeedMph
        var t0 = 0.0
        for (i, p) in trip.path.enumerated() {
            let t = i == 0 ? 0 : max(t0, p[2]), d = path.cumulative[i]
            if i > 0 {
                let dt = t - t0, step = d - path.cumulative[i - 1]
                // Points are saved every 30 m or so: a slow one hides a wait. Stand still, then drive on.
                if dt > 10, step / dt < 1.5 {
                    let go = t - max(1, step / 5)
                    times.append(go); alongs.append(path.cumulative[i - 1])
                    stops.append(t0...go)
                }
            }
            times.append(t); alongs.append(d)
            t0 = t
        }
        guard duration > 10, path.total > 50 else { return nil }
    }

    func along(at t: Double) -> Double {
        if t <= 0 { return alongs.first ?? 0 }
        guard t < duration else { return alongs.last ?? 0 }
        var lo = 0, hi = times.count - 1
        while hi - lo > 1 { let m = (lo + hi) / 2; if times[m] <= t { lo = m } else { hi = m } }
        let span = times[hi] - times[lo]
        return alongs[lo] + (alongs[hi] - alongs[lo]) * (span > 0 ? (t - times[lo]) / span : 1)
    }

    /// Speed over the few seconds around `t`, never above the drive's top speed.
    func mph(at t: Double) -> Double {
        if stop(at: t) != nil { return 0 }
        let a = max(0, t - 2), b = min(duration, t + 2)
        guard b > a else { return 0 }
        return min((along(at: b) - along(at: a)) / (b - a) * 2.236936, max(topMph, 1))
    }

    func stop(at t: Double) -> ClosedRange<Double>? { stops.first { $0.contains(t) && t < $0.upperBound } }

    /// The clock after `dt` seconds of watching at `speed`. Waits play 8 times faster, and never take over 3 seconds.
    func advance(_ clock: Double, by dt: Double, speed: Double) -> Double {
        if let s = stop(at: clock) { return min(s.upperBound, clock + dt * max(speed * 8, (s.upperBound - s.lowerBound) / 3)) }
        return min(duration, clock + dt * speed)
    }
}

enum ReplayView: String, CaseIterable, Identifiable {
    case route, chase, driver, bird
    var id: Self { self }
    var title: String {
        switch self { case .route: "Whole route"; case .chase: "Backside"; case .driver: "First person"; case .bird: "Bird view" }
    }
    /// 3D imagery can't load faster than this.
    var maxSpeed: Double { switch self { case .route: 60; case .bird: 15; case .chase, .driver: 4 } }
    var mode: FlyoverPlayer.Mode? {
        switch self { case .route: nil; case .chase: .chase; case .driver: .driver; case .bird: .bird }
    }

    /// Near enough to the road to feel, hear and see the drive.
    var close: Bool { self == .chase || self == .driver }

    static let speeds: [Double] = [1, 2, 4, 15, 60]

    /// The view to use for a speed: the same one if it can keep up.
    func keeping(up speed: Double) -> ReplayView { speed <= maxSpeed ? self : speed <= ReplayView.bird.maxSpeed ? .bird : .route }
}

/// Plays a recorded drive back: real speeds, real stops, and each hard moment as it happens.
struct DriveReplayScreen: View {
    let trip: TripRecord
    var first = ReplayView.chase
    @Environment(\.dismiss) private var dismiss
    @State private var player: FlyoverPlayer?
    @State private var view: ReplayView = .chase
    @State private var sound = ReplaySound()
    @AppStorage(ReplayExtras.motion) private var motion = true
    @AppStorage(ReplayExtras.sound) private var soundOn = true
    @AppStorage(ReplayExtras.sky) private var sky = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var leans: Bool { motion && !reduceMotion && view.close }

    var body: some View {
        ZStack {
            if let player {
                // Maps fill the screen on their own but keep what matters clear of the panel.
                if view == .route { ReplayRouteMap(player: player, trip: trip) }
                else {
                    // Leaning needs the map to fill the screen itself, so it's told where the panel and the edges are.
                    GeometryReader { g in
                        let s = g.safeAreaInsets, more = leans ? 40.0 : 0
                        FlyoverMap(player: player, line: player.path.coordinates,
                                   inset: .init(top: s.top + more, leading: s.leading + more, bottom: s.bottom + more, trailing: s.trailing + more))
                            .modifier(ReplayLean(player: player, on: leans))
                            .ignoresSafeArea()
                    }
                    if sky, view.close { ReplaySky(player: player, trip: trip) }
                }
                ReplaySoundDriver(player: player, trip: trip, sound: sound, on: soundOn && view.close)
            }
        }
        .safeAreaInset(edge: .bottom) {
            if let player { ReplayControls(player: player, trip: trip, view: $view) { player.pause(); dismiss() } }
        }
        .onAppear(perform: start)
        .onChange(of: leans) { _, on in player?.motion = on }
        .onDisappear { player?.pause(); sound.stop() }
    }

    private func start() {
        guard player == nil else { player?.play(); return }
        guard let p = FlyoverPlayer.replay(trip) else { dismiss(); return }
        view = first
        if let m = view.mode { p.setMode(m) }
        p.motion = leans
        player = p
        p.play()
        print("SpeedWatch REPLAY started \(Int(p.path.total)) m"); fflush(stdout)
    }
}

/// Keeps the sound in step with the speed. Its own piece, so the maps aren't redrawn with it.
private struct ReplaySoundDriver: View {
    let player: FlyoverPlayer
    let trip: TripRecord
    let sound: ReplaySound
    let on: Bool

    var body: some View {
        let clock = player.shownClock
        Color.clear.frame(width: 0, height: 0).accessibilityHidden(true)
            .onChange(of: clock, initial: true) { _, _ in update() }
            .onChange(of: player.isPlaying) { _, _ in update() }
            .onChange(of: on) { _, _ in update() }
    }

    private func update() {
        let rain = ReplayLook(sunElevation: 40, weather: trip.weather?.at(player.shownClock)).rain
        sound.update(ReplayMix(mph: player.replayMph, rain: rain), on: on && player.isPlaying && !AppModel.shared.trip.isActive)
    }
}

/// The whole drive on a flat map with the car moving along it.
private struct ReplayRouteMap: View {
    let player: FlyoverPlayer
    let trip: TripRecord

    var body: some View {
        Map(initialPosition: .rect(Self.frame(player.path.coordinates))) {
            MapPolyline(coordinates: player.path.coordinates).stroke(NavColor.route, lineWidth: 5)
            DriveMomentMarks(detail: trip.detail)
            ReplayCar(player: player)
        }
    }

    /// The whole drive with a little room around it.
    static func frame(_ line: [CLLocationCoordinate2D]) -> MKMapRect {
        let r = line.reduce(MKMapRect.null) { $0.union(MKMapRect(origin: MKMapPoint($1), size: .init(width: 0, height: 0))) }
        let pad = max(r.width, r.height) * 0.1 + 500
        return r.insetBy(dx: -pad, dy: -pad)
    }
}

/// Its own piece, so moving the car doesn't redraw the line and the marks.
private struct ReplayCar: MapContent {
    let player: FlyoverPlayer
    var body: some MapContent {
        Annotation("", coordinate: player.car, anchor: .center) {
            Image(systemName: "car.fill").font(.system(size: 14, weight: .bold)).foregroundStyle(.black)
                .padding(8).background(.cyan, in: Circle()).overlay(Circle().stroke(.white, lineWidth: 2))
                .accessibilityLabel("Your car")
        }
        .annotationTitles(.hidden)
    }
}

private struct ReplayControls: View {
    @Bindable var player: FlyoverPlayer
    let trip: TripRecord
    @Binding var view: ReplayView
    let onClose: () -> Void
    @AppStorage(ReplayExtras.motion) private var motion = true
    @AppStorage(ReplayExtras.sound) private var soundOn = true
    @AppStorage(ReplayExtras.sky) private var sky = true

    var body: some View {
        let clock = player.shownClock
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text("\(Int(player.replayMph.rounded()))").font(Theme.instrument(36, weight: .bold)).accessibilityIdentifier("replayMph")
                        Text("mph").font(.caption).foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                    Text(trip.start.addingTimeInterval(clock).formatted(date: .abbreviated, time: .standard))
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
                Spacer()
                if let s = trip.weather?.at(clock) {
                    Label("\(Int(s.tempF.rounded()))°F", systemImage: DriveWeather.icon(s)).font(.subheadline)
                        .accessibilityLabel("Weather: \(Int(s.tempF.rounded())) degrees, \(s.text)")
                }
                if view.close {
                    Menu {
                        Section("The sound and sky are made from this drive's speed, time and weather, not recorded.") {
                            Toggle("Camera motion", isOn: $motion)
                            Toggle("Road and wind sound", isOn: $soundOn)
                            Toggle("Weather and night", isOn: $sky)
                        }
                    } label: { Image(systemName: "slider.horizontal.3").font(.title3).foregroundStyle(.secondary) }
                    .accessibilityLabel("Replay effects").accessibilityIdentifier("replayEffects")
                }
                Button(action: onClose) { Image(systemName: "xmark.circle.fill").font(.title2).foregroundStyle(.secondary) }
                    .accessibilityLabel("Close replay").accessibilityIdentifier("closeReplay")
            }
            // Always there, so the panel doesn't jump.
            Group {
                if let e = Self.moment(trip, at: clock, speed: player.speed) {
                    Label("\(e.kind.one): \(DrivingText.value(e))", systemImage: e.kind.icon).foregroundStyle(e.kind.color)
                } else if player.timeline?.stop(at: clock) != nil {
                    Label("Stopped (playing faster)", systemImage: "pause.circle").foregroundStyle(.secondary)
                } else { Text(" ") }
            }
            .font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
            Picker("View", selection: Binding(get: { view }, set: pick)) {
                ForEach(ReplayView.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("replayView")
            Slider(value: Binding(get: { player.shownProgress }, set: { player.seek(toFraction: $0) }))
                .accessibilityLabel("Replay position")
                .accessibilityValue(TripClusterStats.clock(clock))
            HStack {
                Button(action: player.toggle) {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.title2).frame(width: 44, height: 44)
                }
                .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
                .accessibilityIdentifier("replayPlay")
                Picker("Speed", selection: Binding(get: { player.speed }, set: { s in
                    let v = view.keeping(up: s)
                    if v != view { pick(v) }
                    player.speed = s
                })) {
                    ForEach(ReplayView.speeds, id: \.self) { Text("\(Int($0))×").tag($0) }
                }
                .pickerStyle(.segmented)
                Text("\(TripClusterStats.clock(clock)) / \(TripClusterStats.clock(player.timeline?.duration ?? 0))")
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit().fixedSize()
            }
        }
        .padding(14)
        .background(.regularMaterial, in: .rect(cornerRadius: 16))
        .padding(.horizontal)
    }

    private func pick(_ v: ReplayView) {
        view = v
        if player.speed > v.maxSpeed { player.speed = ReplayView.speeds.last { $0 <= v.maxSpeed } ?? 1 }
        if let m = v.mode { player.setMode(m) }
    }

    /// A hard moment stays up for three seconds of watching.
    static func moment(_ trip: TripRecord, at clock: Double, speed: Double) -> DriveDetail.Event? {
        trip.detail?.events.last { clock >= $0.t && clock - $0.t < 3 * max(1, speed) }
    }
}

extension FlyoverPlayer {
    /// A recorded drive at its own pace, or nil when it has no times.
    static func replay(_ trip: TripRecord) -> FlyoverPlayer? {
        let path = FlyoverPath(points: trip.path.map { Array($0.prefix(2)) })
        guard let t = ReplayTimeline(trip, path: path) else { return nil }
        let player = FlyoverPlayer(path: path, destinationName: trip.endLabel, timeline: t)
        player.events = trip.detail?.events ?? []
        return player
    }
}

/// "Watch replay", for a drive's page.
struct DriveReplaySection: View {
    let trip: TripRecord
    @State private var watching = false

    var body: some View {
        let ready = ReplayTimeline.possible(trip)
        Section {
            Button { watching = true } label: {
                Label("Watch replay", systemImage: "play.circle.fill").font(.headline)
            }
            .disabled(!ready)
            .accessibilityIdentifier("watchReplay")
            .fullScreenCover(isPresented: $watching) { DriveReplayScreen(trip: trip) }
        } footer: {
            Text(ready ? "Plays this drive back on the map with your speed and stops, from what's saved on this phone. 3D views need a connection. Sound and sky are made to match its speed, time and weather."
                       : "This drive was saved without the times a replay needs.")
        }
    }
}
