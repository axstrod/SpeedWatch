import SwiftUI

/// Garage tab: your cars, local to the phone. Build sheets and road scoring
/// against the car come in phase 8a; this carries the existing vehicles over.
struct GarageScreen: View {
    var history: HistoryStore = .shared
    var fuel: FuelStore = .shared
    @State private var showCoach = false
    @State private var showApex = false
    @State private var showDebug: String?
    @State private var router = AppRouter.shared

    var body: some View {
        let _ = crashCount("Garage")
        NavigationStack {
            List {
                GarageSection(history: history)
                CarRoadsSection(history: history)
                if !history.vehicles.isEmpty {
                    Section {
                        ForEach(history.vehicles) { v in
                            NavigationLink { FuelLogView(vehicle: v, history: history) } label: {
                                let st = fuel.stats(for: v.id, history: history)
                                HStack {
                                    Label(v.title, systemImage: "fuelpump.fill")
                                    Spacer()
                                    Text(st.avgMPG.map { String(format: "%.1f MPG", $0) } ?? (st.fills == 0 ? "Add a fill-up" : "\(st.fills) fills"))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .accessibilityIdentifier("fuel-\(v.title)")
                        }
                    } header: {
                        Text("Fuel and costs")
                    } footer: {
                        Text(String(format: "$%.0f on fuel this month across your cars.", fuel.monthSpend()))
                    }
                }
                CarCultureSection()
                Section {
                    NavigationLink { DriverBoardScreen(history: history) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "trophy.fill").font(.title2).foregroundStyle(Theme.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Leaderboard").font(.headline)
                                Text("Smoothest drivers this week, most miles, and your top drives.").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .accessibilityIdentifier("garageLeaderboard")
                    NavigationLink { WeeklyRecapScreen(history: history) } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "calendar").font(.title2).foregroundStyle(Theme.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Weekly recap").font(.headline)
                                Text("Your smoothness, best drive, new roads and one thing to work on.").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .accessibilityIdentifier("garageRecap")
                    NavigationLink { ChallengesScreen() } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "rosette").font(.title2).foregroundStyle(Theme.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Badges and season challenges").font(.headline)
                                Text("\(Challenges.Season.current.name): \(Challenges.shared.seasonal.filter(\.earned).count) of \(Challenges.shared.seasonal.count) done")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .accessibilityIdentifier("garageBadges")
                    NavigationLink { ClubsScreen() } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "person.3.sequence.fill").font(.title2).foregroundStyle(Theme.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Clubs and convoy").font(.headline)
                                Text("Private routes for your crew, and live positions on a group drive.").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .accessibilityIdentifier("garageClubs")
                    NavigationLink { PremiumGate(.obd) { OBDScreen() } } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "gauge.with.dots.needle.67percent").font(.title2).foregroundStyle(Theme.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("OBD-II link").font(.headline)
                                Text("RPM, throttle and boost from a Bluetooth adapter, on every run.").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            PremiumCrown()
                        }
                    }
                    .accessibilityIdentifier("garageOBD")
                    NavigationLink { SimScreen() } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "gamecontroller.fill").font(.title2).foregroundStyle(Theme.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Sim drives").font(.headline)
                                Text("Your racing game live on your phone, lap replays and gameplay videos.").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .accessibilityIdentifier("garageSim")
                    NavigationLink { ApexScreen() } label: { ApexCard() }
                        .accessibilityIdentifier("garageApex")
                    NavigationLink { PremiumGate(.coach) { CornerCoachIntro() } } label: { CoachGarageCard() }
                        .accessibilityIdentifier("garageCoach")
                    NavigationLink { OffroadScreen() } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "truck.pickup.side.fill").font(.title2).foregroundStyle(Theme.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Off-road: AIR TIME!").font(.headline)
                                Text("Times your jumps at OHV parks and on private land.").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .accessibilityIdentifier("garageOffroad")
                    NavigationLink { DirtScreen() } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "mountain.2.fill").font(.title2).foregroundStyle(Theme.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Dirt: where to ride").font(.headline)
                                Text("OHV parks, MX tracks and truck areas across California.").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .accessibilityIdentifier("garageDirt")
                }
            }
            .appBackground()
            .navigationTitle("Garage")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { router.showYou = true } label: {
                        Image(systemName: "person.crop.circle").font(.title3)
                    }
                    .accessibilityLabel("You: profile and settings")
                    .accessibilityIdentifier("garageYou")
                }
            }
            .sheet(isPresented: $router.showYou) { YouScreen() }
            .navigationDestination(isPresented: $showCoach) { PremiumGate(.coach) { CornerCoachIntro() } }
            .navigationDestination(isPresented: $showApex) { ApexScreen() }
            .navigationDestination(isPresented: Binding(get: { showDebug != nil }, set: { if !$0 { showDebug = nil } })) {
                switch showDebug {
                case "obd": PremiumGate(.obd) { OBDScreen() }
                #if DEBUG
                case "simreplay": SimDebugReplay()
                #endif
                case "sim": SimScreen()
                case "badges": ChallengesScreen()
                case "leaderboard", "mydrives", "rankcard", "drivedetail", "drivereplay", "replaynight", "replayrain", "replayroute", "topdrives", "drivemoments", "stopsigns", "recap", "recapend": DriverBoardDebug(which: showDebug ?? "")
                case "clubs": ClubsScreen()
                case "crash": CrashSettingsScreen()
                case "sosprompt": CrashDrivePrompt { _, _ in }
                case "story": ScrollView { StoryCard(record: .demo).padding(.top) }
                case "builds": BuildsScreen()
                case "buildsheet": ScrollView { BuildSheetView(sheet: .demo, photo: nil, handle: "k20_dan") }.appBackground()
                case "spotting": SpottingScreen()
                case "studio": PhotoStudioScreen()
                case "parking": ParkingScreen()
                case "model3d": CarModelScreen(vehicleID: UUID(uuidString: "3D3D3D3D-0000-4000-8000-000000000001")!, title: "2023 Honda Civic Type R", search: "Honda Civic")
                case "carroads": CarRoadsScreen(vehicle: .demoTuned, fromEditor: true)
                default: EmptyView()
                }
            }
            #if DEBUG
            .onAppear {
                if UserDefaults.standard.bool(forKey: "SWCoach") { showCoach = true }
                if UserDefaults.standard.bool(forKey: "SWApex") { showApex = true }
                if let g = UserDefaults.standard.string(forKey: "SWGarage") {
                    if g == "obd" { OBDLink.shared.startDemo() }
                    showDebug = g
                }
            }
            #endif
        }
    }
}

/// The list of vehicles with add/edit (moved here from the old Drives tab).
struct GarageSection: View {
    let history: HistoryStore

    var body: some View {
        let _ = crashCount("cars list")
        Section {
            ForEach(history.vehicles) { v in
                NavigationLink { VehicleEditor(history: history, vehicle: v) } label: {
                    HStack {
                        VehicleThumb(vehicle: v)
                        VStack(alignment: .leading) {
                            Text(v.title)
                            Text((v.subtitle.isEmpty || v.name.isEmpty ? "" : v.subtitle + " · ") + String(format: "%.1f mi", history.trips.filter { $0.vehicleID == v.id }.reduce(0) { $0 + $1.miles }))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if history.defaultVehicleID == v.id {
                            Text("Default").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            NavigationLink { VehicleEditor(history: history, vehicle: Vehicle(name: "")) } label: {
                Label("Add a car", systemImage: "plus")
            }
        } header: {
            Text("Cars")
        } footer: {
            Text(history.vehicles.isEmpty
                 ? "Add your car. Drives are recorded against your default car."
                 : "New drives go to your default car. Switch it here, or hold Start on the Drive map.")
        }
    }

}
