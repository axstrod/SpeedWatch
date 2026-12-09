import Foundation

/// Both difficulty axes plus clearance and a clean-run score.
struct RoadScores: Hashable {
    var technical: Int            // 1–5
    var punishment: Int           // 1–5
    var clearance: Level
    var cleanRun: Int             // 0–100, higher = better odds of a clean run
    /// false while the road has no geometry yet and seed estimates are used.
    var derived: Bool
}

/// Ordinal for words in the seed ("low", "medium", "high", "very high").
enum Level: Int, Comparable, Hashable, CaseIterable {
    case none = 0, low, medium, high, veryHigh
    init(_ text: String) {
        let t = text.lowercased()
        if t.hasPrefix("very high") { self = .veryHigh }
        else if t.hasPrefix("high") { self = .high }
        else if t.hasPrefix("medium") || t.hasPrefix("patchy") { self = .medium }
        else if t.hasPrefix("low") { self = .low }
        else { self = .none }
    }
    var title: String { ["None", "Low", "Medium", "High", "Very high"][rawValue] }
    static func < (a: Level, b: Level) -> Bool { a.rawValue < b.rawValue }
}

/// All scoring formulas live here so they can be tuned in one place.
enum RoadScoring {

    static func scores(seed: RoadSeed, metrics: RoadMetrics?) -> RoadScores {
        let tech = metrics.map { technical(metrics: $0, seed: seed) } ?? seed.difficultyTechnical
        return RoadScores(technical: tech,
                          punishment: punishment(seed: seed),
                          clearance: Level(seed.clearanceRisk),
                          cleanRun: cleanRun(seed: seed),
                          derived: metrics != nil)
    }

    /// Technical difficulty from corner density and tightness, nudged by
    /// lane width and sightline hazards.
    static func technical(metrics m: RoadMetrics, seed: RoadSeed) -> Int {
        var s: Double
        switch m.cornersPerMile {
        case ..<4: s = 1
        case ..<7: s = 2
        case ..<10: s = 3
        case ..<14: s = 4
        default: s = 5
        }
        if m.tightShare > 0.25 { s += 1 } else if m.tightShare > 0.12 { s += 0.5 }
        let h = seed.hazards.joined(separator: " ").lowercased()
        if h.contains("one lane") || h.contains("single lane") || h.contains("narrow") { s += 0.5 }
        if h.contains("blind") || h.contains("decreasing radius") { s += 0.5 }
        return clamp(Int(s.rounded()))
    }

    /// How hard the road is on the car: surface, clearance, steepness, remoteness.
    static func punishment(seed: RoadSeed) -> Int {
        let surf = seed.surface.lowercased()
        let haz = seed.hazards.joined(separator: " ").lowercased()
        var s = 1.0
        if surf.contains("rough") || haz.contains("rough") { s += 2 }
        if surf.contains("broken") { s += 1.5 }
        if surf.contains("patched") { s += 0.75 }
        if surf.contains("narrow") { s += 0.5 }
        if surf.contains("damp") || haz.contains("wet") { s += 0.5 }
        if surf.contains("leaf") || haz.contains("gravel") { s += 0.25 }
        if haz.contains("steep") { s += 0.5 }
        if surf.contains("remote") || haz.contains("remote") { s += 0.5 }
        switch Level(seed.clearanceRisk) {
        case .veryHigh: s += 1.5
        case .high: s += 1
        case .medium: s += 0.5
        default: break
        }
        return clamp(Int(s.rounded()))
    }

    /// 0–100 blend of traffic, enforcement and conditions. Seeds are priors;
    /// the rolling 30-day report score replaces enforcement in phase 6.
    static func cleanRun(seed: RoadSeed) -> Int {
        let cyclists = Double(Level(seed.cyclistDensity).rawValue)       // 0…4
        let enforcement = Double(Level(seed.enforcement).rawValue)
        let fog = Double(Level(seed.fog).rawValue)
        let haz = seed.hazards.joined(separator: " ").lowercased()
        var traffic = 1.0
        if haz.contains("traffic") || haz.contains("commuters") { traffic += 1.5 }
        if haz.contains("driveways") || haz.contains("residential") { traffic += 1 }
        if haz.contains("campus") || haz.contains("park traffic") { traffic += 0.5 }
        let wet = haz.contains("wet") ? 1.0 : 0
        let score = 100 - cyclists * 8 - enforcement * 7 - fog * 4 - traffic * 5 - wet * 6
        return max(0, min(100, Int(score.rounded())))
    }

    private static func clamp(_ v: Int) -> Int { max(1, min(5, v)) }

    // MARK: Best time to go

    /// 0 = Sunday … 6 = Saturday, hour 0…23 → expected cyclist pressure 0…1.
    /// Cyclists are weighted heavily: weekend mornings on 9, Skyline, Page Mill,
    /// Tunitas and Old La Honda are the strongest local signal (brief, part 2).
    static func cyclistPressure(seed: RoadSeed, weekday: Int, hour: Int) -> Double {
        let level = Double(Level(seed.cyclistDensity).rawValue) / 4
        let weekend = weekday == 0 || weekday == 6
        let shape: Double
        switch (weekend, hour) {
        case (true, 7..<12): shape = 1.0
        case (true, 12..<16): shape = 0.6
        case (true, 6..<7), (true, 16..<18): shape = 0.35
        case (false, 6..<9): shape = 0.45
        case (false, 16..<19): shape = 0.4
        case (false, 9..<16): shape = 0.2
        default: shape = 0.03
        }
        let morningBoost = seed.cyclistDensity.lowercased().contains("weekend am") && weekend && hour < 12 ? 1.2 : 1
        return min(1, level * shape * morningBoost)
    }

    /// Score for a weekday/hour (higher is better): cyclists dominate, then
    /// traffic, fog in the morning, darkness.
    static func slotScore(seed: RoadSeed, weekday: Int, hour: Int) -> Double {
        var s = 1.0
        s -= cyclistPressure(seed: seed, weekday: weekday, hour: hour) * 0.7
        let fog = Double(Level(seed.fog).rawValue) / 4
        if (5..<11).contains(hour) { s -= fog * 0.25 }
        let haz = seed.hazards.joined(separator: " ").lowercased()
        let weekdayCommute = !(weekday == 0 || weekday == 6) && ((7..<9).contains(hour) || (16..<19).contains(hour))
        if weekdayCommute && (haz.contains("traffic") || haz.contains("commuters")) { s -= 0.2 }
        if hour < 6 || hour >= 20 { s -= 0.25 }    // dark: deer, no sightlines
        return s
    }

    /// The three best windows, as text: "Tue–Thu 1–3 PM".
    static func bestTimes(seed: RoadSeed) -> [String] {
        // Two-hour blocks, weekdays grouped since they score alike.
        struct Slot { var label: String; var score: Double }
        var slots: [Slot] = []
        for start in stride(from: 6, to: 20, by: 2) {
            let wk = (1...5).map { d in (0..<2).map { slotScore(seed: seed, weekday: d, hour: start + $0) }.reduce(0, +) / 2 }
            slots.append(Slot(label: "Weekdays \(hourText(start))–\(hourText(start + 2))", score: wk.reduce(0, +) / 5))
            for (d, name) in [(6, "Sat"), (0, "Sun")] {
                let v = (0..<2).map { slotScore(seed: seed, weekday: d, hour: start + $0) }.reduce(0, +) / 2
                slots.append(Slot(label: "\(name) \(hourText(start))–\(hourText(start + 2))", score: v))
            }
        }
        return slots.sorted { $0.score > $1.score }.prefix(3).map(\.label)
    }

    /// The worst window, to say plainly when not to go.
    static func worstTime(seed: RoadSeed) -> String {
        var worst = (label: "", score: Double.infinity)
        for d in 0...6 {
            for h in stride(from: 6, to: 20, by: 2) {
                let v = (slotScore(seed: seed, weekday: d, hour: h) + slotScore(seed: seed, weekday: d, hour: h + 1)) / 2
                if v < worst.score {
                    let day = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"][d]
                    worst = ("\((d == 0 || d == 6) ? day : "Weekdays") \(hourText(h))–\(hourText(h + 2))", v)
                }
            }
        }
        return worst.label
    }

    static func hourText(_ h: Int) -> String {
        let h12 = h % 12 == 0 ? 12 : h % 12
        return "\(h12) \(h < 12 || h == 24 ? "AM" : "PM")"
    }
}
