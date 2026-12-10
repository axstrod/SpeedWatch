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
    @State private var photo: PhotoDrivePlayer?

    var body: some View {
        if let photo {
            PhotoDriveView(player: photo, title: route.name, onExit: exitPhotoDrive, onClose: close)
        } else {
            preview
        }
    }

    private var preview: some View {
        ZStack {
            if let player {
                FlyoverMap(player: player, line: line).ignoresSafeArea()
            } else {
                Map(position: $position).mapStyle(.hybrid(elevation: .realistic, pointsOfInterest: .excludingAll))
                    .ignoresSafeArea()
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
                    FlyoverControls(player: player, onLookAround: lookAround, onClose: close, title: "Preview: \(route.name)",
                                    onPhotoDrive: photoDriveAction)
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
        photo?.pause()
        dismiss()
    }

    /// Photo drive stays in test builds only: Look Around photos face
    /// whichever way Apple chooses (often the roadside), and MapKit has no way
    /// to set the heading, so it doesn't yet look like driving.
    private var photoDriveAction: (() -> Void)? {
        #if DEBUG
        return startPhotoDrive
        #else
        return nil
        #endif
    }

    private func startPhotoDrive() {
        guard let p = player else { return }
        p.pause()
        let d = PhotoDrivePlayer(path: p.path)
        d.seek(toFraction: p.progress)
        photo = d
        d.play()
    }

    private func exitPhotoDrive() {
        guard let d = photo else { return }
        d.pause()
        player?.seek(toFraction: d.progress)
        photo = nil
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
            #if DEBUG
            if UserDefaults.standard.bool(forKey: "SWPhotoDrive") { player = p; startPhotoDrive(); return }
            #endif
            p.play()
        } catch {
            self.error = "Couldn't load the route. Check your signal and try again."
        }
    }
}
