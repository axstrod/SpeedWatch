import AVKit
import Charts
import MapKit
import PhotosUI
import SwiftUI

/// Marks everything here as a game, not a road.
struct SimBadge: View {
    var body: some View {
        Text("SIM").font(.caption2.weight(.heavy)).padding(.horizontal, 7).padding(.vertical, 2)
            .background(Theme.accent, in: Capsule()).foregroundStyle(.black)
            .accessibilityLabel("Simulator, not a real drive")
    }
}

enum SimFormat {
    static func lap(_ ms: Int) -> String {
        guard ms > 0 else { return "--" }
        return String(format: "%d:%02d.%03d", ms / 60_000, ms / 1000 % 60, ms % 1000)
    }
    static func clock(_ s: Double) -> String { String(format: "%d:%02d", Int(s) / 60, Int(s) % 60) }
    /// Red where slow, green where fast.
    static func color(_ mph: Float, _ low: Float, _ high: Float) -> Color {
        Color(hue: 0.36 * Double(max(0, min(1, (mph - low) / max(1, high - low)))), saturation: 0.85, brightness: 0.95)
    }
}

/// Garage › Sim drives.
struct SimScreen: View {
    @State private var link = SimLink.shared
    @State private var store = SimStore.shared
    @AppStorage("simTypedAddress") private var typed = ""
    @State private var saved: SimSession?
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        List {
            if link.isRunning { live } else { start }
            Section {
                ForEach(store.sessions) { s in
                    NavigationLink { SimDetail(id: s.id) } label: { SimRow(session: s) }
                }
                .onDelete { store.delete(Set($0.map { store.sessions[$0].id })) }
                SimClipPicker(session: nil, label: "Add a gameplay video")
            } header: {
                Text("Your sessions")
            } footer: {
                Text("Any game or console: add a video you recorded. Sessions and videos stay on this phone, and never count in your real drives, stats, leaderboards or course records.")
            }
            Section {
                Text("Works with Assetto Corsa on PC. CurveCrew isn't made by, connected to or endorsed by the makers of the game.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .appBackground()
        .navigationTitle("Sim drives")
        .toolbar { ToolbarItem(placement: .topBarTrailing) { SimBadge() } }
        .navigationDestination(item: $saved) { SimDetail(id: $0.id) }
        // iOS cuts the link in the background, so save what there is.
        .onChange(of: scenePhase) { _, p in if p == .background { link.stop() } }
    }

    private var start: some View {
        Group {
            Section {
                Button { link.connect(typed: typed) } label: { Label("Connect to my PC", systemImage: "desktopcomputer") }
                    .accessibilityIdentifier("simConnect")
                if case .failed(let why) = link.state { Text(why).foregroundStyle(.red) }
                Button { link.startDemo() } label: { Label("Try a demo drive", systemImage: "play.circle") }
                    .accessibilityIdentifier("simDemo")
            } footer: {
                Text("See your speed, gear, pedals and lap times live, then replay every lap.")
            }
            Section("How to connect") {
                step(1, "Put this phone and your gaming PC on the same Wi-Fi or home network.")
                step(2, "Start Assetto Corsa and get in the car on track. The menu doesn't send anything.")
                step(3, "Tap Connect to my PC, and allow Local Network if your iPhone asks.")
                DisclosureGroup("Not connecting?") {
                    Text("On the PC, let Assetto Corsa through Windows Firewall on private networks. On the phone, check Settings › Apps › CurveCrew › Local Network. Guest Wi-Fi often blocks this.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Text("You can also type the PC's address. On the PC it's in Settings › Network & internet › your network, next to IPv4 address.")
                        .font(.footnote).foregroundStyle(.secondary)
                    TextField("192.168.1.20", text: $typed)
                        .keyboardType(.numbersAndPunctuation).autocorrectionDisabled().textInputAutocapitalization(.never)
                }
            }
        }
    }

    private func step(_ n: Int, _ text: String) -> some View {
        Label { Text(text).font(.subheadline) } icon: { Image(systemName: "\(n).circle.fill").foregroundStyle(Theme.accent) }
    }

    @ViewBuilder private var live: some View {
        Section {
            if link.state == .searching {
                HStack(spacing: 12) { ProgressView(); Text("Looking for the game on your Wi-Fi…").foregroundStyle(.secondary) }
            } else {
                SimGauges(info: link.info, frame: link.frame, status: status)
            }
            Button(role: .destructive) { saved = link.stop() } label: {
                Label(link.state == .searching ? "Cancel" : "Stop and save", systemImage: "stop.fill").frame(maxWidth: .infinity)
            }
            .accessibilityIdentifier("simStop")
            // Below the button, so Stop is always in sight.
            if link.trail.count > 1 {
                SimMap(samples: link.trail, isDemo: link.isDemo) { fit in
                    if let f = link.frame { SimDot(at: (Float(f.x), Float(f.z)), fit: fit) }
                }
                .listRowInsets(EdgeInsets())
            }
        } footer: {
            if link.state != .searching { Text("Keep this page open while you drive. Leaving the app stops and saves.") }
        }
    }

    private var status: String {
        link.state == .waiting ? "Waiting for the game" : link.isDemo ? "Demo" : "Live from your PC"
    }
}

struct SimGauges: View {
    let info: SimInfo?
    let frame: SimFrame?
    let status: String

    var body: some View {
        let f = frame ?? SimFrame()
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(info?.trackTitle ?? "").font(.headline)
                    Text("\(info?.carTitle ?? "") · lap \(f.lapCount + 1)").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text("● \(status)").font(.caption.weight(.semibold))
                    .foregroundStyle(status.hasPrefix("Waiting") ? .orange : .green)
                    .accessibilityIdentifier("simStatus")
            }
            HStack(alignment: .firstTextBaseline) {
                Text("\(Int(f.mph.rounded()))").font(Theme.instrument(72, weight: .bold)).minimumScaleFactor(0.5).lineLimit(1)
                Text("mph").foregroundStyle(.secondary)
                Spacer()
                Text(f.gearLabel).font(Theme.instrument(56, weight: .bold)).foregroundStyle(Theme.accent)
                Text("gear").foregroundStyle(.secondary)
            }
            Text("\(Int(f.rpm)) rpm").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
            HStack(spacing: 16) {
                bar("Throttle", f.gas, .green)
                bar("Brake", f.brake, .red)
            }
            HStack {
                time("This lap", f.lapMs); Spacer(); time("Last", f.lastMs); Spacer(); time("Best", f.bestMs)
            }
        }
        .padding(.vertical, 6)
    }

    private func bar(_ name: String, _ v: Double, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            DashLabel(name)
            ProgressView(value: min(1, max(0, v))).tint(color).scaleEffect(y: 2)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(name) \(Int(min(1, max(0, v)) * 100)) percent")
    }

    private func time(_ name: String, _ ms: Int) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            DashLabel(name)
            Text(SimFormat.lap(ms)).font(Theme.instrument(16))
        }
    }
}

struct SimRow: View {
    let session: SimSession

    var body: some View {
        HStack(spacing: 12) {
            if session.hasDrive {
                SimOutline(points: session.outline).frame(width: 52, height: 40)
            } else {
                Image(systemName: "play.rectangle.fill").font(.title2).foregroundStyle(Theme.accent).frame(width: 52, height: 40)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(session.title).font(.headline)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        var parts = [session.date.formatted(.dateTime.month(.abbreviated).day())]
        if session.isDemo { parts.append("demo") }
        if session.hasDrive { parts.append(String(format: "%.1f mi", session.miles)) }
        if let b = session.bestLap { parts.append("best \(SimFormat.lap(b.ms))") }
        if session.hasDrive, session.clip != nil { parts.append("video") }
        return parts.joined(separator: " · ")
    }
}

/// Fits the game's flat map into a view, same scale both ways.
struct SimFit {
    let minX: Float, minZ: Float, w: Float, h: Float
    /// The demo's aerial photo, edge to edge.
    static let photo = SimFit([Float(-SimDemo.photoMeters.width / 2), Float(SimDemo.photoMeters.width / 2)],
                              [Float(-SimDemo.photoMeters.height / 2), Float(SimDemo.photoMeters.height / 2)], inset: 0)
    let inset: CGFloat
    init(_ xs: [Float], _ zs: [Float], inset: CGFloat = 22) {
        self.inset = inset
        minX = xs.min() ?? 0; minZ = zs.min() ?? 0
        w = max(1, (xs.max() ?? 1) - minX); h = max(1, (zs.max() ?? 1) - minZ)
    }
    func point(_ x: Float, _ z: Float, in size: CGSize) -> CGPoint {
        let s = min((size.width - inset * 2) / CGFloat(w), (size.height - inset * 2) / CGFloat(h))
        return CGPoint(x: (size.width - CGFloat(w) * s) / 2 + CGFloat(x - minX) * s,
                       y: (size.height - CGFloat(h) * s) / 2 + CGFloat(z - minZ) * s)
    }
}

struct SimOutline: View {
    let points: [[Float]]
    var body: some View {
        Canvas { ctx, size in
            let p = points.filter { $0.count == 2 }
            let fit = SimFit(p.map { $0[0] }, p.map { $0[1] }, inset: 3)
            var path = Path()
            path.addLines(p.map { fit.point($0[0], $0[1], in: size) })
            ctx.stroke(path, with: .color(.white.opacity(0.9)), style: StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round))
            ctx.stroke(path, with: .color(Color(white: 0.25)), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        }
        .accessibilityHidden(true)
    }
}

/// Where the replay is. Only the car, the readout and the chart lines watch it, so the
/// track and the charts aren't redrawn on every step.
@MainActor
@Observable
final class SimClock {
    private(set) var at = 0.0
    private(set) var playing = false
    private(set) var samples: [SimSample] = []
    @ObservationIgnored private var task: Task<Void, Never>?

    var length: Double { Double((samples.last?.t ?? 0) - (samples.first?.t ?? 0)) }

    func load(_ s: [SimSample]) { pause(); samples = s; at = 0 }
    func seek(_ t: Double) {
        at = min(max(0, t), length)
        if playing { play() }   // carry on from here
    }
    func pause() { task?.cancel(); task = nil; playing = false }

    /// Follows the phone's clock, so a slow phone skips pictures instead of slowing down.
    func play() {
        pause()
        guard length > 0 else { return }
        if at >= length { at = 0 }
        playing = true
        let from = at, began = ProcessInfo.processInfo.systemUptime
        task = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(33))
                guard !Task.isCancelled, let self else { return }
                self.at = min(self.length, from + ProcessInfo.processInfo.systemUptime - began)
                if self.at >= self.length { self.pause(); return }
            }
        }
    }

    /// The stored moment before the clock, and how far on to the next (0 to 1).
    var place: (Int, Float) {
        guard let first = samples.first else { return (0, 0) }
        let t = first.t + Float(at)
        var lo = 0, hi = samples.count - 1
        while lo < hi { let m = (lo + hi + 1) / 2; if samples[m].t <= t { lo = m } else { hi = m - 1 } }
        guard lo + 1 < samples.count else { return (lo, 0) }
        return (lo, max(0, min(1, (t - samples[lo].t) / max(0.001, samples[lo + 1].t - samples[lo].t))))
    }

    /// Between two stored moments, so the car glides.
    var now: SimSample? {
        guard !samples.isEmpty else { return nil }
        let (lo, k) = place
        var s = samples[lo]
        if lo + 1 < samples.count {
            let n = samples[lo + 1]
            s.x += (n.x - s.x) * k; s.z += (n.z - s.z) * k; s.mph += (n.mph - s.mph) * k
        }
        return s
    }
}

/// Track, moving car, speed and pedals, laps, and the video.
struct SimDetail: View {
    let id: UUID
    @State private var store = SimStore.shared
    @State private var all: [SimSample] = []
    /// nil: the whole session.
    @State private var lap: Int?
    @State private var clock = SimClock()
    @State private var following = false
    @State private var thin: [SimSample] = []
    @State private var renaming = false
    @State private var name = ""
    @State private var player: AVPlayer?

    private var session: SimSession? { store.sessions.first { $0.id == id } }
    private var isDemo: Bool { session?.isDemo == true }

    var body: some View {
        List {
            if let s = session {
                if s.hasDrive { replay; charts; laps(s) }
                video(s)
            }
        }
        .appBackground()
        .navigationTitle(session?.title ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { SimBadge() }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Rename", systemImage: "pencil") { name = session?.title ?? ""; renaming = true }
            }
        }
        .alert("Rename", isPresented: $renaming) {
            TextField("Name", text: $name)
            Button("Save") { store.rename(id, name) }
            Button("Cancel", role: .cancel) {}
        }
        .task {
            guard all.isEmpty, session?.hasDrive == true else { return }
            all = store.samples(id)
            pick(session?.bestLap?.number)
        }
        .task(id: session?.clip) { player = session.flatMap(store.clipURL).map { AVPlayer(url: $0) } }
        .onDisappear { clock.pause(); player?.pause() }
    }

    private func pick(_ n: Int?) {
        let part = n.map { k in all.filter { Int($0.lap) == k - 1 } } ?? all
        lap = part.count > 1 ? n : nil
        let shown = part.count > 1 ? part : all
        clock.load(shown)
        let step = max(1, shown.count / 500)
        thin = stride(from: 0, to: shown.count, by: step).map { shown[$0] }
    }

    private var replay: some View {
        Section {
            if thin.count > 1 {
                if isDemo {
                    Picker("View", selection: $following) {
                        Text("Whole track").tag(false)
                        Text("Follow the car").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("simView")
                }
                Group {
                    if following, isDemo {
                        SimFollowMap(clock: clock).frame(height: 420)
                    } else {
                        SimMap(samples: thin, isDemo: isDemo) { fit in SimCar(clock: clock, fit: fit) }
                    }
                }
                .listRowInsets(EdgeInsets())
                SimReadout(clock: clock)
                SimTransport(clock: clock)
            } else {
                Text("This session's drive data can't be read.").foregroundStyle(.secondary)
            }
        } footer: {
            Text("Red is slow, green is fast." + (isDemo ? " The demo is a made-up lap over real aerial pictures (USGS and USDA). Follow the car needs a connection. Your own laps are drawn as a track map, because the game doesn't send its scenery." : ""))
        }
    }

    @ViewBuilder private var charts: some View {
        if thin.count > 1 {
            Section(lap.map { "Lap \($0)" } ?? "Whole session") {
                SimChart(samples: thin, pedals: false, clock: clock).equatable().frame(height: 130)
                SimChart(samples: thin, pedals: true, clock: clock).equatable().frame(height: 110)
            }
        }
    }

    private func laps(_ s: SimSession) -> some View {
        Section {
            ForEach(s.laps) { l in
                choice("Lap \(l.number)", SimFormat.lap(l.ms), best: l == s.bestLap, on: lap == l.number) { pick(l.number) }
            }
            choice("Whole session", SimFormat.clock(s.seconds), best: false, on: lap == nil) { pick(nil) }
        } header: {
            Text("Laps")
        } footer: {
            Text([s.car, String(format: "%.1f mi", s.miles), "top \(Int(s.topMph.rounded())) mph in the game"].filter { !$0.isEmpty }.joined(separator: " · "))
        }
    }

    private func choice(_ title: String, _ value: String, best: Bool, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Image(systemName: on ? "largecircle.fill.circle" : "circle").foregroundStyle(Theme.accent)
                Text(title).foregroundStyle(.primary)
                Spacer()
                if best { Text("best").font(.caption).foregroundStyle(Theme.accent) }
                Text(value).font(Theme.instrument(16)).foregroundStyle(best ? Theme.accent : .primary)
            }
        }
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func video(_ s: SimSession) -> some View {
        Section("Your gameplay video") {
            if let player {
                VideoPlayer(player: player).frame(height: 210).clipShape(.rect(cornerRadius: 12))
                if s.hasDrive { Button("Remove the video", role: .destructive) { store.removeClip(id) } }
            }
            SimClipPicker(session: id, label: s.clip == nil ? "Add a video from Photos" : "Choose another video")
        }
    }
}

struct SimCar: View {
    let clock: SimClock
    let fit: SimFit
    var body: some View {
        if let n = clock.now { SimDot(at: (n.x, n.z), fit: fit) }
    }
}

/// The car on a map seen from above: small and plain, so the track stays the picture.
struct SimDot: View {
    let at: (x: Float, z: Float)
    let fit: SimFit
    var body: some View { GeometryReader { g in SimDotMark().position(fit.point(at.x, at.z, in: g.size)) } }
}

struct SimDotMark: View {
    var body: some View {
        Circle().fill(.white).frame(width: 11, height: 11)
            .overlay(Circle().stroke(.black.opacity(0.85), lineWidth: 2.5))
            .shadow(color: .black.opacity(0.7), radius: 4)
            .accessibilityHidden(true)
    }
}

/// The track from above, with whatever moves on it on top. The demo lies on a real aerial
/// photo; the game's own tracks are drawn as asphalt.
struct SimMap<Car: View>: View {
    let samples: [SimSample]
    let isDemo: Bool
    @ViewBuilder var car: (SimFit) -> Car

    var body: some View {
        Group {
            if isDemo, let photo = SimDemo.photo {
                Image(uiImage: photo).resizable()
                    .aspectRatio(SimDemo.photoMeters.width / SimDemo.photoMeters.height, contentMode: .fit)
                    .overlay { SimTrack(samples: samples, fit: .photo, asphalt: false).equatable() }
                    .overlay { car(.photo) }
            } else {
                let fit = SimFit(samples.map(\.x), samples.map(\.z))
                SimTrack(samples: samples, fit: fit, asphalt: true).equatable()
                    .overlay { car(fit) }
                    .frame(height: 300)
                    .background(Color(red: 0.10, green: 0.12, blue: 0.11))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Track map, colored by speed")
    }
}

/// The demo lap from a helicopter behind the car, over Apple's 3D satellite pictures.
struct SimFollowMap: View {
    let clock: SimClock
    private let path: FlyoverPath
    private let line: [CLLocationCoordinate2D]
    @State private var position: MapCameraPosition

    init(clock: SimClock) {
        self.clock = clock
        path = FlyoverPath(points: clock.samples.map { SimDemo.coordinate(Double($0.x), Double($0.z)) })
        line = path.coordinates
        _position = State(initialValue: .camera(Self.camera(path, clock)))
    }

    static func camera(_ path: FlyoverPath, _ clock: SimClock) -> MapCamera {
        let m = along(path, clock), p = path.pose(at: m + 25, lookBehind: 70, lookAhead: 90)
        return MapCamera(centerCoordinate: .init(latitude: p.lat, longitude: p.lng), distance: 260, heading: p.heading, pitch: 66)
    }

    static func along(_ path: FlyoverPath, _ clock: SimClock) -> Double {
        let (i, k) = clock.place, c = path.cumulative
        guard i + 1 < c.count else { return path.total }
        return c[i] + (c[i + 1] - c[i]) * Double(k)
    }

    var body: some View {
        Map(position: $position, interactionModes: []) {
            MapPolyline(coordinates: line).stroke(.white.opacity(0.55), style: StrokeStyle(lineWidth: 3, lineCap: .round))
            SimFollowCar(path: path, clock: clock)
        }
        .mapStyle(.imagery(elevation: .realistic))
        .mapControls { }
        .onChange(of: clock.at) { _, _ in position = .camera(Self.camera(path, clock)) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Following the car over satellite pictures")
    }
}

private struct SimFollowCar: MapContent {
    let path: FlyoverPath
    let clock: SimClock
    var body: some MapContent {
        let p = path.point(at: SimFollowMap.along(path, clock))
        Annotation("", coordinate: .init(latitude: p[0], longitude: p[1]), anchor: .center) { SimDotMark().scaleEffect(1.3) }
            .annotationTitles(.hidden)
    }
}

struct SimReadout: View {
    let clock: SimClock
    var body: some View {
        if let n = clock.now {
            HStack(alignment: .firstTextBaseline) {
                Text("\(Int(n.mph.rounded()))").font(Theme.instrument(30, weight: .bold))
                Text("mph").foregroundStyle(.secondary)
                Spacer()
                Text("gear \(SimFrame.gearLabel(Int(n.gear)))")
                Spacer()
                Text(n.brake > 0.02 ? "brake \(Int(n.brake * 100))%" : "throttle \(Int(n.gas * 100))%")
                    .foregroundStyle(n.brake > 0.02 ? .red : .green)
            }
            .font(.subheadline.monospacedDigit())
        }
    }
}

struct SimTransport: View {
    let clock: SimClock
    var body: some View {
        HStack(spacing: 12) {
            Button { clock.playing ? clock.pause() : clock.play() } label: {
                Image(systemName: clock.playing ? "pause.fill" : "play.fill").font(.title3)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(clock.playing ? "Pause" : "Play")
            .accessibilityIdentifier("simPlay")
            Slider(value: Binding(get: { clock.at }, set: { clock.seek($0) }), in: 0...max(0.1, clock.length))
                .accessibilityLabel("Position in the replay")
            Text(SimFormat.clock(clock.at)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                .accessibilityIdentifier("simClock")
        }
    }
}

/// Speed, or throttle and brake. The chart is drawn once; only the line over it moves.
struct SimChart: View, Equatable {
    let samples: [SimSample]
    let pedals: Bool
    let clock: SimClock

    nonisolated static func == (a: Self, b: Self) -> Bool { a.pedals == b.pedals && a.samples == b.samples }

    var body: some View {
        let start = samples.first?.t ?? 0
        Chart {
            ForEach(Array(samples.enumerated()), id: \.offset) { _, s in
                if pedals {
                    LineMark(x: .value("Seconds", s.t - start), y: .value("%", s.gas * 100), series: .value("Pedal", "Throttle"))
                        .foregroundStyle(by: .value("Pedal", "Throttle"))
                    LineMark(x: .value("Seconds", s.t - start), y: .value("%", s.brake * 100), series: .value("Pedal", "Brake"))
                        .foregroundStyle(by: .value("Pedal", "Brake"))
                } else {
                    LineMark(x: .value("Seconds", s.t - start), y: .value("mph", s.mph), series: .value("Pedal", "Speed"))
                        .foregroundStyle(by: .value("Pedal", "Speed"))
                }
            }
        }
        .chartForegroundStyleScale(["Throttle": Color.green, "Brake": Color.red, "Speed": Theme.accent])
        .chartLegend(.hidden)
        .chartXScale(domain: 0...max(0.1, Double((samples.last?.t ?? 0) - start)))
        .chartYAxisLabel(pedals ? "% throttle (green), brake (red)" : "mph")
        .chartOverlay { proxy in SimPlayhead(clock: clock, proxy: proxy) }
        .accessibilityLabel(pedals ? "Throttle and brake" : "Speed")
    }
}

struct SimPlayhead: View {
    let clock: SimClock
    let proxy: ChartProxy
    var body: some View {
        GeometryReader { g in
            if let area = proxy.plotFrame, let x = proxy.position(forX: clock.at) {
                let plot = g[area]
                Rectangle().fill(.primary.opacity(0.6)).frame(width: 1.5, height: plot.height)
                    .position(x: plot.minX + x, y: plot.midY)
            }
        }
        .allowsHitTesting(false)
    }
}

/// Drawn once per lap choice, not on every step of the replay.
struct SimTrack: View, Equatable {
    let samples: [SimSample]
    let fit: SimFit
    /// Draw the road itself. Off over a photo, which already has one.
    let asphalt: Bool

    nonisolated static func == (a: Self, b: Self) -> Bool { a.asphalt == b.asphalt && a.samples == b.samples }

    var body: some View {
        Canvas { ctx, size in
            let low = samples.map(\.mph).min() ?? 0, high = samples.map(\.mph).max() ?? 1
            let at = samples.map { fit.point($0.x, $0.z, in: size) }
            // Back to the pits: don't draw a line across the map.
            let joined = zip(samples, samples.dropFirst()).map { a, b in
                hypot(b.x - a.x, b.z - a.z) <= max(60, a.mph * 0.447 * (b.t - a.t) * 3)
            }
            var road = Path()
            for i in at.indices { if i > 0, joined[i - 1] { road.addLine(to: at[i]) } else { road.move(to: at[i]) } }
            func stroke(_ c: Color, _ w: CGFloat) {
                ctx.stroke(road, with: .color(c), style: StrokeStyle(lineWidth: w, lineCap: .round, lineJoin: .round))
            }
            if asphalt {
                stroke(Color(red: 0.20, green: 0.23, blue: 0.20), 26)   // run-off
                stroke(Color(white: 0.92), 15)                          // white edge lines
                stroke(Color(white: 0.23), 12.5)
            } else {
                stroke(.black.opacity(0.35), 6)
            }
            for i in joined.indices where joined[i] {
                var p = Path()
                p.move(to: at[i]); p.addLine(to: at[i + 1])
                ctx.stroke(p, with: .color(SimFormat.color(samples[i + 1].mph, low, high)),
                           style: StrokeStyle(lineWidth: asphalt ? 3 : 3.5, lineCap: .round))
            }
        }
    }
}

struct SimClipPicker: View {
    let session: UUID?
    let label: String
    @State private var item: PhotosPickerItem?
    @State private var busy = false
    @State private var problem: String?

    var body: some View {
        PhotosPicker(selection: $item, matching: .videos, preferredItemEncoding: .current) {
            HStack {
                Label(busy ? "Copying the video…" : label, systemImage: "video.badge.plus")
                if busy { Spacer(); ProgressView() }
            }
        }
        .disabled(busy)
        .accessibilityIdentifier("simAddVideo")
        .onChange(of: item) { _, new in
            guard let new else { return }
            busy = true
            problem = nil
            Task {
                do {
                    guard let m = try await new.loadTransferable(type: SimMovie.self) else { throw CocoaError(.fileReadUnknown) }
                    try SimStore.shared.addClip(m.url, to: session)
                } catch {
                    problem = "Couldn't copy that video. Check that the phone has room for it."
                }
                busy = false
                item = nil
            }
        }
        if let problem { Text(problem).font(.footnote).foregroundStyle(.red) }
    }
}

#if DEBUG
/// CI pictures: a finished demo session, open.
struct SimDebugReplay: View {
    @State private var id: UUID?
    var body: some View {
        Group { if let id { SimDetail(id: id) } else { ProgressView() } }
            .task { if id == nil { id = SimStore.shared.add(SimDemo.recorded(seconds: 220), isDemo: !UserDefaults.standard.bool(forKey: "SWSimOwn"))?.id } }
    }
}
#endif
