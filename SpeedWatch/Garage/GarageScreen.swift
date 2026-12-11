import SwiftUI

/// Garage tab: your cars, local to the phone. Build sheets and road scoring
/// against the car come in phase 8a; this carries the existing vehicles over.
struct GarageScreen: View {
    var history: HistoryStore = .shared
    var fuel: FuelStore = .shared
    @State private var showCoach = false
    @State private var showApex = false
    @State private var router = AppRouter.shared

    var body: some View {
        NavigationStack {
            List {
                GarageSection(history: history)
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
                Section {
                    NavigationLink { ApexScreen() } label: { ApexCard() }
                        .accessibilityIdentifier("garageApex")
                    NavigationLink { CornerCoachIntro() } label: { CoachGarageCard() }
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
            .navigationDestination(isPresented: $showCoach) { CornerCoachIntro() }
            .navigationDestination(isPresented: $showApex) { ApexScreen() }
            #if DEBUG
            .onAppear {
                if UserDefaults.standard.bool(forKey: "SWCoach") { showCoach = true }
                if UserDefaults.standard.bool(forKey: "SWApex") { showApex = true }
            }
            #endif
        }
    }
}

/// The list of vehicles with add/edit (moved here from the old Drives tab).
struct GarageSection: View {
    let history: HistoryStore

    var body: some View {
        Section {
            ForEach(history.vehicles) { v in
                NavigationLink { VehicleEditor(history: history, vehicle: v) } label: {
                    HStack {
                        Image(systemName: v.kind.icon).foregroundStyle(VehicleColor.color(v.colorName))
                            .frame(width: 28)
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
