import SwiftUI

/// Top banner during a trip: current speed and the limit of the nearest zone.
struct TripBanner: View {
    let trip: TripSession
    /// Second row with distance, moving and stopped time, and altitude. Tap the banner to hide or show it.
    @AppStorage("tripClusterStats") private var showStats = true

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
                    VoiceButton()
                }
                .contentShape(Rectangle())
                .onTapGesture { showStats.toggle() }
                .accessibilityAction(named: Text(showStats ? "Hide trip stats" : "Show trip stats")) { showStats.toggle() }
                if showStats {
                    TripClusterStats(miles: trip.tripMiles, moving: trip.movingSeconds,
                                     stopped: trip.stoppedSeconds, altitudeFt: trip.altitudeFt)
                }
                if ConvoySession.shared.convoy != nil { ConvoyStrip(gaps: ConvoySession.shared.gaps) }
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

/// The trip cluster's second row: distance, time moving, time stopped, altitude.
struct TripClusterStats: View {
    let miles: Double
    let moving: Double
    let stopped: Double
    let altitudeFt: Double?

    var body: some View {
        HStack(spacing: 0) {
            cell(String(format: miles < 10 ? "%.1f" : "%.0f", miles), "mi")
            cell(Self.clock(moving), "moving")
            cell(Self.clock(stopped), "stopped")
            cell(altitudeFt.map { "\(Int($0.rounded()))" } ?? "--", "ft alt")
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("tripClusterStats")
    }

    private func cell(_ value: String, _ label: String) -> some View {
        VStack(spacing: 0) {
            Text(value).font(.system(.headline, design: .rounded)).monospacedDigit()
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    /// 0:42 under an hour, 1:05:12 over.
    static func clock(_ s: Double) -> String {
        let t = Int(max(0, s))
        return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60)
                         : String(format: "%d:%02d", t / 60, t % 60)
    }
}
