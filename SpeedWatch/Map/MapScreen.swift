import SwiftUI
import MapKit

/// Base map look, remembered between launches.
enum BaseMap: String, CaseIterable, Identifiable {
    case standard, satellite, hybrid
    var id: Self { self }
    var title: String {
        switch self { case .standard: "Map"; case .satellite: "Satellite"; case .hybrid: "Hybrid" }
    }
    var icon: String {
        switch self { case .standard: "map"; case .satellite: "globe.americas"; case .hybrid: "square.2.layers.3d" }
    }
    /// POIs stay suppressed so the camera pins own the screen.
    var style: MapStyle {
        switch self {
        case .standard: .standard(elevation: .flat, pointsOfInterest: .excludingAll)
        case .satellite: .imagery(elevation: .flat)
        case .hybrid: .hybrid(elevation: .flat, pointsOfInterest: .excludingAll)
        }
    }
}

struct MapScreen: View {
    @AppStorage("baseMap") private var baseMap: BaseMap = .standard
    @State private var store: CameraStore
    @State private var trip: TripSession
    @State private var nav: NavigationModel
    @State private var showHistory = false
    @State private var flyover: FlyoverPlayer?
    @State private var mapRegion: MKCoordinateRegion?
    @State private var showLookAround = false
    @State private var lookAroundScene: MKLookAroundScene?
    @AppStorage("showSchools") private var showSchools = true
    @AppStorage("showHeatmap") private var showHeatmap = false
    private let extras = ExtrasStore.shared
    @State private var position: MapCameraPosition = .region(
        MKCoordinateRegion(center: .init(latitude: 37.3382, longitude: -121.8863),
                           span: .init(latitudeDelta: 0.22, longitudeDelta: 0.22)))
    @State private var selectedID: String?
    @State private var district: Int?          // nil == all

    init(store: CameraStore = .shared) {
        _store = State(initialValue: store)
        if store === CameraStore.shared {
            _trip = State(initialValue: AppModel.shared.trip)
            _nav = State(initialValue: AppModel.shared.nav)
        } else {                                  // previews
            let trip = TripSession(store: store)
            _trip = State(initialValue: trip)
            _nav = State(initialValue: NavigationModel(trip: trip))
        }
    }

    @MapContentBuilder
    private var overlays: some MapContent {
        ForEach(visible) { cam in
                zones(for: cam)
                marker(for: cam)
            }
            ForEach(extras.redLights) { c in
                Annotation(c.name, coordinate: c.coordinate, anchor: .center) {
                    Image(systemName: "light.beacon.max.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(.orange))
                        .overlay(Circle().stroke(.white, lineWidth: 1.5))
                        .accessibilityLabel("Red-light camera, \(c.name)")
                }
                .annotationTitles(.hidden)
            }
            if showSchools {      // only once zoomed in (schoolsInView is empty at city scale)
                ForEach(schoolsInView) { s in
                    Annotation(s.name, coordinate: s.coordinate, anchor: .center) {
                        Image(systemName: "figure.and.child.holdinghands")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.black)
                            .frame(width: 18, height: 18)
                            .background(Circle().fill(.yellow))
                            .accessibilityLabel("School zone, \(s.name)")
                    }
                    .annotationTitles(.hidden)
                }
            }
    }

    /// Schools inside the current view (with margin), so only a few dozen views exist at once.
    private var schoolsInView: [School] {
        guard let r = mapRegion, r.span.latitudeDelta < 0.08 else { return [] }
        let dLat = r.span.latitudeDelta * 0.75, dLng = r.span.longitudeDelta * 0.75
        return extras.schools.filter {
            abs($0.lat - r.center.latitude) < dLat && abs($0.lng - r.center.longitude) < dLng
        }
    }

    private var defaultKind: VehicleKind {
        trip.isActive ? trip.kind : (trip.history.vehicle(id: trip.history.defaultVehicleID)?.kind ?? .car)
    }

    private var isGuiding: Bool { nav.phase == .navigating || nav.phase == .arrived }

    private var visible: [Camera] {
        district.map { d in store.cameras.filter { $0.district == d } } ?? store.cameras
    }

    var body: some View {
        Map(position: $position, selection: $selectedID) {
            if showHeatmap && flyover == nil { DriveHeatmapContent(trips: trip.history.trips) }
            UserAnnotation()
            routeContent
            // During a preview drive only the route is drawn: fewer views per frame.
            if flyover == nil { overlays }
        }
        .onMapCameraChange(frequency: .onEnd) { ctx in
            guard flyover == nil else { return }
            mapRegion = ctx.region
        }
        .mapStyle(flyover != nil ? .hybrid(elevation: .realistic, pointsOfInterest: .excludingAll) : baseMap.style)
        .mapControls {
            MapUserLocationButton()
            MapCompass()
            MapScaleView()
        }
        .overlay {
            if visible.isEmpty && flyover == nil {
                ContentUnavailableView("No cameras in this district", systemImage: "camera.metering.unknown")
                    .background(.regularMaterial, in: .rect(cornerRadius: 16))
                    .padding(40)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .safeAreaInset(edge: .top) {
            VStack(spacing: 8) {
                if flyover != nil {
                    EmptyView()
                } else if nav.phase == .navigating {
                    NavigationBanner(nav: nav)
                } else if !isGuiding {
                    header
                }
                if trip.isActive || trip.location.auth == .denied {
                    TripBanner(trip: trip)
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if let flyover {
                VStack(spacing: 0) {
                    if flyover.mode == .driver { DriverDashOverlay(mph: flyover.displayMph) }
                    FlyoverControls(player: flyover, onLookAround: openLookAround, onClose: closeFlyover)
                }
            } else {
                bottomBar
            }
        }
        .toolbar(isGuiding || flyover != nil ? .hidden : .visible, for: .tabBar)
        .onChange(of: flyover?.along) { _, _ in
            guard let cam = flyover?.camera else { return }
            position = .camera(cam)          // set every frame; no animation to restart
        }
        .lookAroundViewer(isPresented: $showLookAround, initialScene: lookAroundScene)
        .sheet(isPresented: Binding(get: { nav.phase == .searching },
                                    set: { if !$0 && nav.phase == .searching { nav.cancel() } })) {
            DestinationSearchSheet(nav: nav)
                .presentationDetents([.large])
        }
        .onChange(of: nav.phase) { _, phase in
            switch phase {
            case .preview: fitRoute()
            case .navigating:
                withAnimation { position = .userLocation(followsHeading: true, fallback: .automatic) }
            case .idle: fitAll()
            #if DEBUG
            case .arrived where UserDefaults.standard.bool(forKey: "SWStopOnArrive"): trip.stop()
            #endif
            default: break
            }
        }
        .onChange(of: nav.selectedRoute) { fitRoute() }
        .sheet(item: selectedCamera) { CameraDetailSheet(camera: $0) }
        .sheet(isPresented: $showHistory) { HistoryScreen(history: trip.history) }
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
        if defaults.bool(forKey: "SWShowHistory") { showHistory = true }
        if let dest = defaults.string(forKey: "SWFlyoverTo") {
            Task {
                await nav.debugPlan(to: dest)
                startFlyover()
                if defaults.string(forKey: "SWFlyoverMode") == "driver" { flyover?.setMode(.driver) }
                print("SpeedWatch FLYOVER started \(flyover.map { Int($0.path.total) } ?? -1) m"); fflush(stdout)
            }
        }
        if let dest = defaults.string(forKey: "SWNavigateTo") {
            Task { await nav.debugNavigate(to: dest) }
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

    /// Planned route(s): alternates in grey underneath, the chosen one in blue.
    @MapContentBuilder
    private var routeContent: some MapContent {
        if nav.phase == .preview || nav.phase == .navigating {
            ForEach(Array(nav.routes.enumerated()), id: \.offset) { i, r in
                if i != nav.selectedRoute && nav.phase == .preview {
                    MapPolyline(r)
                        .stroke(Color.gray.opacity(0.7), style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round))
                }
            }
            if let r = nav.route {
                MapPolyline(r)
                    .stroke(NavColor.route, style: StrokeStyle(lineWidth: 9, lineCap: .round, lineJoin: .round))
            }
        }
        if let d = nav.destination, nav.phase != .idle, nav.phase != .searching {
            Marker(item: d)
                .tint(.red)
        }
    }

    @ViewBuilder
    private var bottomBar: some View {
        switch nav.phase {
        case .idle, .searching:
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    Button { nav.beginSearch() } label: {
                        Label("Where to?", systemImage: "magnifyingglass")
                            .font(.headline)
                            .foregroundStyle(.primary)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .padding(.horizontal, 14)
                            .background(.regularMaterial, in: Capsule())
                    }
                    .accessibilityIdentifier("whereTo")
                    Button { showHistory = true } label: {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.headline)
                            .frame(width: 44, height: 44)
                            .background(.regularMaterial, in: Circle())
                    }
                    .accessibilityLabel("Drive history")
                    .accessibilityIdentifier("historyButton")
                }
                .padding(.horizontal)
                legend
            }
        case .preview:
            RoutePreviewCard(nav: nav, onPreviewDrive: startFlyover)
        case .navigating:
            NavigationBottomBar(nav: nav)
        case .arrived:
            ArrivedCard(nav: nav)
        }
    }

    private func startFlyover() {
        guard let route = nav.route else { return }
        let player = FlyoverPlayer.make(route: route, destinationName: nav.destination?.name ?? "destination")
        position = .camera(player.camera)
        flyover = player
        player.play()
    }

    private func closeFlyover() {
        flyover?.pause()
        flyover = nil
        fitRoute()
    }

    private func openLookAround() {
        guard let player = flyover else { return }
        player.pause()
        let c = player.coordinate
        Task {
            lookAroundScene = try? await MKLookAroundSceneRequest(coordinate: c).scene
            if lookAroundScene != nil { showLookAround = true }
        }
    }

    private func fitRoute() {
        guard flyover == nil, let r = nav.route else { return }   // never fight the preview camera
        let rect = r.polyline.boundingMapRect
        withAnimation {
            position = .rect(rect.insetBy(dx: -rect.width * 0.2, dy: -rect.height * 0.35))
        }
    }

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
                      systemImage: trip.isActive ? "stop.fill" : defaultKind.icon)
                    .font(.subheadline.weight(.semibold))
            }
            .buttonStyle(.borderedProminent)
            .tint(trip.isActive ? .red : .accentColor)
            .disabled(trip.location.auth == .denied)
            .accessibilityIdentifier("tripButton")
            .contextMenu {
                if !trip.history.vehicles.isEmpty && !trip.isActive {
                    Picker("Vehicle", selection: Binding(get: { trip.history.defaultVehicleID },
                                                         set: { trip.history.setDefaultVehicle($0) })) {
                        ForEach(trip.history.vehicles) { v in
                            Label(v.title, systemImage: v.kind.icon).tag(Optional(v.id))
                        }
                    }
                }
            }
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
            Menu {
                Picker("Map style", selection: $baseMap) {
                    ForEach(BaseMap.allCases) { m in
                        Label(m.title, systemImage: m.icon).tag(m)
                    }
                }
                Toggle(isOn: $showHeatmap) { Label("Heatmap of my drives", systemImage: "flame") }
                if !extras.schools.isEmpty {
                    Toggle(isOn: $showSchools) { Label("School zones", systemImage: "figure.and.child.holdinghands") }
                }
            } label: {
                Image(systemName: baseMap.icon)
                    .font(.body)
                    .frame(minWidth: 44, minHeight: 32)
            }
            .accessibilityLabel("Map style, \(baseMap.title)")
            .accessibilityHint("Switch between map, satellite and hybrid")
            .accessibilityIdentifier("mapStyleMenu")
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
