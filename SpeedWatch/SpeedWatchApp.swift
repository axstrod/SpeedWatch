import SwiftUI

@main
struct SpeedWatchApp: App {
    @UIApplicationDelegateAdaptor(SceneRoles.self) private var sceneRoles
    @Environment(\.scenePhase) private var phase

    init() {
        #if CRASH_REPORT
        CrashRecorder.shared.start()
        CrashRecorder.shared.crashOnPurpose()
        #endif
        let store = CameraStore.shared
        print("SpeedWatch: CameraStore loaded \(store.cameras.count) cameras")
        fflush(stdout)   // stdout is block-buffered when redirected (CI reads it from a file)
        WatchBridge.shared.activate()
        NotificationRouter.shared.install()   // "Still in traffic?" buttons
        PremiumStore.shared.start()
        _ = AppModel.shared   // starts drive auto-detection on background relaunches too
        #if DEBUG
        DriveNotifier.debugSavedDrive()
        RecapReminder.debugNotify()
        #endif
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .crashReportPrompt()
                // Email sign-in links come back as speedwatch://auth-callback#access_token=…
                // Convoy invites: https://curvecrew.com/join#CODE or speedwatch://join#CODE.
                .onOpenURL { url in
                    if let code = ConvoyLink.code(from: url) {
                        DriveSummaryPresenter.shared.openConvoy(code)
                    } else {
                        Task { await Supabase.shared.handleAuthCallback(url) }
                    }
                }
        }
        .onChange(of: phase) { _, p in
            if p == .active {
                Task { await PremiumStore.shared.refresh() }
                Task { await RoadWatch.shared.check() }
                AppModel.shared.autoDrive.appBecameActive()
                RecapReminder.refresh(trips: AppModel.shared.trip.history.trips, driving: AppModel.shared.trip.isActive)
                // iOS doesn't let a drive that started in the background put its card up; do it now.
                if AppModel.shared.trip.isActive { DriveLiveActivity.shared.start(title: DriveLiveActivity.shared.title) }
                Task { await CrewDrives.shared.poll(); await PeopleStore.shared.poll() }
            }
            if p == .background, !RoadWatch.shared.roads.isEmpty || CrewDrives.shared.friendAlerts || PeopleStore.shared.friends.contains(where: { $0.state == .friends }) { RoadWatch.schedule() }
        }
        // Watched roads: closures and chain controls, checked in the background.
        .backgroundTask(.appRefresh(RoadWatch.taskID)) {
            RoadWatch.schedule()
            await RoadWatch.shared.check()
            await CrewDrives.shared.poll()   // "<handle> started driving" while the app is closed
            await PeopleStore.shared.poll()  // new messages and friend requests
        }
    }
}
