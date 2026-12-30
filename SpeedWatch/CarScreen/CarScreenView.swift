import CoreLocation
import MapKit
import SwiftUI

/// What a connected screen shows: map, speed, limit, next turn and camera
/// alerts, sized to read at a glance. Only driving information on purpose: no
/// meets, posts, photos or anything else from the phone.
struct CarScreenView: View {
    private let trip = AppModel.shared.trip
    private let nav = AppModel.shared.nav
    private let night = NightDrive.shared
    @State private var position: MapCameraPosition = .automatic
    @State private var heading = 0.0
    /// What the map is showing right now, which trails the target while it animates.
    @State private var shown: CLLocationCoordinate2D?
    @State private var notice: TripSession.Notice?

    var body: some View {
        GeometryReader { geo in
            // 1 unit = 1% of a 16:9 screen's height, so it reads the same on any resolution.
            let u = min(geo.size.height, geo.size.width * 9 / 16) / 100
            Group {
                if let p = puck {
                    if geo.size.width >= geo.size.height {
                        HStack(spacing: 0) {
                            map(p)
                            panel(u).frame(width: 62 * u)
                        }
                    } else {
                        VStack(spacing: 0) {
                            map(p)
                            panel(u).frame(height: 80 * u)
                        }
                    }
                } else {
                    idle(u)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .background(Color.black)
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
        .colorMultiply(night.isActive ? night.multiply : .white)
        .task(id: trip.notice) {
            notice = trip.notice
            guard notice != nil else { return }
            try? await Task.sleep(for: .seconds(12))
            if !Task.isCancelled { notice = nil }
        }
    }

    // MARK: Map

    /// The guidance arrow, or the plain GPS fix when no route is running.
    private var puck: NavigationModel.Puck? {
        guard trip.isActive else { return nil }
        if nav.phase == .navigating || nav.phase == .arrived, let p = nav.puck { return p }
        guard let l = trip.location.fix else { return nil }
        let moving = l.course >= 0 && l.speed > 1.5
        return .init(lat: l.coordinate.latitude, lng: l.coordinate.longitude,
                     heading: moving ? l.course : heading, speed: max(0, l.speed))
    }

    private func map(_ p: NavigationModel.Puck) -> some View {
        Map(position: $position, interactionModes: []) {
            if nav.phase == .navigating || nav.phase == .arrived {
                ForEach(Array(nav.upcomingLines.enumerated()), id: \.offset) { _, line in
                    MapPolyline(coordinates: line)
                        .stroke(NavColor.route.opacity(0.45), style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
                }
                if nav.traveledLine.count >= 2 {
                    MapPolyline(coordinates: nav.traveledLine)
                        .stroke(NavColor.traveled.opacity(0.6), style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round))
                }
                if nav.aheadLine.count >= 2 {
                    MapPolyline(coordinates: nav.aheadLine)
                        .stroke(NavColor.route, style: StrokeStyle(lineWidth: 9, lineCap: .round, lineJoin: .round))
                }
            }
            CameraLayer(cameras: camerasNear(p))
            Annotation("You", coordinate: p.coordinate, anchor: .center) { NavPuck() }
                .annotationTitles(.hidden)
        }
        .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
        .onAppear { position = .camera(MapScreen.guidanceCamera(for: p, mode: nav.mode)) }
        .onChange(of: p) { _, p in
            heading = p.heading
            let target = MapScreen.guidanceCamera(for: p, mode: nav.mode)
            if Self.isBehind(shown, target.centerCoordinate, speed: p.speed) {
                position = .camera(target)      // jump, or the arrow leaves the screen
            } else {
                withAnimation(.linear(duration: 0.95)) { position = .camera(target) }
            }
        }
        .onMapCameraChange(frequency: .continuous) { shown = $0.camera.centerCoordinate }
        .mapControls { }
    }

    /// The map is more than about 3 seconds of driving behind the car.
    static func isBehind(_ shown: CLLocationCoordinate2D?, _ target: CLLocationCoordinate2D, speed: Double) -> Bool {
        guard let shown else { return true }
        let d = CLLocation(latitude: shown.latitude, longitude: shown.longitude)
            .distance(from: CLLocation(latitude: target.latitude, longitude: target.longitude))
        return d > max(60, speed * 3)
    }

    private func camerasNear(_ p: NavigationModel.Puck) -> [Camera] {
        CameraStore.shared.cameras.filter { abs($0.lat - p.lat) < 0.03 && abs($0.lng - p.lng) < 0.035 }
    }

    // MARK: Side panel

    private func panel(_ u: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 3 * u) {
            HStack(alignment: .center, spacing: 3 * u) {
                VStack(alignment: .leading, spacing: -2 * u) {
                    Text(trip.speedMph.map { "\(Int($0.rounded()))" } ?? "--")
                        .font(.system(size: 26 * u, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .foregroundStyle(trip.isOver ? .red : .white)
                    Text("mph").font(.system(size: 5 * u, weight: .semibold)).foregroundStyle(.white.opacity(0.65))
                }
                Spacer(minLength: 0)
                if let l = trip.nearestLimit { SpeedLimitSign(limit: l, scale: u * 0.42) }
            }
            if let text = trip.cameraAhead ?? notice?.text {
                // "Camera 35 mph · 800 ft": the distance big, the rest under it.
                let parts = text.components(separatedBy: " · ")
                VStack(alignment: .leading, spacing: 0.5 * u) {
                    Label(parts.last ?? text, systemImage: trip.cameraAhead != nil ? "camera.fill" : "exclamationmark.triangle.fill")
                        .font(.system(size: (parts.count > 1 ? 8 : 5.5) * u, weight: .bold))
                        .lineLimit(3)
                        .minimumScaleFactor(0.7)
                    if parts.count > 1 { Text(parts[0]).font(.system(size: 5 * u, weight: .semibold)).lineLimit(1) }
                }
                    .foregroundStyle(.black)
                    .padding(2.5 * u)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.orange, in: .rect(cornerRadius: 2.5 * u))
            }
            Spacer(minLength: 0)
            guidance(u)
        }
        .padding(4 * u)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(red: 0.07, green: 0.08, blue: 0.10))
    }

    @ViewBuilder
    private func guidance(_ u: CGFloat) -> some View {
        if nav.phase == .arrived {
            turn("Arrived", distance: nil, u)
        } else if nav.phase == .navigating, let p = nav.progress {
            if let m = p.nextManeuver {
                turn(m.instruction, distance: p.distanceToNext.map(Units.distance), u)
            }
            HStack {
                Text(Units.distance(nav.remainingDistance))
                Spacer()
                if let t = nav.remainingTime {
                    Text("Arrive \(Date().addingTimeInterval(t).formatted(date: .omitted, time: .shortened))")
                }
            }
            .font(.system(size: 4.5 * u, weight: .semibold))
            .foregroundStyle(.white.opacity(0.75))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        } else if AppModel.shared.run.isActive, let next = DriveLiveActivity.shared.next {
            turn(next, distance: nil, u)
        } else {
            Text(String(format: "%.1f mi driven", trip.tripMiles))
                .font(.system(size: 5 * u, weight: .semibold))
                .foregroundStyle(.white.opacity(0.75))
        }
    }

    private func turn(_ text: String, distance: String?, _ u: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 1.5 * u) {
            HStack(spacing: 3 * u) {
                Image(systemName: text == "Arrived" ? "flag.checkered" : TurnSymbol.name(for: text))
                    .font(.system(size: 12 * u, weight: .bold))
                if let distance {
                    Text(distance).font(.system(size: 9 * u, weight: .bold, design: .rounded)).lineLimit(1).minimumScaleFactor(0.6)
                }
            }
            Text(text).font(.system(size: 6 * u, weight: .semibold)).lineLimit(3).minimumScaleFactor(0.7)
        }
        .foregroundStyle(.white)
    }

    private func idle(_ u: CGFloat) -> some View {
        VStack(spacing: 3 * u) {
            Image(systemName: "road.lanes.curved.right").font(.system(size: 20 * u, weight: .semibold)).foregroundStyle(.orange)
            Text("CurveCrew").font(.system(size: 10 * u, weight: .bold))
            Text(trip.isActive ? "Finding your location" : "Start a drive on your phone")
                .font(.system(size: 5.5 * u, weight: .medium)).foregroundStyle(.white.opacity(0.7))
        }
        .foregroundStyle(.white)
    }
}
