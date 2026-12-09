import SwiftUI

/// Five tabs: Meets, [SECTION] (roads and runs), Drive, Garage, You.
/// Opens on Drive so the first thing on a cold start is a usable map.
struct RootView: View {
    enum Tab: Hashable { case meets, roads, drive, garage, you }
    @State private var tab: Tab = .drive
    @State private var showCameras = false
    @AppStorage("displayMode") private var displayMode: DisplayMode = .dark

    var body: some View {
        TabView(selection: $tab) {
            MeetsScreen()
                .tabItem { Label("Meets", systemImage: "person.3") }
                .tag(Tab.meets)
            RoadsScreen()
                .tabItem { Label(SectionName.navLabel, systemImage: SectionName.icon) }
                .tag(Tab.roads)
            MapScreen()
                .tabItem { Label("Drive", systemImage: "steeringwheel") }
                .tag(Tab.drive)
            GarageScreen()
                .tabItem { Label("Garage", systemImage: "car.side") }
                .tag(Tab.garage)
            YouScreen()
                .tabItem { Label("You", systemImage: "person.crop.circle") }
                .tag(Tab.you)
        }
        .tint(Theme.accent)
        .preferredColorScheme(displayMode.scheme)
        .overlay {
            if displayMode.dimming > 0 {
                Color.black.opacity(displayMode.dimming).ignoresSafeArea().allowsHitTesting(false)
            }
        }
        .fullScreenCover(isPresented: $showCameras) {
            NavigationStack { CamerasScreen(onClose: { showCameras = false }) }
        }
        #if DEBUG
        .task { applyDebugLaunchArguments() }
        #endif
    }

    #if DEBUG
    /// CI hooks: `-SWCameras YES` (or any camera hook) opens the Cameras screen,
    /// `-SWTab meets|roads|drive|garage|you` picks a tab.
    private func applyDebugLaunchArguments() {
        let d = UserDefaults.standard
        switch d.string(forKey: "SWTab") {
        case "meets": tab = .meets
        case "roads": tab = .roads
        case "garage": tab = .garage
        case "you": tab = .you
        default: break
        }
        if d.bool(forKey: "SWCameras") || d.object(forKey: "SWDistrict") != nil || d.string(forKey: "SWSelect") != nil {
            showCameras = true
        }
    }
    #endif
}
