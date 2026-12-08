import SwiftUI
import MapKit

struct MapScreen: View {
    @State private var store: CameraStore
    @State private var trip: TripSession
    @State private var position: MapCameraPosition = .region(
        MKCoordinateRegion(center: .init(latitude: 37.3382, longitude: -121.8863),
                           span: .init(latitudeDelta: 0.22, longitudeDelta: 0.22)))
    @State private var selectedID: String?
    @State private var district: Int?          // nil == all

    init(store: CameraStore = .shared) {
        _store = State(initialValue: store)
        _trip = State(initialValue: TripSession(store: store))
    }

    private var visible: [Camera] {
        district.map { d in store.cameras.filter { $0.district == d } } ?? store.cameras
    }

    var body: some View {
        Map(position: $position, selection: $selectedID) {
            UserAnnotation()
            ForEach(visible) { cam in
                zones(for: cam)
                marker(for: cam)
            }
        }
        .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll))
        .mapControls {
            MapUserLocationButton()
            MapCompass()
            MapScaleView()
        }
        .overlay {
            if visible.isEmpty {
                ContentUnavailableView("No cameras in this district", systemImage: "camera.metering.unknown")
                    .background(.regularMaterial, in: .rect(cornerRadius: 16))
                    .padding(40)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .safeAreaInset(edge: .top) {
            VStack(spacing: 8) {
                header
                if trip.isActive || trip.location.auth == .denied {
                    TripBanner(trip: trip)
                }
            }
        }
        .safeAreaInset(edge: .bottom) { legend }
        .sheet(item: selectedCamera) { CameraDetailSheet(camera: $0) }
        .onChange(of: district) { fitAll() }
        // The brief's starting region (0.22° around downtown) leaves the
        // southernmost Santa Teresa Blvd camera just off screen, so frame all on launch.
        .onAppear {
            fitAll(animated: false)
            trip.onFirstAppear()
        }
        #if DEBUG
        .task { applyDebugLaunchArguments() }
        #endif
    }

    #if DEBUG
    /// CI hooks: `-SWDistrict N` filters, `-SWSelect first|limited|<id>` opens a sheet,
    /// `-SWAutoTrip YES` starts a trip (for the simulated drive).
    /// (Camera ids are wrapped in braces, which launch arguments parse as a dictionary, hence "limited".)
    private func applyDebugLaunchArguments() {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: "SWDistrict") != nil {
            district = defaults.integer(forKey: "SWDistrict")
        }
        if defaults.bool(forKey: "SWAutoTrip") {
            trip.start()
        }
        if let sel = defaults.string(forKey: "SWSelect") {
            switch sel {
            case "first": selectedID = visible.first?.id
            case "limited": selectedID = visible.first(where: { $0.speedLimitMph != nil })?.id
            default: selectedID = sel
            }
        }
    }
    #endif

    // MARK: - Map content

    /// One polyline per direction of travel. The polyline is the enforcement zone;
    /// the pin is just the handle.
    @MapContentBuilder
    private func zones(for cam: Camera) -> some MapContent {
        ForEach(Array(cam.validZones.enumerated()), id: \.offset) { _, zone in
            MapPolyline(coordinates: zone.coordinates)
                .stroke(cam.isActive ? Color.blue.opacity(0.75) : Color.gray.opacity(0.5),
                        style: StrokeStyle(lineWidth: 6, lineCap: .round))
        }
    }

    @MapContentBuilder
    private func marker(for cam: Camera) -> some MapContent {
        Annotation(cam.street, coordinate: cam.coordinate, anchor: .center) {
            Image(systemName: "camera.fill")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 24, height: 24)
                .background(cam.isActive ? Color.red : .gray, in: Circle())
                .overlay(Circle().stroke(.white, lineWidth: 2))
                .shadow(radius: 2)
                .accessibilityElement()
                .accessibilityLabel("Speed camera, \(cam.street)")
                .accessibilityValue(cam.speedLimitMph.map { "limit \($0) miles per hour" }
                                    ?? "limit unknown")
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier("cameraPin")
        }
        .annotationTitles(.hidden)   // a MapContent modifier in iOS 17, so it goes on the Annotation
        .tag(cam.id)
    }

    // MARK: - Chrome

    private var header: some View {
        HStack(spacing: 10) {
            Text(visible.count == 1 ? "1 speed camera" : "\(visible.count) speed cameras")
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .accessibilityIdentifier("cameraCount")
            Spacer()
            Button {
                trip.isActive ? trip.stop() : trip.start()
            } label: {
                Label(trip.isActive ? "Stop" : "Start",
                      systemImage: trip.isActive ? "stop.fill" : "car.fill")
                    .font(.subheadline.weight(.semibold))
            }
            .buttonStyle(.borderedProminent)
            .tint(trip.isActive ? .red : .accentColor)
            .disabled(trip.location.auth == .denied)
            .accessibilityIdentifier("tripButton")
            .accessibilityHint(trip.isActive ? "Stops speed camera alerts" : "Starts speed camera alerts")
            Button(action: fitAll) {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.subheadline)
            }
            .disabled(visible.isEmpty)
            .accessibilityLabel("Show all visible cameras")
            .accessibilityIdentifier("fitAll")
            Menu {
                Button("All districts") { district = nil }
                ForEach(1...10, id: \.self) { d in
                    Button("District \(d)") { district = d }
                }
            } label: {
                Label(district.map { "District \($0)" } ?? "All",
                      systemImage: "line.3.horizontal.decrease")
                    .font(.subheadline)
            }
            .accessibilityHint("Filters cameras by council district")
            .accessibilityIdentifier("districtMenu")
        }
        .padding(12)
        .background(.regularMaterial, in: .rect(cornerRadius: 12))
        .padding(.horizontal)
    }

    private var legend: some View {
        HStack(spacing: 14) {
            Label { Text("Speed zone") } icon: {
                Capsule().fill(.blue.opacity(0.75)).frame(width: 18, height: 5)
            }
            Label { Text("Camera") } icon: {
                Image(systemName: "camera.fill").foregroundStyle(.red)
            }
            Spacer()
            Text("City of San José DOT · \(store.dataVersion ?? "")")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .font(.caption)
        .padding(12)
        .background(.regularMaterial, in: .rect(cornerRadius: 12))
        .padding(.horizontal)
    }

    // MARK: - Selection and framing

    private var selectedCamera: Binding<Camera?> {
        Binding(get: { selectedID.flatMap(store.camera(id:)) },
                set: { selectedID = $0?.id })
    }

    /// Frames every visible zone with a 15% margin.
    private func fitAll() { fitAll(animated: true) }

    private func fitAll(animated: Bool) {
        guard let first = visible.first else { return }
        var rect = first.boundingRect
        for cam in visible.dropFirst() { rect = rect.union(cam.boundingRect) }
        // Extra vertical margin so pins clear the header and legend bars.
        let target = MapCameraPosition.rect(rect.insetBy(dx: -rect.width * 0.15, dy: -rect.height * 0.25))
        guard animated else { position = target; return }
        // Panning doesn't update `position`, so re-assigning the same rect is a
        // no-op. Reset first, then animate to the target on the next run loop.
        position = .automatic
        DispatchQueue.main.async {
            withAnimation { position = target }
        }
    }
}

#if DEBUG
#Preview("Map, sample data") {
    MapScreen(store: CameraStore(cameras: Camera.samples))
}

#Preview("Map, empty") {
    MapScreen(store: CameraStore(cameras: []))
}
#endif
