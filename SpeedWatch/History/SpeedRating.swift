import SwiftUI

/// A speed rating for each drive: a tire-style letter for the top speed
/// (B through Y, 186 mph) plus how brisk it was from 0 to 100, with a word for it. It describes the drive (average moving speed and a GPS-checked
/// top speed); it isn't a target and never goes on a leaderboard. Over-limit
/// camera alerts are shown next to it.
struct SpeedRating: Equatable {
    let score: Int
    let label: String
    let averageMph: Double
    let topMph: Double
    /// Tire-style speed letter for the drive's top speed: the lowest tire
    /// speed rating that covers it, all the way up to Y (186 mph).
    let letter: String

    /// Tire speed-rating scale (letter, mph), lowest first.
    static let tireScale: [(String, Int)] = [
        ("B", 31), ("C", 37), ("D", 40), ("E", 43), ("F", 50), ("G", 56), ("J", 62), ("K", 68),
        ("L", 75), ("M", 81), ("N", 87), ("P", 93), ("Q", 99), ("R", 106), ("S", 112), ("T", 118),
        ("U", 124), ("H", 130), ("V", 149), ("W", 168), ("Y", 186),
    ]

    static func letter(topMph: Double) -> String {
        guard topMph > 0 else { return "–" }
        return tireScale.first { Double($0.1) >= topMph.rounded() }?.0 ?? "(Y)"
    }

    static func letterMph(_ l: String) -> Int? { tireScale.first { $0.0 == l }?.1 }

    static func of(_ t: TripRecord) -> SpeedRating? {
        let moving = t.movingSeconds ?? t.duration
        guard t.miles >= 0.1, moving > 30 else { return nil }
        let avg = t.miles / (moving / 3600)
        return make(averageMph: avg, topMph: t.maxSpeedMph)
    }

    static func make(averageMph avg: Double, topMph top: Double) -> SpeedRating {
        // Average moving speed carries most of it (60 mph average maxes that part);
        // top speed fills the rest on the tire scale, up to Y (186 mph).
        let raw = min(avg / 60, 1) * 60 + min(top / 186, 1) * 40
        let score = Int(max(0, min(100, raw)).rounded())
        return SpeedRating(score: score, label: label(score), averageMph: avg, topMph: top, letter: letter(topMph: top))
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

/// Small pill for trip rows: "V · 62".
struct SpeedRatingPill: View {
    let rating: SpeedRating
    var body: some View {
        Text("\(rating.letter) · \(rating.score)")
            .font(.caption2.weight(.bold)).monospacedDigit()
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(rating.color.opacity(0.22), in: Capsule())
            .foregroundStyle(rating.color)
            .accessibilityLabel("Speed rating \(rating.letter), score \(rating.score), \(rating.label)")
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
                            Text(r.letter).font(.system(.title, design: .rounded).weight(.heavy))
                            Text("\(r.score) \(r.label)").font(.caption.weight(.semibold)).foregroundStyle(r.color).monospacedDigit()
                        }
                    }
                    .frame(width: 92, height: 92)
                    VStack(alignment: .leading, spacing: 4) {
                        LabeledContent("Average moving", value: String(format: "%.0f mph", r.averageMph))
                        LabeledContent("Top speed (GPS-checked)", value: String(format: "%.0f mph", r.topMph))
                        LabeledContent("Tire speed letter", value: r.letter + (SpeedRating.letterMph(r.letter).map { " (up to \($0) mph)" } ?? " (over 186 mph)"))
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
