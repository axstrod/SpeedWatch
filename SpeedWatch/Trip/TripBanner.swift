import SwiftUI

/// Top banner during a trip: current speed and the limit of the nearest zone.
struct TripBanner: View {
    let trip: TripSession

    var body: some View {
        VStack(spacing: 8) {
            if trip.location.auth == .denied {
                deniedRow
            } else if trip.isActive {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(trip.speedMph.map { "\(Int($0.rounded()))" } ?? "--")
                            .font(.system(.largeTitle, design: .rounded).weight(.bold))
                            .monospacedDigit()
                        Text("mph").font(.caption).foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(trip.speedMph.map { "Speed \(Int($0.rounded())) miles per hour" } ?? "Speed unknown")
                    Spacer()
                    VStack(alignment: .trailing, spacing: 0) {
                        Text(trip.nearestLimit.map { "Limit \($0)" } ?? "No zone nearby")
                            .font(.headline)
                        if trip.isOver {
                            Text("Over the ticket threshold").font(.caption.weight(.semibold))
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
                if trip.location.auth == .whenInUse {
                    Button("Enable background alerts") { trip.enableBackgroundAlerts() }
                        .font(.subheadline)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityHint("Lets SpeedWatch warn you with the screen off")
                }
                if trip.location.reducedAccuracy {
                    Button("Turn on Precise Location for accurate alerts") { trip.location.requestFullAccuracy() }
                        .font(.subheadline)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(12)
        .foregroundStyle(trip.isOver ? Color.white : Color.primary)
        .background {
            if trip.isOver {
                RoundedRectangle(cornerRadius: 12).fill(Color.red)
            } else {
                RoundedRectangle(cornerRadius: 12).fill(.regularMaterial)
            }
        }
        .padding(.horizontal)
    }

    private var deniedRow: some View {
        HStack {
            Image(systemName: "location.slash")
            Text("Location access is off, so alerts can't work.")
                .font(.subheadline)
            Spacer()
            if let url = URL(string: UIApplication.openSettingsURLString) {
                Link("Settings", destination: url).font(.subheadline.weight(.semibold))
            }
        }
    }
}
