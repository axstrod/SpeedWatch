import MapKit
import SwiftUI

/// Five tabs: Meets, Twisties (roads and runs), Drive, Bike (UCSC trails), Garage.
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
    @State private var crash = CrashDetector.shared

    var body: some View {
        TabView(selection: $router.tab) {
            // Marketplace test build: Market takes Meets' place in the tab bar;
            // Meets opens from Garage (and from any link that asks for it).
            MarketScreen()
                .tabItem { Label("Market", systemImage: "storefront") }
                .tag(Tab.market)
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
            // You lives behind Garage's person button now.
            if t == .you { router.tab = .garage; router.showYou = true }
            if t == .meets { router.tab = .garage; router.showMeets = true }
        }
        .sheet(isPresented: $router.showMeets) { MeetsScreen() }
        .tint(look.accent)
        .fontDesign(look.font.design)
        .fontWeight(look.weight.fontWeight)
        .dynamicTypeSize(look.typeSize)
        .preferredColorScheme(look.scheme(for: displayMode))
        .overlay {
            if displayMode.dimming > 0 {
                Color.black.opacity(displayMode.dimming).ignoresSafeArea().allowsHitTesting(false)
            }
        }
        .sheet(isPresented: $showWelcome) { WelcomeSheet() }
        .fullScreenCover(isPresented: $crash.isAlerting) { CrashAlertView() }
        .onChange(of: onboarded) { _, done in if done { showWelcome = false } }
        .onAppear { showWelcome = RootView.wantsWelcome(onboarded: onboarded) }
        .fullScreenCover(isPresented: $showCameras) {
            NavigationStack { CamerasScreen(onClose: { showCameras = false }) }
        }
        #if DEBUG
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
        case "meets": router.tab = .garage; router.showMeets = true
        case "market": router.tab = .market
        case "roads": router.tab = .roads
        case "garage": router.tab = .garage
        case "you": router.tab = .garage; router.showYou = true
        case "bike": router.tab = .bike
        default: break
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
    enum Tab: Hashable { case meets, market, roads, drive, bike, garage, you }
    var tab: Tab = .drive
    /// You (profile and settings) is a sheet over Garage.
    var showYou = false
    /// Meets is a sheet in the marketplace test build.
    var showMeets = false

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
