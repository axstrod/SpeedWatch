import MapKit
import SwiftUI

/// "Preview" under a route: plays the whole route in 3D before you drive it,
/// in First person, Backside (close follow cam) or Bird view.
struct RoutePreviewScreen: View {
    let route: SavedRoute
    var initialMode: FlyoverPlayer.Mode = .chase
    @Environment(\.dismiss) private var dismiss
    @State private var player: FlyoverPlayer?
    @State private var error: String?
    @State private var position: MapCameraPosition = .automatic
    @State private var line: [CLLocationCoordinate2D] = []
    @State private var showLookAround = false
    @State private var scene: MKLookAroundScene?

    var body: some View {
        ZStack {
            Map(position: $position, interactionModes: player == nil ? .all : []) {
                if line.count > 1 {
                    MapPolyline(coordinates: line).stroke(Theme.accent.opacity(0.85), style: StrokeStyle(lineWidth: 6, lineCap: .round))
                }
                if let player { FlyoverCar(player: player) }
            }
            .mapStyle(.hybrid(elevation: .realistic, pointsOfInterest: .excludingAll))
            .ignoresSafeArea()
            .onChange(of: player?.along) { _, _ in
                if let cam = player?.camera { position = .camera(cam) }
            }

            if player == nil {
                VStack(spacing: 12) {
                    if let error {
                        Label(error, systemImage: "wifi.slash").multilineTextAlignment(.center)
                        Button("Close") { dismiss() }.buttonStyle(.borderedProminent)
                    } else {
                        ProgressView()
                        Text("Loading \(route.name)…").font(.headline)
                    }
                }
                .padding(20)
                .background(.regularMaterial, in: .rect(cornerRadius: 16))
            }
        }
        .safeAreaInset(edge: .bottom) {
            if let player {
                VStack(spacing: 0) {
                    if player.mode == .driver { DriverDashOverlay(mph: player.displayMph) }
                    FlyoverControls(player: player, onLookAround: lookAround, onClose: close, title: "Preview: \(route.name)")
                }
            }
        }
        .lookAroundViewer(isPresented: $showLookAround, initialScene: scene)
        .task { await load() }
        .onDisappear { player?.pause() }
    }

    private func lookAround() {
        guard let p = player else { return }
        p.pause()
        let c = p.coordinate
        Task {
            scene = try? await MKLookAroundSceneRequest(coordinate: c).scene
            if scene != nil { showLookAround = true }
        }
    }

    private func close() {
        player?.pause()
        dismiss()
    }

    private func load() async {
        guard player == nil else { return }
        let pts = route.waypoints.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lng) }
        guard pts.count >= 2 else { error = "This route needs at least two points."; return }
        do {
            let (coords, steps) = try await RoadStore.route(through: pts)
            guard coords.count > 1 else { error = "Apple Maps returned no road for this route."; return }
            // Maneuvers: each step's text is the turn at the END of its stretch,
            // so its distance along the route is the running total of steps.
            var along = 0.0
            var maneuvers: [RouteProgress.Maneuver] = []
            for s in steps {
                along += s.distance
                if !s.instructions.isEmpty, s.distance > 0 { maneuvers.append(.init(along: along, instruction: s.instructions)) }
            }
            line = coords
            let p = FlyoverPlayer(path: FlyoverPath(points: coords.map { [$0.latitude, $0.longitude] }, maneuvers: maneuvers),
                                  destinationName: route.name)
            p.setMode(initialMode)
            position = .camera(p.camera)
            player = p
            print("SpeedWatch PREVIEW started \(route.templateID ?? route.name) \(Int(p.path.total)) m mode=\(p.mode.rawValue)"); fflush(stdout)
            p.play()
        } catch {
            self.error = "Couldn't load the route. Check your signal and try again."
        }
    }
}
