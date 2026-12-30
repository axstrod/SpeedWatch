import Foundation

/// Picks the closest good road for the widget. No network and no full road
/// lines: widget.roads.json has both ends of each Bay Area road
/// (tools/build_widget_roads.py).
struct WidgetRoad: Codable, Equatable {
    var id: String
    var name: String
    var kind: String
    var miles: Double
    /// Shown without Premium (the free five per mood).
    var free: Bool
    var ends: [[Double]]
}

struct NearestRoad: Equatable {
    var road: WidgetRoad
    /// Straight-line miles to the closer end.
    var away: Double
    /// "SW": which way that end is.
    var direction: String

    /// Farther than this isn't "nearby" (the list covers the Bay Area only).
    static let maxMiles = 60.0

    var awayText: String { away < 10 ? String(format: "%.1f mi", away) : "\(Int(away.rounded())) mi" }

    static func load(_ bundle: Bundle = .main) -> [WidgetRoad] {
        guard let url = bundle.url(forResource: "widget.roads", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([WidgetRoad].self, from: data)) ?? []
    }

    static func pick(_ roads: [WidgetRoad], lat: Double, lng: Double, premium: Bool) -> NearestRoad? {
        var best: NearestRoad?
        for r in roads where premium || r.free {
            for e in r.ends where e.count == 2 {
                let north = (e[0] - lat) * 69.055
                let east = (e[1] - lng) * 69.172 * cos(lat * .pi / 180)
                let d = (north * north + east * east).squareRoot()
                guard d <= maxMiles, d < best?.away ?? .infinity else { continue }
                best = NearestRoad(road: r, away: d, direction: compass(atan2(east, north) * 180 / .pi))
            }
        }
        return best
    }

    static func compass(_ degrees: Double) -> String {
        let names = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
        let d = (degrees.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
        return names[Int((d / 45).rounded()) % 8]
    }
}
