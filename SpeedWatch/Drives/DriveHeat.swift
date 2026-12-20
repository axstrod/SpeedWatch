import CoreLocation
import SwiftUI

/// Builds the drive heatmap: every saved route is cut into short pieces, each
/// piece gets a heat level from how many different drives passed through its
/// ~150 m grid cell, and neighbouring pieces with the same level are joined
/// back into lines so the map draws a few hundred lines, not thousands.
enum DriveHeat {
    static let cellDegrees = 0.0015
    static let levels = 5

    struct Run: Identifiable {
        let id: Int
        let level: Int                       // 0 (once) ... 4 (most driven)
        let coords: [CLLocationCoordinate2D]
    }
    struct Result {
        var runs: [Run]
        /// Drives through the busiest cell.
        var peak: Int
    }

    struct Cell: Hashable { let x: Int; let y: Int }
    static func cell(_ lat: Double, _ lng: Double) -> Cell {
        Cell(x: Int((lng / cellDegrees).rounded(.down)), y: Int((lat / cellDegrees).rounded(.down)))
    }

    /// Distinct drives per cell.
    static func counts(_ trips: [TripRecord]) -> [Cell: Int] {
        var out: [Cell: Int] = [:]
        for t in trips {
            var seen = Set<Cell>()
            for p in t.path where p.count >= 2 { seen.insert(cell(p[0], p[1])) }
            for c in seen { out[c, default: 0] += 1 }
        }
        return out
    }

    /// Heat level for a count: log scale against the peak, so a road driven
    /// 3 times still stands out next to a commute driven 200 times.
    static func level(count: Int, peak: Int) -> Int {
        guard peak > 1, count > 1 else { return 0 }
        let f = log(Double(count)) / log(Double(peak))
        return min(levels - 1, max(1, Int((f * Double(levels - 1)).rounded())))
    }

    static func build(_ trips: [TripRecord], maxRuns: Int = 1500) -> Result {
        let c = counts(trips)
        let peak = c.values.max() ?? 0
        var runs: [Run] = []
        var id = 0
        for t in trips {
            var current: [CLLocationCoordinate2D] = []
            var currentLevel = -1
            for p in t.path where p.count >= 2 {
                let coord = CLLocationCoordinate2D(latitude: p[0], longitude: p[1])
                let lv = level(count: c[cell(p[0], p[1])] ?? 1, peak: peak)
                if lv != currentLevel, !current.isEmpty {
                    current.append(coord)               // overlap one point so lines join up
                    if current.count >= 2 { runs.append(Run(id: id, level: currentLevel, coords: current)); id += 1 }
                    current = [coord]
                } else {
                    current.append(coord)
                }
                currentLevel = lv
            }
            if current.count >= 2 { runs.append(Run(id: id, level: currentLevel, coords: current)); id += 1 }
        }
        // Draw cool first so hot roads sit on top; cap for huge histories.
        runs.sort { $0.level < $1.level }
        if runs.count > maxRuns { runs = Array(runs.suffix(maxRuns)) }
        return Result(runs: runs, peak: peak)
    }

    /// The map redraws often while driving; rebuild only when the drives change.
    nonisolated(unsafe) private static var cache: (key: String, result: Result)?
    static func cached(_ trips: [TripRecord]) -> Result {
        let key = "\(trips.count)-\(trips.first?.id.uuidString ?? "")-\(trips.map(\.updatedAt).max()?.timeIntervalSince1970 ?? 0)"
        if let c = cache, c.key == key { return c.result }
        let r = build(trips)
        cache = (key, r)
        return r
    }

    static func color(_ level: Int) -> Color {
        switch level {
        case 0: Color(red: 0.20, green: 0.55, blue: 1.00)     // blue: driven once
        case 1: Color(red: 0.55, green: 0.30, blue: 0.95)     // violet
        case 2: Color(red: 0.95, green: 0.25, blue: 0.45)     // magenta-red
        case 3: Color(red: 1.00, green: 0.60, blue: 0.10)     // orange
        default: Color(red: 1.00, green: 0.95, blue: 0.75)    // white-hot
        }
    }
}

/// Legend shown on the map while the heatmap is on.
struct DriveHeatLegend: View {
    let peak: Int
    var body: some View {
        HStack(spacing: 6) {
            Text("Once").font(.caption2)
            LinearGradient(colors: (0..<DriveHeat.levels).map(DriveHeat.color), startPoint: .leading, endPoint: .trailing)
                .frame(width: 90, height: 6).clipShape(Capsule())
            Text(peak > 1 ? "\(peak)×" : "Most").font(.caption2)
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(.ultraThinMaterial, in: Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Heatmap legend: blue for roads driven once, white for your most driven, \(peak) drives")
    }
}
