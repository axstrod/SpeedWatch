import SwiftUI

@main
struct SpeedWatchApp: App {
    init() {
        let store = CameraStore.shared
        print("SpeedWatch: CameraStore loaded \(store.cameras.count) cameras")
    }

    var body: some Scene {
        WindowGroup {
            // Part 1: intentionally empty. The map arrives in Part 2.
            Color(.systemBackground)
                .ignoresSafeArea()
        }
    }
}
