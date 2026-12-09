import MapKit
import SwiftUI

/// "Photo drive": a route played as Apple Look Around street photos, one
/// every ~40 m, with the user's garage vehicle drawn across the bottom so it
/// looks like the view from their own seat. It's a fast slideshow, not video:
/// Look Around has no smooth playback. Apple decides which way each photo
/// faces; we ask for the spot a little ahead so it tends to look down the road.
@MainActor
@Observable
final class PhotoDrivePlayer {
    static let spacing = 40.0
    /// Seconds per photo for the speed picker (slow, normal, fast).
    static let intervals: [Double] = [1.4, 0.8, 0.45]

    let path: FlyoverPath
    let stops: [Double]
    private(set) var index = 0
    private(set) var image: UIImage?
    private(set) var isPlaying = false
    private(set) var missing = 0
    var interval = 0.8

    @ObservationIgnored private var cache: [Int: UIImage] = [:]
    @ObservationIgnored private var failed: Set<Int> = []
    @ObservationIgnored private var inFlight: Set<Int> = []
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored var size = CGSize(width: 390, height: 640)

    init(path: FlyoverPath) {
        self.path = path
        let n = max(1, min(800, Int(path.total / Self.spacing)))
        stops = (0...n).map { min(path.total, Double($0) * path.total / Double(n)) }
    }

    var along: Double { stops[index] }
    var progress: Double { stops.count > 1 ? Double(index) / Double(stops.count - 1) : 0 }
    var finished: Bool { index >= stops.count - 1 }
    var coordinate: CLLocationCoordinate2D { let p = path.point(at: along); return .init(latitude: p[0], longitude: p[1]) }

    func play() {
        guard !isPlaying else { return }
        if finished { index = 0 }
        isPlaying = true
        loop = Task { [weak self] in await self?.run() }
    }

    func pause() { isPlaying = false; loop?.cancel(); loop = nil }
    func toggle() { isPlaying ? pause() : play() }

    func seek(toFraction f: Double) {
        index = Int((Double(stops.count - 1) * min(max(f, 0), 1)).rounded())
        show()
        prefetch()
    }

    private func run() async {
        show(); prefetch()
        while isPlaying, !Task.isCancelled {
            try? await Task.sleep(for: .seconds(interval))
            guard isPlaying, !Task.isCancelled else { break }
            if finished { pause(); break }
            // Give the next photo a moment to arrive rather than flashing blanks.
            var waited = 0.0
            while cache[index + 1] == nil, !failed.contains(index + 1), waited < 4, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100)); waited += 0.1
            }
            index += 1
            show(); prefetch()
        }
    }

    private func show() {
        if let img = cache[index] { image = img } else { load(index) }
    }

    private func prefetch() {
        for i in index...min(stops.count - 1, index + 5) where cache[i] == nil { load(i) }
        cache = cache.filter { abs($0.key - index) < 10 }
    }

    private func load(_ i: Int) {
        guard !inFlight.contains(i), !failed.contains(i) else { return }
        inFlight.insert(i)
        let p = path.point(at: min(path.total, stops[i] + 25))
        let target = CLLocationCoordinate2D(latitude: p[0], longitude: p[1])
        let size = size
        Task { [weak self] in
            let img = await Self.snapshot(at: target, size: size)
            guard let self else { return }
            inFlight.remove(i)
            if let img {
                cache[i] = img
                if i == index { image = img }
            } else {
                failed.insert(i); missing += 1
            }
        }
    }

    static func snapshot(at c: CLLocationCoordinate2D, size: CGSize) async -> UIImage? {
        guard let scene = try? await MKLookAroundSceneRequest(coordinate: c).scene else { return nil }
        let opts = MKLookAroundSnapshotter.Options()
        opts.size = size
        opts.pointOfInterestFilter = .excludingAll
        return try? await MKLookAroundSnapshotter(scene: scene, options: opts).snapshot.image
    }
}

/// Full-screen photo drive with the vehicle overlay and its own controls.
struct PhotoDriveView: View {
    let player: PhotoDrivePlayer
    let title: String
    var onExit: () -> Void
    var onClose: () -> Void
    private var vehicle: Vehicle? { HistoryStore.shared.defaultVehicleID.flatMap { HistoryStore.shared.vehicle(id: $0) } }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black
                if let img = player.image {
                    Image(uiImage: img)
                        .resizable().scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height).clipped()
                        .id(player.index)
                        .transition(.opacity)
                } else {
                    VStack(spacing: 8) {
                        ProgressView().tint(.white)
                        Text("Loading street photos…").font(.headline)
                    }
                    .foregroundStyle(.white)
                }
                VStack {
                    Spacer()
                    VehicleCockpit(kind: vehicle?.kind ?? .car, paint: Self.paint(vehicle?.colorName))
                        .frame(height: geo.size.height * 0.24)
                }
            }
            .animation(.easeInOut(duration: 0.3), value: player.index)
            .onAppear { player.size = CGSize(width: min(geo.size.width, 600), height: min(geo.size.height, 1000)) }
        }
        .ignoresSafeArea()
        .safeAreaInset(edge: .bottom) { controls }
        .onAppear {
            print("SpeedWatch PHOTODRIVE started \(player.stops.count) stops vehicle=\(vehicle?.kind.rawValue ?? "car")"); fflush(stdout)
        }
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline).lineLimit(1)
                    Text(vehicle.map { "Photo drive in your \($0.title)" } ?? "Photo drive")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button(action: onExit) { Label("3D", systemImage: "cube.fill") }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Back to 3D preview")
                Button(action: onClose) {
                    Image(systemName: "xmark.circle.fill").font(.title2).foregroundStyle(.secondary)
                }
                .accessibilityLabel("Close preview")
            }
            Slider(value: Binding(get: { player.progress }, set: { player.seek(toFraction: $0) }))
                .accessibilityLabel("Photo drive position")
            HStack {
                Button(action: player.toggle) {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.title2).frame(width: 44, height: 44)
                }
                .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
                Picker("Speed", selection: Binding(get: { player.interval }, set: { player.interval = $0 })) {
                    Text("Slow").tag(PhotoDrivePlayer.intervals[0])
                    Text("Normal").tag(PhotoDrivePlayer.intervals[1])
                    Text("Fast").tag(PhotoDrivePlayer.intervals[2])
                }
                .pickerStyle(.segmented)
            }
            Text(String(format: "%@ of %@%@", RouteProgress.shortDistance(player.along), RouteProgress.shortDistance(player.path.total),
                        player.missing > 0 ? " · \(player.missing) spots without street photos" : ""))
                .font(.caption).foregroundStyle(.secondary).monospacedDigit()
        }
        .padding(14)
        .background(.regularMaterial, in: .rect(cornerRadius: 16))
        .padding(.horizontal)
    }

    static func paint(_ name: String?) -> Color {
        switch name {
        case "black": Color(white: 0.08)
        case "white": Color(white: 0.92)
        case let n?: VehicleColor.color(n)
        case nil: .blue
        }
    }
}

/// Simple drawn cockpit for each vehicle type, painted the garage colour.
struct VehicleCockpit: View {
    let kind: VehicleKind
    let paint: Color

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = g.size.height
            switch kind {
            case .car, .aircraft:
                ZStack(alignment: .bottom) {
                    HoodShape()
                        .fill(LinearGradient(colors: [paint.opacity(0.95), paint, .black.opacity(0.9)], startPoint: .top, endPoint: .bottom))
                        .overlay(HoodShape().stroke(.white.opacity(0.25), lineWidth: 1))
                        .frame(height: h * 0.6)
                        .offset(y: -h * 0.32)
                    Rectangle().fill(LinearGradient(colors: [Color(white: 0.16), .black], startPoint: .top, endPoint: .bottom))
                        .frame(height: h * 0.4)
                    Circle().strokeBorder(Color(white: 0.12), lineWidth: h * 0.09)
                        .frame(width: h * 0.95, height: h * 0.95)
                        .offset(x: -w * 0.18, y: h * 0.45)
                }
            case .motorcycle:
                ZStack {
                    Capsule().fill(Color(white: 0.1)).frame(width: w * 0.8, height: h * 0.07).offset(y: -h * 0.1)
                    Ellipse().fill(LinearGradient(colors: [paint, .black.opacity(0.85)], startPoint: .top, endPoint: .bottom))
                        .frame(width: w * 0.38, height: h * 0.9).offset(y: h * 0.38)
                    RoundedRectangle(cornerRadius: 8).fill(Color(white: 0.08)).frame(width: w * 0.22, height: h * 0.2).offset(y: -h * 0.02)
                }
                .frame(width: w, height: h)
            case .bicycle:
                ZStack {
                    Capsule().fill(paint).frame(width: w * 0.6, height: h * 0.05).offset(y: h * 0.05)
                    Capsule().fill(Color(white: 0.1)).frame(width: w * 0.04, height: h * 0.6).offset(y: h * 0.4)
                }
                .frame(width: w, height: h)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct HoodShape: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: -r.width * 0.05, y: r.maxY))
        p.addLine(to: CGPoint(x: r.width * 0.12, y: r.height * 0.35))
        p.addQuadCurve(to: CGPoint(x: r.width * 0.88, y: r.height * 0.35), control: CGPoint(x: r.midX, y: -r.height * 0.15))
        p.addLine(to: CGPoint(x: r.width * 1.05, y: r.maxY))
        p.closeSubpath()
        return p
    }
}
