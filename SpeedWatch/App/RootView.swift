import MapKit
import StoreKit
import SwiftUI

/// Five tabs: Social (photo feed and meets), Twisties (roads and runs), Drive, Bike (California trails), Garage.
/// You (profile and settings) opens from the person button in Garage.
/// Opens on Drive so the first thing on a cold start is a usable map.
struct RootView: View {
    typealias Tab = AppRouter.Tab
    @State private var router = AppRouter.shared
    @State private var showCameras = false
    @AppStorage("displayMode") private var displayMode: DisplayMode = .dark
    @State private var look = Appearance.shared
    @AppStorage(MyScenes.onboardedKey) private var onboarded = false
    @State private var showWelcome = false
    @State private var autoRecordIssues: AutoRecordReadiness?
    @State private var crash = CrashDetector.shared
    @State private var night = NightDrive.shared
    @State private var age = AgeCheck.shared
    @Environment(\.scenePhase) private var phase
    @Environment(\.requestReview) private var requestReview
    @State private var showSplash = SplashView.wanted
    #if DEBUG
    @State private var showConvoyDemo = false
    #endif

    var body: some View {
        let _ = crashCount("root")
        TabView(selection: $router.tab) {
            Group {
                if age.isUnder13 { NavigationStack { UnderThirteenNotice().navigationTitle("Social") } } else { SocialScreen() }
            }
                .tabItem { Label("Social", systemImage: "person.3") }
                .badge(PeopleStore.shared.badge)
                .tag(Tab.meets)
            RoadsScreen()
                .tabItem { Label(SectionName.navLabel, systemImage: SectionName.icon) }
                .tag(Tab.roads)
            MapScreen()
                .tabItem { Label("Drive", systemImage: "steeringwheel") }
                .tag(Tab.drive)
            BikeScreen()
                .tabItem { Label("Bike", systemImage: "bicycle") }
                .tag(Tab.bike)
            GarageScreen()
                .tabItem { Label("Garage", systemImage: "car.side") }
                .tag(Tab.garage)
        }
        .onChange(of: router.tab) { _, t in
            #if CRASH_REPORT
            CrashRecorder.shared.note("tab \(t)")
            #endif
            // You lives behind Garage's person button now.
            if t == .you { router.tab = .garage; router.showYou = true }
        }
        .tint(look.accent)
        .fontDesign(look.font.design)
        .fontWeight(look.weight.fontWeight)
        .dynamicTypeSize(look.typeSize)
        .preferredColorScheme(night.isActive ? .dark : look.scheme(for: displayMode))
        // Night drive: everything multiplied toward red, plus a dim.
        .colorMultiply(night.isActive ? night.multiply : .white)
        .overlay {
            if night.isActive {
                Color.black.opacity(0.3).ignoresSafeArea().allowsHitTesting(false)
            } else if displayMode.dimming > 0 {
                Color.black.opacity(displayMode.dimming).ignoresSafeArea().allowsHitTesting(false)
            }
        }
        .overlay {
            if showSplash {
                SplashView {
                    withAnimation(.easeInOut(duration: 0.35)) { showSplash = false }
                    showWelcome = RootView.wantsWelcome(onboarded: onboarded)
                }
                    .transition(.opacity)
                    .zIndex(10)
            }
        }
        .sheet(isPresented: $showWelcome) { WelcomeSheet() }
        // Apple's age range: on launch, once nothing else is on screen, never during a drive.
        .task(id: phase == .active && !showSplash && !showWelcome && !DriveSummaryPresenter.shared.isBusy) {
            guard phase == .active, !showSplash, !showWelcome, !DriveSummaryPresenter.shared.isBusy else { return }
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, !AppModel.shared.trip.isActive, AppModel.shared.nav.phase != .navigating else { return }
            await age.requestFromApple()
        }
        #if DEBUG
        .task {
            guard UserDefaults.standard.bool(forKey: "SWAgeQuestion") else { return }
            // Permission prompts at launch make the app inactive, and ask() doesn't show then.
            repeat { try? await Task.sleep(for: .seconds(3)) } while UIApplication.shared.applicationState != .active
            _ = await age.ask()
        }
        #endif
        .modifier(DriveSummaryHost(splash: showSplash || showWelcome))   // tapped "Drive saved" notification or convoy link
        // Auto-record can't work (Location not Always, Motion off...): say so, at most once a day.
        .task {
            try? await Task.sleep(for: .seconds(4))
            let r = await AutoRecordReadiness.current()
            guard !r.ready, !showWelcome, !showSplash, AutoRecordReadiness.shouldNag() else { return }
            UserDefaults.standard.set(Date(), forKey: AutoRecordReadiness.nagKey)
            autoRecordIssues = r
        }
        .sheet(item: $autoRecordIssues) { r in
            NavigationStack {
                List {
                    Section {
                        AutoRecordProblemsView(readiness: r)
                    } header: {
                        Text("Drives won't record on their own yet")
                    } footer: {
                        Text("You can change how drives record in Garage › Drives.")
                    }
                }
                .navigationTitle("Auto-record")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { autoRecordIssues = nil } } }
            }
            .presentationDetents([.medium, .large])
        }
        .background { CarScreenRegistration(enabled: CarScreen.shared.enabled).frame(width: 0, height: 0) }
        .fullScreenCover(isPresented: $crash.isAlerting) { CrashAlertView() }
        .onChange(of: onboarded) { _, done in if done { showWelcome = false } }
        .onAppear {
            showWelcome = !showSplash && RootView.wantsWelcome(onboarded: onboarded)
            ReviewPrompt.noteLaunch()
        }
        // Rating ask: only right after a drive ends, and only after real use (see ReviewPrompt).
        .onChange(of: AppModel.shared.trip.isActive) { _, active in
            guard !active else { return }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(4))
                let nav = AppModel.shared.nav.phase
                let busy = AppModel.shared.trip.isActive || nav == .navigating || showWelcome || crash.isAlerting
                    || DriveSummaryPresenter.shared.isShowing
                if ReviewPrompt.takeTurn(savedDrives: AppModel.shared.trip.history.trips.count, busy: busy) {
                    requestReview()
                }
            }
        }
        .fullScreenCover(isPresented: $showCameras) {
            NavigationStack { CamerasScreen(onClose: { showCameras = false }) }
        }
        // John only: is anything waiting for his review?
        .task { await ReviewStore.shared.check() }
        // Club friends who started driving (while the app is open).
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                await CrewDrives.shared.poll()
                await PeopleStore.shared.poll()
            }
        }
        #if DEBUG
        .fullScreenCover(isPresented: $showConvoyDemo) { ConvoyMapView { showConvoyDemo = false } }
        .task { applyDebugLaunchArguments() }
        #endif
    }

    /// Welcome on first launch. CI launches (any -SW argument) skip it unless
    /// they ask for it with -SWWelcome YES.
    static func wantsWelcome(onboarded: Bool) -> Bool {
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-SWWelcome") { return true }
        if args.contains(where: { $0.hasPrefix("-SW") }) || args.contains("-UITest") { return false }
        return !onboarded
    }

    #if DEBUG
    /// CI hooks: `-SWCameras YES` (or any camera hook) opens the Cameras screen,
    /// `-SWTab meets|roads|drive|garage|you` picks a tab.
    private func applyDebugLaunchArguments() {
        let d = UserDefaults.standard
        switch d.string(forKey: "SWTab") {
        case "meets", "feed", "roadfeed": router.tab = .meets
        case "roads": router.tab = .roads
        case "garage": router.tab = .garage
        case "you": router.tab = .garage; router.showYou = true
        case "bike": router.tab = .bike
        default: break
        }
        if d.bool(forKey: "SWConvoyDemo") {
            ConvoySession.shared.demo()
            // NO leaves the map closed, to see the line on the Drive map.
            if d.object(forKey: "SWConvoyMap") == nil { showConvoyDemo = true } else { AppModel.shared.trip.start() }
        }
        if d.bool(forKey: "SWCrashDemo") { CrashDetector.shared.trigger(test: true) }
        if d.bool(forKey: "SWScenicCheck") {
            Task { await ScenicCheck.run() }
        }
        if d.bool(forKey: "SWSurvey") {
            Task { await RoadSurvey.run() }
        }
        if d.bool(forKey: "SWRoadDump") {
            Task {
                await RoadStore.shared.deriveMissing(force: true)
                RoadStore.shared.dumpGeometry()
                print("SpeedWatch ROADS DONE"); fflush(stdout)
            }
        }
        if d.bool(forKey: "SWCameras") || d.object(forKey: "SWDistrict") != nil || d.string(forKey: "SWSelect") != nil {
            showCameras = true
        }
    }
    #endif
}

/// Cross-tab navigation ("Route to the start" on a road jumps to Drive).
@MainActor
@Observable
final class AppRouter {
    static let shared = AppRouter()
    enum Tab: Hashable { case meets, roads, drive, bike, garage, you }
    var tab: Tab = .drive
    /// You (profile and settings) is a sheet over Garage.
    var showYou = false
    /// Set by Siri / Shortcuts: open Bay Area roads (mood already saved).
    var openBayArea = false
    /// Set by Siri / Shortcuts: open the live meet map.
    var openMeetsMap = false

    /// Plans a route to a point (a drive's start or a pull-off) on the Drive map.
    func drive(to c: CLLocationCoordinate2D, name: String) {
        let item = MKMapItem(placemark: MKPlacemark(coordinate: c))
        item.name = name
        tab = .drive
        Task { await AppModel.shared.nav.plan(to: item) }
    }

    /// Plans a route to the start of a road and shows it on the Drive map.
    func drive(to road: Road) {
        guard let s = road.start else { return }
        let item = MKMapItem(placemark: MKPlacemark(coordinate: s))
        item.name = "\(road.name) start"
        tab = .drive
        Task { await AppModel.shared.nav.plan(to: item) }
    }
}
