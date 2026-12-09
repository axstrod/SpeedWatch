import SwiftUI

/// Meets tab. Live status (On, Dead, Moved, Cancelled) comes from geofenced
/// check-ins, which need the backend that lands before phase 4. Until then
/// this lists the seeded meet spots read-only, so the tab is never a dead end.
struct MeetsScreen: View {
    private let meets: [(name: String, place: String, when: String, note: String)] = [
        ("Santana Row", "San José", "Sat mornings", "The big urban meet. Gets moved and shut down, so status matters most here."),
        ("Eastridge Lot", "San José", "Fri/Sat nights", "Backup when Santana is dead. Sideshow risk Saturday nights."),
        ("Alice's Restaurant", "Skyline at 84", "Sun mornings", "Historic bike and car meet. Private lot, buy something."),
    ]

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(meets, id: \.name) { m in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(m.name).font(.headline)
                                Spacer()
                                Text("STATUS --")
                                    .font(Theme.instrument(12))
                                    .foregroundStyle(.secondary)
                            }
                            Text("\(m.place) · \(m.when)").font(.subheadline).foregroundStyle(Theme.accent)
                            Text(m.note).font(.footnote).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                        .accessibilityElement(children: .combine)
                    }
                } footer: {
                    Text("Live status from check-ins is coming: On, Dead, Moved or Cancelled, with when and how far away it was last confirmed.")
                }
                Section("Etiquette") {
                    Label("Roll in quiet, leave quiet. No burnouts, no revving.", systemImage: "speaker.slash")
                    Label("Park, don't block. Respect the lot.", systemImage: "parkingsign")
                    Label("If security says go, everyone goes.", systemImage: "hand.raised")
                }
                .font(.subheadline)
            }
            .appBackground()
            .navigationTitle("Meets")
        }
    }
}
