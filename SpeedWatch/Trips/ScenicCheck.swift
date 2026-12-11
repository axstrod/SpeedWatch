#if DEBUG
import MapKit

/// CI-only (`-SWScenicCheck YES`): routes each statewide road start → end with
/// Apple Maps and prints its length and main road names, so approximate
/// endpoints that route the wrong way get caught.
@MainActor
enum ScenicCheck {
    static func run() async {
        for r in ScenicCatalog.all {
            let req = MKDirections.Request()
            req.source = MKMapItem(placemark: MKPlacemark(coordinate: r.start.coordinate))
            req.destination = MKMapItem(placemark: MKPlacemark(coordinate: r.end.coordinate))
            req.transportType = .automobile
            var line = "SpeedWatch SCENIC \(r.id) expected=\(Int(r.miles))"
            for attempt in 0..<3 {
                do {
                    guard let route = try await MKDirections(request: req).calculate().routes.first else { line += " NOROUTE"; break }
                    var byName: [String: Double] = [:]
                    for s in route.steps {
                        let n = s.instructions.isEmpty ? "-" : s.instructions
                        byName[n, default: 0] += s.distance / 1609.344
                    }
                    let top = byName.sorted { $0.value > $1.value }.prefix(3).map { "\($0.key) [\(String(format: "%.0f", $0.value))]" }
                    line += String(format: " apple=%.1f ratio=%.2f", route.distance / 1609.344, route.distance / 1609.344 / r.miles)
                    line += " steps=" + top.joined(separator: " | ")
                    break
                } catch {
                    if attempt == 2 { line += " ERROR \(error.localizedDescription)" }
                    try? await Task.sleep(nanoseconds: UInt64(attempt + 1) * 3_000_000_000)
                }
            }
            print(line); fflush(stdout)
            try? await Task.sleep(nanoseconds: 1_200_000_000)
        }
        print("SpeedWatch SCENIC DONE"); fflush(stdout)
    }
}
#endif
