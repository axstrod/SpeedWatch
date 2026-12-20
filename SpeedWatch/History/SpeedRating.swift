import SwiftUI

/// A speed rating for each drive: how brisk it was, from 0 to 100, with a
/// word for it. It describes the drive (average moving speed and a GPS-checked
/// top speed); it isn't a target and never goes on a leaderboard. Over-limit
/// camera alerts are shown next to it.
struct SpeedRating: Equatable {
    let score: Int
    let label: String
    let averageMph: Double
    let topMph: Double

    static func of(_ t: TripRecord) -> SpeedRating? {
        let moving = t.movingSeconds ?? t.duration
        guard t.miles >= 0.1, moving > 30 else { return nil }
        let avg = t.miles / (moving / 3600)
        return make(averageMph: avg, topMph: t.maxSpeedMph)
    }

    static func make(averageMph avg: Double, topMph top: Double) -> SpeedRating {
        // Average moving speed carries most of it; 60 mph average maxes that part.
        let raw = min(avg / 60, 1) * 70 + min(top / 100, 1) * 30
        let score = Int(max(0, min(100, raw)).rounded())
        return SpeedRating(score: score, label: label(score), averageMph: avg, topMph: top)
    }

    static func label(_ s: Int) -> String {
        switch s {
        case ..<25: "Cruise"
        case ..<45: "Easy"
        case ..<65: "Brisk"
        case ..<80: "Quick"
        default: "Fast"
        }
    }

    var color: Color {
        switch score {
        case ..<25: .teal
        case ..<45: .green
        case ..<65: .yellow
        case ..<80: .orange
        default: .red
        }
    }
}

/// Small pill for trip rows: "62 Brisk".
struct SpeedRatingPill: View {
    let rating: SpeedRating
    var body: some View {
        Text("\(rating.score) \(rating.label)")
            .font(.caption2.weight(.bold)).monospacedDigit()
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(rating.color.opacity(0.22), in: Capsule())
            .foregroundStyle(rating.color)
            .accessibilityLabel("Speed rating \(rating.score), \(rating.label)")
    }
}

/// Trip detail card: the rating gauge, what went into it, and the disclaimer.
struct SpeedRatingCard: View {
    let trip: TripRecord
    var body: some View {
        if let r = SpeedRating.of(trip) {
            Section {
                HStack(spacing: 16) {
                    ZStack {
                        Circle().trim(from: 0, to: 0.75).stroke(Color.secondary.opacity(0.25), style: StrokeStyle(lineWidth: 8, lineCap: .round))
                            .rotationEffect(.degrees(135))
                        Circle().trim(from: 0, to: 0.75 * Double(r.score) / 100)
                            .stroke(r.color, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                            .rotationEffect(.degrees(135))
                        VStack(spacing: 0) {
                            Text("\(r.score)").font(.system(.title, design: .rounded).weight(.bold)).monospacedDigit()
                            Text(r.label).font(.caption.weight(.semibold)).foregroundStyle(r.color)
                        }
                    }
                    .frame(width: 92, height: 92)
                    VStack(alignment: .leading, spacing: 4) {
                        LabeledContent("Average moving", value: String(format: "%.0f mph", r.averageMph))
                        LabeledContent("Top speed (GPS-checked)", value: String(format: "%.0f mph", r.topMph))
                        if let m = trip.movingSeconds, let s = trip.stoppedSeconds {
                            LabeledContent("Moving / stopped", value: "\(TripClusterStats.clock(m)) / \(TripClusterStats.clock(s))")
                        }
                        LabeledContent("Over-limit alerts", value: "\(trip.overLimitAlerts)")
                    }
                    .font(.caption)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("speedRatingCard")
            } header: {
                Text("Speed rating")
            } footer: {
                Text("Describes this drive, not a target or a race. Drive within the limit and the conditions.")
            }
        }
    }
}
