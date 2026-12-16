import SwiftUI

@main
struct SpeedWatchApp: App {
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
    }
}
