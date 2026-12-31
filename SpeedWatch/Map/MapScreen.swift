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
    /// Place names only once zoomed in, so the camera pins own the city view.
    /// Satellite is plain imagery: Apple draws no labels on it at all.
    func style(placeNames: Bool) -> MapStyle {
        let places: PointOfInterestCategories = placeNames ? .all : .excludingAll
        return switch self {
        case .standard: .standard(elevation: .flat, pointsOfInterest: places)
        case .satellite: .imagery(elevation: .flat)
        case .hybrid: .hybrid(elevation: .flat, pointsOfInterest: places)
        }
    }
}

/// The Drive tab's map: "Where to?" and bookmarks on top, controls at the
/// bottom, speed cameras as a toggleable layer.
struct MapScreen: View {
    @AppStorage("baseMap") private var baseMap: BaseMap = .standard
    @State private var store: CameraStore
    @State private var trip: TripSession
    @State private var nav: NavigationModel
    @State private var bookmarks: BookmarkStore
    @State private var showHistory = false
    @State private var showLayers = false
    @State private var showCameras = false
    @State private var showBackroads = false
    @State private var flyover: FlyoverPlayer?
    @State private var droppedPin: CLLocationCoordinate2D?
    @State private var mapRegion: MKCoordinateRegion?
    @State private var showLookAround = false
    @State private var lookAroundScene: MKLookAroundScene?
    @State private var naming: Bookmark?
    @State private var bookmarkName = ""
    @AppStorage("showSchools") private var showSchools = true
    @AppStorage("showHeatmap") private var showHeatmap = false
    @AppStorage("layerCameras") private var showCameraLayer = true
    @AppStorage("layerRedLights") private var showRedLights = true
    @State private var signs = TrafficSignLayer()
    @AppStorage("layerTolls") private var showTolls = false
    @State private var selectedToll: TollFacility?
    private let extras = ExtrasStore.shared
    @State private var position: MapCameraPosition = .region(
        MKCoordinateRegion(center: .init(latitude: 37.3382, longitude: -121.8863),
                           span: .init(latitudeDelta: 0.22, longitudeDelta: 0.22)))
    @State private var selectedID: String?
    /// The shop, restaurant, park… you tapped on Apple's map.
    @State private var selectedPlace: MapFeature?
    /// Guidance camera follows the arrow, heading-up, until you pan the map.
    @State private var following = true
    @State private var mapHeading: Double = 0

    init(store: CameraStore = .shared) {
        _store = State(initialValue: store)
        if store === CameraStore.shared {
            _trip = State(initialValue: AppModel.shared.trip)
            _nav = State(initialValue: AppModel.shared.nav)
            _bookmarks = State(initialValue: BookmarkStore.shared)
        } else {                                  // previews
            let trip = TripSession(store: store)
            _trip = State(initialValue: trip)
            _nav = State(initialValue: NavigationModel(trip: trip))
            _bookmarks = State(initialValue: BookmarkStore(filename: nil))
        }
    }

    @MapContentBuilder
    private var overlays: some MapContent {
        if showCameraLayer { CameraLayer(cameras: store.cameras, onTap: showCamera) }
        if showRedLights {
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
        if showTolls {
            TollLayer(facilities: TollMap.shared.facilities, showBadges: isGuiding || tollBadgesFit) { t in
                selectedPlace = nil
                selectedToll = t
            }
        }
        TrafficSignPins(pins: signs.pins)
        DriveReportPins(hazards: HazardStore.shared.hazards)
        ForEach(bookmarks.records) { b in
            Annotation(b.name, coordinate: b.coordinate, anchor: .bottom) {
                Image(systemName: b.symbol)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.black)
                    .frame(width: 24, height: 24)
                    .background(Theme.accent, in: Circle())
                    .overlay(Circle().stroke(.black.opacity(0.6), lineWidth: 1))
                    .accessibilityLabel("Bookmark, \(b.name)")
            }
            .annotationTitles(.hidden)
        }
    }

    /// Neighbourhood scale: close enough for school pins and place names.
    private var isZoomedIn: Bool { (mapRegion?.span.latitudeDelta ?? .infinity) < 0.08 }

    /// Wider than about 80 miles the price badges would cover each other; the lines stay.
    private var tollBadgesFit: Bool { (mapRegion?.span.latitudeDelta ?? 0) < 1.2 }

    /// Schools inside the current view (with margin), so only a few dozen views exist at once.
    private var schoolsInView: [School] {
        guard isZoomedIn, let r = mapRegion else { return [] }
        let dLat = r.span.latitudeDelta * 0.75, dLng = r.span.longitudeDelta * 0.75
        return extras.schools.filter {
            abs($0.lat - r.center.latitude) < dLat && abs($0.lng - r.center.longitude) < dLng
        }
    }

    private var defaultKind: VehicleKind {
        trip.isActive ? trip.kind : (trip.history.vehicle(id: trip.history.defaultVehicleID)?.kind ?? .car)
    }

    /// Tabs keep their screens alive, and a map with the heatmap and satellite
    /// pictures needs a lot of memory. So it's only there while Drive is the
    /// open tab; coming back frames it again (see onAppear).
    private var isOnScreen: Bool {
        #if CRASH_REPORT
        if UserDefaults.standard.bool(forKey: "keepMapBehind") { return true }   // to compare in CI
        #endif
        return AppRouter.shared.tab == .drive && !showCameras   // Cameras covers the whole screen
    }

    private var isGuiding: Bool { nav.phase == .navigating || nav.phase == .arrived }

    var body: some View {
        let _ = crashCount("map")
        MapReader { proxy in
        if isOnScreen {
        Map(position: $position, selection: $selectedPlace) {
            if showHeatmap && flyover == nil { DriveHeatmapContent(trips: trip.history.trips) }
            if !(isGuiding && nav.puck != nil) { UserAnnotation() }
            routeContent
            if let pin = droppedPin, nav.phase == .idle || nav.phase == .searching {
                Marker("Dropped pin", systemImage: "mappin", coordinate: pin).tint(.purple)
            }
            // During a preview drive only the route is drawn: fewer views per frame.
            if flyover == nil { overlays }
        }
        .onMapCameraChange(frequency: .onEnd) { ctx in
            guard flyover == nil else { return }
            mapRegion = ctx.region
            mapHeading = ctx.camera.heading
            updateSigns()
        }
        .mapStyle(NightDrive.shared.isActive && baseMap == .standard ? NightDrive.mapStyle : baseMap.style(placeNames: isZoomedIn))
        // Places only, not city names, and never in the middle of a route.
        .mapFeatureSelectionDisabled { nav.phase != .idle || flyover != nil || $0.kind == .territory }
        .mapControls {
            MapUserLocationButton()
            MapCompass()
            MapScaleView()
        }
        // Press and hold anywhere to drop a pin and get routes to it.
        .simultaneousGesture(
            LongPressGesture(minimumDuration: 0.45)
                .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .local))
                .onEnded { value in
                    guard flyover == nil, !isGuiding, case .second(true, let drag?) = value,
                          let c = proxy.convert(drag.location, from: .local) else { return }
                    dropPin(at: c)
                }
        )
        // A preview drive draws in its own lightweight map on top, so the
        // big map underneath (cameras, bookmarks, heatmap) isn't redrawn per frame.
        .overlay {
            if let flyover {
                FlyoverMap(player: flyover, line: flyover.path.coordinates).ignoresSafeArea()
            }
        }
        } else {
            Color.clear
        }
        }
        .safeAreaInset(edge: .top) {
            VStack(spacing: 8) {
                if flyover != nil {
                    EmptyView()
                } else if nav.phase == .navigating {
                    NavigationBanner(nav: nav)
                    GhostPill()
                    CourseRunBanner(nav: nav)
                } else if nav.phase == .arrived {
                    CourseRunBanner(nav: nav)
                } else if nav.phase == .idle || nav.phase == .searching {
                    whereToBar
                    BookmarksBar(bookmarks: bookmarks, onSelect: route(to:), onAdd: bookmarkHere)
                    if showHeatmap && !trip.history.trips.isEmpty {
                        DriveHeatLegend()
                    }
                    TrafficSignHint(status: signs.status, zoomIn: zoomToSigns)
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
                VStack(alignment: .leading, spacing: 10) {
                    if trip.isActive || nav.phase == .navigating {
                        HStack {
                            if nav.phase == .navigating && !following {
                                RecenterButton { recenter() }
                                    .transition(.move(edge: .bottom).combined(with: .opacity))
                            }
                            Spacer()
                            DriveReportButton()
                        }
                        .padding(.horizontal)
                    }
                    if let place = selectedPlace, nav.phase == .idle {
                        PlaceCard(place: place, from: trip.location.fix, isRouting: nav.isRouting,
                                  onDrive: { item in Task { await nav.plan(to: item) } },
                                  onClose: { selectedPlace = nil })
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                    bottomBar
                }
                .animation(.snappy, value: following)
                .animation(.snappy, value: selectedPlace)
            }
        }
        .toolbar(isGuiding || flyover != nil ? .hidden : .visible, for: .tabBar)
        .lookAroundViewer(isPresented: $showLookAround, initialScene: lookAroundScene)
        .sheet(isPresented: Binding(get: { nav.phase == .searching },
                                    set: { if !$0 && nav.phase == .searching { nav.cancel() } })) {
            DestinationSearchSheet(nav: nav)
                .presentationDetents([.large])
        }
        .onChange(of: nav.phase) { _, phase in
            if phase != .idle { selectedPlace = nil }
            switch phase {
            case .preview: fitRoute()
            case .navigating:
                recenter()
            case .idle: fitAll()
            #if DEBUG
            case .arrived where UserDefaults.standard.bool(forKey: "SWStopOnArrive"): trip.stop()
            #endif
            default: break
            }
        }
        .onChange(of: nav.selectedRoute) { fitRoute() }
        .onChange(of: nav.puck) { follow(animated: true); if isGuiding { updateSigns() } }
        .onChange(of: signs.isOn) { updateSigns() }
        .onChange(of: signs.shown) { updateSigns() }
        .onChange(of: position) {
            // A drag, pinch or twist hands the map to you; Re-center takes it back.
            if isGuiding && position.positionedByUser { following = false }
        }
        .sheet(item: selectedCamera) { CameraDetailSheet(camera: $0) }
        .sheet(item: $selectedToll) { TollDetailSheet(facility: $0) }
        .sheet(isPresented: $showHistory) { HistoryScreen(history: trip.history) }
        .sheet(isPresented: $showBackroads) {
            LocalRoadsScreen { c, name in AppRouter.shared.drive(to: c, name: name) }
        }
        #if DEBUG
        .task { if UserDefaults.standard.bool(forKey: "SWBackroads") { showBackroads = true } }
        #endif
        .sheet(isPresented: $showLayers) {
            LayerSheet(baseMap: $baseMap, cameras: $showCameraLayer, redLights: $showRedLights,
                       schools: $showSchools, heatmap: $showHeatmap, tolls: $showTolls, signs: signs,
                       cameraCount: store.cameras.count, hasSchools: !extras.schools.isEmpty,
                       openCameras: { showLayers = false; showCameras = true })
                .presentationDetents([.medium, .large])
        }
        .fullScreenCover(isPresented: $showCameras) {
            NavigationStack { CamerasScreen(store: store, onClose: { showCameras = false }) }
        }
        .alert("Name this bookmark", isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } })) {
            TextField("Name", text: $bookmarkName)
            Button("Save") {
                if var b = naming {
                    b.name = bookmarkName.trimmingCharacters(in: .whitespaces).isEmpty ? "Saved spot" : bookmarkName
                    bookmarks.upsert(b)
                }
                naming = nil
            }
            Button("Cancel", role: .cancel) { naming = nil }
        }
        .task { await HazardStore.shared.load() }
        .onAppear {
            fitAll(animated: false)
            trip.onFirstAppear()
        }
        #if DEBUG
        .task { applyDebugLaunchArguments() }
        #endif
    }

    #if DEBUG
    /// CI hooks: `-SWAutoTrip YES` starts a trip (for the simulated drive), `-SWShowHistory`,
    /// `-SWFlyoverTo lat,lng [-SWFlyoverMode driver]`, `-SWNavigateTo lat,lng`.
    /// `-SWMapAt lat,lng` opens zoomed in there, close enough for place names.
    /// (Camera hooks `-SWDistrict` / `-SWSelect` live on the Cameras screen.)
    private func applyDebugLaunchArguments() {
        let defaults = UserDefaults.standard
        if defaults.bool(forKey: "SWAutoTrip") {
            trip.start()
        }
        if let c = defaults.string(forKey: "SWMapAt").flatMap(CoordinateParser.parse) {
            // `-SWMapTall 2000` shows that many metres from top to bottom instead.
            let tall = defaults.double(forKey: "SWMapTall")
            position = .region(MKCoordinateRegion(center: c, latitudinalMeters: tall > 0 ? tall : 350,
                                                  longitudinalMeters: tall > 0 ? tall * 0.4 : 350))
        }
        if defaults.bool(forKey: "SWShowHistory") { showHistory = true }
        if let dest = defaults.string(forKey: "SWFlyoverTo") {
            Task {
                await nav.debugPlan(to: dest)
                startFlyover()
                if let m = defaults.string(forKey: "SWFlyoverMode").flatMap(FlyoverPlayer.Mode.init(rawValue:)) { flyover?.setMode(m) }
                print("SpeedWatch FLYOVER started \(flyover.map { Int($0.path.total) } ?? -1) m"); fflush(stdout)
            }
        }
        if let dest = defaults.string(forKey: "SWNavigateTo") {
            Task { await nav.debugNavigate(to: dest) }
        }
        if defaults.bool(forKey: "SWSeedBookmarks") && bookmarks.records.isEmpty {
            bookmarks.upsert(Bookmark(name: "Four Corners", lat: 37.2583, lng: -122.1214, symbol: "flag.checkered"))
            bookmarks.upsert(Bookmark(name: "Hicks at Alamitos Rd", lat: 37.1612, lng: -121.8432, symbol: "mountain.2.fill"))
            bookmarks.upsert(Bookmark(name: "Home", lat: 37.3382, lng: -121.8863, symbol: "house.fill"))
        }
    }
    #endif

    // MARK: - Map content

    /// Planned route(s): alternates in grey underneath, the chosen one in blue.
    @MapContentBuilder
    private var routeContent: some MapContent {
        if isGuiding {
            // A custom drive's road after the next pin.
            ForEach(Array(nav.upcomingLines.enumerated()), id: \.offset) { _, line in
                MapPolyline(coordinates: line)
                    .stroke(NavColor.route.opacity(0.45), style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
            }
        }
        if isGuiding && !nav.aheadLine.isEmpty {
            // Covered stretch fades to pale blue; the road ahead stays strong.
            if nav.traveledLine.count >= 2 {
                MapPolyline(coordinates: nav.traveledLine)
                    .stroke(NavColor.traveledCasing, style: StrokeStyle(lineWidth: 11, lineCap: .round, lineJoin: .round))
                MapPolyline(coordinates: nav.traveledLine)
                    .stroke(NavColor.traveled, style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round))
            }
            MapPolyline(coordinates: nav.aheadLine)
                .stroke(NavColor.routeCasing, style: StrokeStyle(lineWidth: 12, lineCap: .round, lineJoin: .round))
            MapPolyline(coordinates: nav.aheadLine)
                .stroke(NavColor.route, style: StrokeStyle(lineWidth: 8, lineCap: .round, lineJoin: .round))
        } else if nav.phase == .preview || nav.phase == .navigating {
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
        if nav.phase == .navigating, GhostSession.shared.isShowing, let g = GhostSession.shared.ghost {
            Annotation("Ghost", coordinate: g) {
                Image(systemName: "car.side.fill")
                    .font(.title3)
                    .foregroundStyle(.cyan)
                    .padding(6)
                    .background(Circle().fill(.cyan.opacity(0.25)))
                    .opacity(0.75)
                    .accessibilityLabel("Ghost of your last drive")
            }
        }
        if let d = nav.destination, nav.phase != .idle, nav.phase != .searching {
            Marker(item: d)
                .tint(.red)
        }
        if isGuiding, let p = nav.puck {
            Annotation("You", coordinate: p.coordinate, anchor: .center) {
                NavPuck(rotation: following ? 0 : p.heading - mapHeading)
            }
            .annotationTitles(.hidden)
        }
    }

    // MARK: - Chrome

    private var whereToBar: some View {
        HStack(spacing: 10) {
            whereToButton
            Button { showBackroads = true } label: {
                Image(systemName: "mountain.2.fill")
                    .font(.title3)
                    .foregroundStyle(Theme.accent)
                    .frame(width: 50, height: 50)
                    .dashPanel(radius: 25)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Backroads")
            .accessibilityHint("Map and rankings of the Milpitas hill roads")
            .accessibilityIdentifier("backroadsButton")
        }
        .padding(.horizontal)
    }

    private var whereToButton: some View {
        Button { nav.beginSearch() } label: {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.accent)
                Text("Where to?").font(.headline).foregroundStyle(.primary)
                Spacer()
            }
            .frame(maxWidth: .infinity, minHeight: 50)
            .padding(.horizontal, 16)
            .dashPanel(radius: 25)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("whereTo")
    }

    @ViewBuilder
    private var bottomBar: some View {
        switch nav.phase {
        case .idle, .searching:
            controlBar
        case .preview:
            RoutePreviewCard(nav: nav, onPreviewDrive: startFlyover,
                             isBookmarked: nav.destination.map { bookmarks.contains($0.placemark.coordinate) } ?? false,
                             onBookmark: bookmarkDestination)
        case .navigating:
            NavigationBottomBar(nav: nav)
        case .arrived:
            ArrivedCard(nav: nav)
        }
    }

    /// What used to be the top bar: layers, camera count, history and a big Start/Stop.
    private var controlBar: some View {
        HStack(spacing: 10) {
            Button { showLayers = true } label: {
                Image(systemName: "square.3.layers.3d")
                    .font(.title3)
                    .frame(width: 50, height: 50)
                    .dashPanel(radius: 25)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Map layers")
            .accessibilityHint("Map style, speed cameras, red-light cameras, schools, traffic signs and heatmap")
            .accessibilityIdentifier("mapStyleMenu")
            Button { showCameras = true } label: {
                VStack(alignment: .leading, spacing: 0) {
                    Text(showCameraLayer ? "\(store.cameras.count)" : "OFF")
                        .font(Theme.instrument(20, weight: .bold))
                        .foregroundStyle(showCameraLayer ? .primary : .secondary)
                    DashLabel("Cameras")
                }
                .frame(minWidth: 64, minHeight: 50, alignment: .leading)
                .padding(.horizontal, 12)
                .dashPanel(radius: 14)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(showCameraLayer ? "\(store.cameras.count) speed cameras" : "Camera layer off")
            .accessibilityHint("Opens the Cameras screen")
            .accessibilityIdentifier("driveCameraCount")
            Button { showHistory = true } label: {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.title3)
                    .frame(width: 50, height: 50)
                    .dashPanel(radius: 25)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Drive history")
            .accessibilityIdentifier("historyButton")
            Spacer(minLength: 0)
            tripButton
        }
        .padding(.horizontal)
        .padding(.bottom, 6)
    }

    private var tripButton: some View {
        Button {
            if trip.isActive { trip.stop() } else { CrashDetector.shared.beforeDrive { trip.start() } }
        } label: {
            Label(trip.isActive ? "Stop" : "Start",
                  systemImage: trip.isActive ? "stop.fill" : defaultKind.icon)
                .font(.headline.width(.condensed))
                .textCase(.uppercase)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, 12)      // wide fonts (serif) would touch the capsule's edge
                .frame(minWidth: 96, minHeight: 50)
                .foregroundStyle(trip.isActive ? .white : .black)
                .background(trip.isActive ? Color.red : Theme.accent, in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(trip.location.auth == .denied)
        .opacity(trip.location.auth == .denied ? 0.4 : 1)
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
        .accessibilityHint(trip.isActive ? "Stops recording and alerts" : "Records the drive with camera alerts")
    }

    // MARK: - Bookmarks

    private func route(to b: Bookmark) {
        let item = MKMapItem(placemark: MKPlacemark(coordinate: b.coordinate))
        item.name = b.name
        Task { await nav.plan(to: item) }
    }

    private func bookmarkHere() {
        guard let c = trip.location.fix?.coordinate ?? mapRegion?.center else { return }
        bookmarkName = ""
        naming = Bookmark(name: "", lat: c.latitude, lng: c.longitude)
    }

    private func bookmarkDestination() {
        guard let d = nav.destination else { return }
        let c = d.placemark.coordinate
        if let existing = bookmarks.records.first(where: { abs($0.lat - c.latitude) < 0.0005 && abs($0.lng - c.longitude) < 0.0005 }) {
            bookmarks.delete(id: existing.id)
        } else {
            bookmarks.upsert(Bookmark(name: d.name ?? "Saved spot", lat: c.latitude, lng: c.longitude))
        }
    }

    // MARK: - Dropped pin

    private func dropPin(at c: CLLocationCoordinate2D) {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        droppedPin = c
        Task {
            await nav.plan(to: c, name: "Dropped pin")
            droppedPin = nil
        }
    }

    // MARK: - Preview drive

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
        guard flyover == nil, nav.phase != .navigating, let r = nav.route else { return }   // never fight the preview camera
        let rect = r.polyline.boundingMapRect
        withAnimation {
            position = .rect(rect.insetBy(dx: -rect.width * 0.2, dy: -rect.height * 0.35))
        }
    }

    // MARK: - Traffic signs

    private func updateSigns() {
        if isGuiding, following, let p = nav.puck {
            signs.update(lat: p.lat, lng: p.lng)
        } else {
            signs.update(region: mapRegion)
        }
    }

    /// Closer in on the middle of the map, until the signs fit.
    private func zoomToSigns() {
        guard let r = mapRegion else { return }
        let span = min(0.02, r.span.latitudeDelta / 2)
        withAnimation {
            position = .region(MKCoordinateRegion(center: r.center, span: .init(latitudeDelta: span, longitudeDelta: span)))
        }
    }

    // MARK: - Guidance camera

    private func recenter() {
        following = true
        if nav.puck == nil {
            withAnimation { position = .userLocation(followsHeading: true, fallback: .automatic) }
        } else {
            follow(animated: true, duration: 0.6)
        }
    }

    /// Heading-up, tilted camera with the arrow in the lower third, so most of
    /// the screen shows the road ahead. Zooms out as speed rises.
    private func follow(animated: Bool, duration: Double = 0.95) {
        guard nav.phase == .navigating, following, flyover == nil, let p = nav.puck else { return }
        let cam = Self.guidanceCamera(for: p, mode: nav.mode)
        if animated {
            withAnimation(.linear(duration: duration)) { position = .camera(cam) }
        } else {
            position = .camera(cam)
        }
    }

    static func guidanceCamera(for p: NavigationModel.Puck, mode: TravelMode) -> MapCamera {
        let tune: (minD: Double, maxD: Double, perMps: Double, pitch: Double)
        switch mode {
        case .car: tune = (480, 1500, 32, 52)      // car and motorcycle
        case .bike: tune = (300, 560, 30, 45)
        case .walk, .transit: tune = (220, 320, 20, 40)
        }
        let (minD, maxD, perMps, pitch) = tune
        let distance = min(maxD, max(minD, minD + (p.speed - 4) * perMps))
        // Aim the camera a little ahead of the arrow along the heading.
        // With the tilt, 0.14 x distance puts the arrow about 70% down the
        // screen: clear of the bottom card, with most of the view ahead.
        let ahead = distance * 0.14
        let h = p.heading * .pi / 180
        let lat = p.lat + ahead * cos(h) / 111_320
        let lng = p.lng + ahead * sin(h) / (111_320 * cos(p.lat * .pi / 180))
        return MapCamera(centerCoordinate: .init(latitude: lat, longitude: lng),
                         distance: distance, heading: p.heading, pitch: pitch)
    }

    // MARK: - Selection and framing

    private func showCamera(_ cam: Camera) {
        selectedPlace = nil
        selectedID = cam.id
    }

    private var selectedCamera: Binding<Camera?> {
        Binding(get: { selectedID.flatMap(store.camera(id:)) },
                set: { selectedID = $0?.id })
    }

    private func fitAll() { fitAll(animated: true) }

    /// Frames all cameras (the city), which is also where most bookmarks sit.
    private func fitAll(animated: Bool) {
        guard let target = CameraLayer.frame(store.cameras) else { return }
        guard animated else { position = target; return }
        position = .automatic
        DispatchQueue.main.async {
            withAnimation { position = target }
        }
    }
}

/// Saved places under "Where to?". Tap to plan a route; hold to remove.
struct BookmarksBar: View {
    let bookmarks: BookmarkStore
    var onSelect: (Bookmark) -> Void
    var onAdd: () -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(bookmarks.records) { b in
                    Button { onSelect(b) } label: {
                        Label(b.name, systemImage: b.symbol)
                            .font(.subheadline.weight(.semibold).width(.condensed))
                            .lineLimit(1)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 36)
                            .dashPanel(radius: 18)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Plans a route here")
                    .contextMenu {
                        Button("Remove bookmark", systemImage: "trash", role: .destructive) { bookmarks.delete(id: b.id) }
                    }
                }
                Button(action: onAdd) {
                    Label(bookmarks.records.isEmpty ? "Bookmark this spot" : "Add", systemImage: "plus")
                        .font(.subheadline.weight(.semibold).width(.condensed))
                        .foregroundStyle(Theme.accent)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 36)
                        .dashPanel(radius: 18)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("addBookmark")
            }
            .padding(.horizontal)
        }
        .accessibilityIdentifier("bookmarksBar")
    }
}

/// Map style and layers. Speed cameras are a layer now, not the whole app.
struct LayerSheet: View {
    @Binding var baseMap: BaseMap
    @Binding var cameras: Bool
    @Binding var redLights: Bool
    @Binding var schools: Bool
    @Binding var heatmap: Bool
    @Binding var tolls: Bool
    @Bindable var signs: TrafficSignLayer
    let cameraCount: Int
    let hasSchools: Bool
    var openCameras: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Map") {
                    Picker("Style", selection: $baseMap) {
                        ForEach(BaseMap.allCases) { m in Label(m.title, systemImage: m.icon).tag(m) }
                    }
                    .pickerStyle(.segmented)
                }
                Section {
                    Toggle(isOn: $cameras) { Label("Speed cameras (\(cameraCount))", systemImage: "camera.fill") }
                        .accessibilityIdentifier("cameraLayerToggle")
                    Toggle(isOn: $redLights) { Label("Red-light cameras", systemImage: "light.beacon.max.fill") }
                    if hasSchools {
                        Toggle(isOn: $schools) { Label("School zones", systemImage: "figure.and.child.holdinghands") }
                    }
                    Toggle(isOn: $tolls) { Label("FasTrak tolls", systemImage: "dollarsign.circle") }
                        .accessibilityIdentifier("tollLayerToggle")
                    Toggle(isOn: $signs.isOn) { Label("Traffic signs and lights", systemImage: "octagon.fill") }
                        .accessibilityIdentifier("signLayerToggle")
                    if signs.isOn {
                        NavigationLink { TrafficSignPicker(layer: signs) } label: {
                            LabeledContent("Choose which signs", value: "\(signs.types.filter(signs.isShown).count) of \(signs.types.count)")
                        }
                        .accessibilityIdentifier("chooseSigns")
                    }
                    Toggle(isOn: $heatmap) { Label("Heatmap of my drives", systemImage: "flame") }
                } header: { Text("Layers") } footer: {
                    Text("\(DriveHeat.note) Camera alerts follow your alert settings, whether or not the layer is showing.")
                }
                Section {
                    Button(action: openCameras) {
                        Label("Open Cameras screen", systemImage: "list.bullet.rectangle")
                    }
                    .accessibilityIdentifier("openCameras")
                } footer: {
                    Text("Every San José speed camera with its limit, fines and directions.")
                }
                Section { CreditBar() }
            }
            .appBackground()
            .navigationTitle("Layers")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

#if DEBUG
#Preview("Drive map, sample data") {
    MapScreen(store: CameraStore(cameras: Camera.samples))
}
#endif
