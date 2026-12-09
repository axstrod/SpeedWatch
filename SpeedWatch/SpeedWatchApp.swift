import SwiftUI

@main
struct SpeedWatchApp: App {
    init() {
        let store = CameraStore.shared
        print("SpeedWatch: CameraStore loaded \(store.cameras.count) cameras")
        fflush(stdout)   // stdout is block-buffered when redirected (CI reads it from a file)
        _ = AppModel.shared   // starts drive auto-detection on background relaunches too
    }

    var body: some Scene {
        WindowGroup {
            TabView {
                MapScreen()
                    .tabItem { Label("Map", systemImage: "map") }
                DrivesScreen()
                    .tabItem { Label("Drives", systemImage: "road.lanes") }
            }
        }
    }
}
