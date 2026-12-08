import SwiftUI

@main
struct SpeedWatchApp: App {
    init() {
        let store = CameraStore.shared
        print("SpeedWatch: CameraStore loaded \(store.cameras.count) cameras")
        fflush(stdout)   // stdout is block-buffered when redirected (CI reads it from a file)
    }

    var body: some Scene {
        WindowGroup {
            MapScreen()
        }
    }
}
