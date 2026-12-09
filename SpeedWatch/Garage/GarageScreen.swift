import SwiftUI

/// Garage tab: your cars, local to the phone. Build sheets and road scoring
/// against the car come in phase 8a; this carries the existing vehicles over.
struct GarageScreen: View {
    var history: HistoryStore = .shared

    var body: some View {
        NavigationStack {
            List {
                GarageSection(history: history)
                Section {
                    Label("Build sheets, photos and roads scored against your car are on the way.", systemImage: "wrench.and.screwdriver")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .appBackground()
            .navigationTitle("Garage")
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
