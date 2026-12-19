import SwiftUI

@main
struct SpeedWatchApp: App {
    @Environment(\.scenePhase) private var phase

    init() {
        let store = CameraStore.shared
        print("SpeedWatch: CameraStore loaded \(store.cameras.count) cameras")
        fflush(stdout)   // stdout is block-buffered when redirected (CI reads it from a file)
        WatchBridge.shared.activate()
        _ = AppModel.shared   // starts drive auto-detection on background relaunches too
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                // Email sign-in links come back as speedwatch://auth-callback#access_token=…
                .onOpenURL { url in Task { await Supabase.shared.handleAuthCallback(url) } }
        }
        .onChange(of: phase) { _, p in
            if p == .active { Task { await RoadWatch.shared.check() } }
            if p == .background, !RoadWatch.shared.roads.isEmpty { RoadWatch.schedule() }
        }
        // Watched roads: closures and chain controls, checked in the background.
        .backgroundTask(.appRefresh(RoadWatch.taskID)) {
            RoadWatch.schedule()
            await RoadWatch.shared.check()
        }
    }
}
