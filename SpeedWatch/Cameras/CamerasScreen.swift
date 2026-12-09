import MapKit
import SwiftUI

/// The original camera home screen, kept intact for people who installed
/// SpeedWatch for cameras: map with district filter and fit-all, a list,
/// and the same detail sheet. Reached from the Drive map's layer sheet and from You.
struct CamerasScreen: View {
    var store: CameraStore = .shared
    /// Shows a Done button (when presented full screen from the map).
    var onClose: (() -> Void)?

    enum Mode: String, CaseIterable, Identifiable { case map = "Map", list = "List"; var id: Self { self } }
    @State private var mode: Mode = .map
    @State private var district: Int?
    @State private var selectedID: String?
    @State private var position: MapCameraPosition = .automatic

    private var visible: [Camera] {
        district.map { d in store.cameras.filter { $0.district == d } } ?? store.cameras
    }

    var body: some View {
        Group {
            switch mode {
            case .map: mapView
            case .list: listView
            }
        }
        .appBackground()
        .navigationTitle("Cameras")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("View", selection: $mode) {
                    ForEach(Mode.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .frame(width: 160)
            }
            if let onClose {
                ToolbarItem(placement: .topBarLeading) {
                    Button(action: onClose) { Image(systemName: "xmark") }
                        .accessibilityLabel("Close cameras")
                        .accessibilityIdentifier("closeCameras")
                }
            }
        }
        .sheet(item: selectedCamera) { CameraDetailSheet(camera: $0) }
        .onChange(of: district) { fitAll() }
        .onAppear { fitAll(animated: false) }
        #if DEBUG
        .task { applyDebugLaunchArguments() }
        #endif
    }

    // MARK: Map

    private var mapView: some View {
        Map(position: $position, selection: $selectedID) {
            UserAnnotation()
            CameraLayer(cameras: visible)
        }
        .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll))
        .mapControls { MapUserLocationButton(); MapCompass(); MapScaleView() }
        .overlay {
            if visible.isEmpty {
                ContentUnavailableView("No cameras in this district", systemImage: "camera.metering.unknown")
                    .background(.regularMaterial, in: .rect(cornerRadius: 16))
                    .padding(40)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .safeAreaInset(edge: .top) { header }
        .safeAreaInset(edge: .bottom) { legend }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text(visible.count == 1 ? "1 speed camera" : "\(visible.count) speed cameras")
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .accessibilityIdentifier("cameraCount")
            Spacer()
            Button(action: fitAll) {
                Image(systemName: "arrow.up.left.and.arrow.down.right").font(.subheadline)
                    .frame(minWidth: 36, minHeight: 36)
            }
            .disabled(visible.isEmpty)
            .accessibilityLabel("Show all visible cameras")
            .accessibilityIdentifier("fitAll")
            districtMenu
        }
        .padding(12)
        .dashPanel(radius: 12)
        .padding(.horizontal)
    }

    private var districtMenu: some View {
        Menu {
            Button("All districts") { district = nil }
            ForEach(1...10, id: \.self) { d in
                Button("District \(d)") { district = d }
            }
        } label: {
            Label(district.map { "District \($0)" } ?? "All", systemImage: "line.3.horizontal.decrease")
                .font(.subheadline)
        }
        .accessibilityHint("Filters cameras by council district")
        .accessibilityIdentifier("districtMenu")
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
        .dashPanel(radius: 12)
        .padding(.horizontal)
    }

    // MARK: List

    private var listView: some View {
        List {
            Section { districtMenu } footer: {
                Text("Ticketed at 11 mph over the posted limit. Data: City of San José DOT.")
            }
            ForEach(visible.map(\.district).uniqued().sorted(), id: \.self) { d in
                Section("District \(d)") {
                    ForEach(visible.filter { $0.district == d }) { cam in
                        Button { selectedID = cam.id } label: {
                            HStack {
                                Image(systemName: "camera.fill")
                                    .foregroundStyle(cam.isActive ? .red : .gray)
                                    .frame(width: 26)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(cam.street).foregroundStyle(.primary)
                                    Text("\(cam.validZones.count) direction\(cam.validZones.count == 1 ? "" : "s")")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(cam.speedLimitMph.map { "\($0)" } ?? "--")
                                    .font(Theme.instrument(17))
                                    .foregroundStyle(cam.speedLimitMph == nil ? .secondary : .primary)
                                    .accessibilityLabel(cam.speedLimitMph.map { "limit \($0) miles per hour" } ?? "limit unknown")
                            }
                        }
                        .accessibilityIdentifier("cameraRow")
                    }
                }
            }
        }
    }

    // MARK: Selection and framing

    private var selectedCamera: Binding<Camera?> {
        Binding(get: { selectedID.flatMap(store.camera(id:)) }, set: { selectedID = $0?.id })
    }

    private func fitAll() { fitAll(animated: true) }

    private func fitAll(animated: Bool) {
        guard let target = CameraLayer.frame(visible) else { return }
        guard animated else { position = target; return }
        // Panning doesn't update `position`, so reset first, then animate on the next run loop.
        position = .automatic
        DispatchQueue.main.async { withAnimation { position = target } }
    }

    #if DEBUG
    /// CI hooks: `-SWDistrict N` filters, `-SWSelect first|limited|<id>` opens a sheet.
    private func applyDebugLaunchArguments() {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: "SWDistrict") != nil { district = defaults.integer(forKey: "SWDistrict") }
        if let sel = defaults.string(forKey: "SWSelect") {
            switch sel {
            case "first": selectedID = visible.first?.id
            case "limited": selectedID = visible.first(where: { $0.speedLimitMph != nil })?.id
            default: selectedID = sel
            }
        }
    }
    #endif
}

extension Sequence where Element: Hashable {
    func uniqued() -> [Element] { var seen = Set<Element>(); return filter { seen.insert($0).inserted } }
}

#if DEBUG
#Preview("Cameras") {
    NavigationStack { CamerasScreen(store: CameraStore(cameras: Camera.samples)) }
}
#endif
