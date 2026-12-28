import CoreLocation
import MapKit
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
        /// One object for the map to keep, instead of a new one at every redraw.
        let line: MKPolyline

        init(id: Int, level: Int, coords: [CLLocationCoordinate2D]) {
            self.id = id; self.level = level; self.coords = coords
            line = MKPolyline(coordinates: coords, count: coords.count)
        }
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

    /// Points closer than this to the last one kept add nothing you can see.
    static let minStepM = 12.0
    /// A road already drawn by another drive is skipped once it's shared for longer than this
    /// (shorter: only a crossing, so the line stays whole).
    static let sharedM = 200.0

    /// Every road once, however often it was driven: its color shows the count.
    /// Drawing each drive on top of the others filled the phone's graphics
    /// memory until iOS closed the app (2026-12-28).
    static func build(_ trips: [TripRecord], maxRuns: Int = 1000) -> Result {
        let c = counts(trips)
        let peak = c.values.max() ?? 0
        var runs: [Run] = []
        var owner: [Cell: Int] = [:]          // which drive drew here (about 40 m squares)
        func add(_ coords: [CLLocationCoordinate2D], _ level: Int) {
            if coords.count >= 2 { runs.append(Run(id: runs.count, level: level, coords: coords)) }
        }
        for (n, t) in trips.enumerated() {
            for stretch in newRoads(t.path, drive: n, owner: &owner) {
                var current: [CLLocationCoordinate2D] = []
                var currentLevel = -1
                for p in stretch {
                    let lv = level(count: c[cell(p.latitude, p.longitude)] ?? 1, peak: peak)
                    if lv != currentLevel, !current.isEmpty {
                        current.append(p)                   // overlap one point so lines join up
                        add(current, currentLevel)
                        current = []
                    }
                    current.append(p)
                    currentLevel = lv
                }
                add(current, currentLevel)
            }
        }
        // Draw cool first so hot roads sit on top; cap for huge histories.
        runs.sort { $0.level < $1.level }
        if runs.count > maxRuns { runs = Array(runs.suffix(maxRuns)) }
        crashCount("heatmap \(runs.count) lines \(runs.reduce(0) { $0 + $1.coords.count }) points, \(trips.count) drives")
        return Result(runs: runs, peak: peak)
    }

    /// The parts of a drive on roads no earlier drive has drawn, thinned.
    private static func newRoads(_ path: [[Double]], drive: Int, owner: inout [Cell: Int]) -> [[CLLocationCoordinate2D]] {
        func square(_ p: CLLocationCoordinate2D) -> Cell {
            Cell(x: Int((p.longitude / 0.0004).rounded(.down)), y: Int((p.latitude / 0.0004).rounded(.down)))
        }
        func metres(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
            let dy = (b.latitude - a.latitude) * 111_320
            let dx = (b.longitude - a.longitude) * 111_320 * cos(a.latitude * .pi / 180)
            return (dx * dx + dy * dy).squareRoot()
        }
        var out: [[CLLocationCoordinate2D]] = []
        var current: [CLLocationCoordinate2D] = []
        var shared: [CLLocationCoordinate2D] = []       // on another drive's road, not decided yet
        var sharedLength = 0.0
        var last: CLLocationCoordinate2D?
        for raw in path where raw.count >= 2 {
            let p = CLLocationCoordinate2D(latitude: raw[0], longitude: raw[1])
            let step = last.map { metres($0, p) } ?? .infinity
            guard step >= minStepM else { continue }
            let s = square(p)
            if let o = owner[s], o != drive {
                sharedLength += last == nil ? 0 : step
                shared.append(p)
            } else {
                if sharedLength > sharedM {
                    if let first = shared.first, !current.isEmpty { current.append(first); out.append(current) }
                    current = shared.suffix(1)          // starts where it leaves the other road
                } else {
                    current += shared
                }
                shared = []; sharedLength = 0
                current.append(p)
                for x in -1...1 { for y in -1...1 where owner[Cell(x: s.x + x, y: s.y + y)] == nil { owner[Cell(x: s.x + x, y: s.y + y)] = drive } }
            }
            last = p
        }
        if let first = shared.first, !current.isEmpty { current.append(first) }
        if current.count >= 2 { out.append(current) }
        return out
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
