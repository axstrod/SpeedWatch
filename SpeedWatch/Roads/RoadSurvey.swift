#if DEBUG
import CoreLocation
import Foundation
import MapKit

/// CI-only road survey (`-SWSurvey YES`): routes each candidate in
/// roads.survey.json with Apple Maps, keeps only the steps on the named road,
/// measures corners, radius and climb, and prints the results plus the trimmed
/// geometry (base64) so the drive-type catalogue rests on measured data.
@MainActor
enum RoadSurvey {
    struct Candidate: Codable { var id: String; var name: String; var keys: [String]; var pts: [[Double]] }
    struct File: Codable { var roads: [Candidate] }

    static func run() async {
        guard let url = Bundle.main.url(forResource: "roads.survey", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode(File.self, from: data) else {
            print("SpeedWatch SURVEY ERROR no file"); fflush(stdout); return
        }
        var out: [String: RoadGeometry] = [:]
        for c in file.roads {
            do {
                let (coords, matched, total, names) = try await trace(c)
                guard coords.count > 2 else {
                    print("SpeedWatch SURVEY \(c.id) NOMATCH total=\(String(format: "%.1f", total / 1609.344))mi names=\(names)"); fflush(stdout)
                    continue
                }
                let simple = LineSimplifier.simplify(coords, toleranceM: 2)
                var elev: [Double] = []
                let samples = LineSimplifier.sample(simple, count: 100)
                for attempt in 0..<3 where elev.isEmpty {
                    if attempt > 0 { try? await Task.sleep(nanoseconds: UInt64(attempt) * 3_000_000_000) }
                    elev = (try? await RoadStore.elevations(for: samples)) ?? []
                }
                let corners = CornerFinder.corners(in: simple)
                let m = RoadMetrics(coordinates: simple, elevations: elev, corners: corners)
                var grades = [Int](repeating: 0, count: 7)
                for k in corners { grades[min(max(k.grade, 1), 6)] += 1 }
                let miles = m.lengthM / 1609.344
                print(String(format: "SpeedWatch SURVEY %@ match=%.2f len=%.2fmi corners=%d perMile=%.1f medR=%.0f minR=%.0f tight=%.2f g1=%d g2=%d g3=%d g4=%d g5=%d g6=%d gain=%.0fm loss=%.0fm max=%.0fm names=%@",
                             c.id, total > 0 ? matched / total : 0, miles, m.cornerCount, m.cornersPerMile,
                             m.medianRadiusM ?? 0, m.minRadiusM ?? 0, m.tightShare,
                             grades[1], grades[2], grades[3], grades[4], grades[5], grades[6],
                             m.elevationGainM ?? -1, m.elevationLossM ?? -1, m.maxElevationM ?? -1, names))
                fflush(stdout)
                out[c.id] = RoadGeometry(points: simple.map { [($0.latitude * 1e6).rounded() / 1e6, ($0.longitude * 1e6).rounded() / 1e6] },
                                         elevations: elev, source: "Apple Maps routing (survey)", derivedAt: Date())
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            } catch {
                print("SpeedWatch SURVEY \(c.id) ERROR \(error)"); fflush(stdout)
            }
        }
        let enc = RoadStore.encoder
        if let data = try? enc.encode(RoadStore.GeometryFile(source: "survey", asOf: ISO8601DateFormatter().string(from: Date()), roads: out)) {
            let b64 = data.base64EncodedString()
            var i = b64.startIndex
            while i < b64.endIndex {
                let j = b64.index(i, offsetBy: 3000, limitedBy: b64.endIndex) ?? b64.endIndex
                print("SpeedWatch SURVEYGEOM \(b64[i..<j])")
                i = j
            }
        }
        print("SpeedWatch SURVEY DONE \(out.count)/\(file.roads.count)"); fflush(stdout)
    }

    /// Routes through the candidate's points and keeps the stretches driven on
    /// the named road. A step's instruction is the maneuver at the END of its
    /// polyline, so a step's stretch is on the road named by the PREVIOUS
    /// instruction; an unnamed stretch (route start) is named by reverse
    /// geocoding its midpoint.
    private static func trace(_ c: Candidate) async throws -> ([CLLocationCoordinate2D], Double, Double, String) {
        var chunks: [[CLLocationCoordinate2D]] = []
        var matched = 0.0, total = 0.0
        var names: [String] = []
        let pts = c.pts.map { CLLocationCoordinate2D(latitude: $0[0], longitude: $0[1]) }
        for k in 1..<pts.count {
            let req = MKDirections.Request()
            req.source = MKMapItem(placemark: MKPlacemark(coordinate: pts[k - 1]))
            req.destination = MKMapItem(placemark: MKPlacemark(coordinate: pts[k]))
            req.transportType = .automobile
            let resp = try await MKDirections(request: req).calculate()
            guard let r = resp.routes.first else { continue }
            var current = ""      // road driven along the next step's stretch
            for step in r.steps {
                total += step.distance
                let leg = NavigationModel.coordinates(step.polyline)
                var road = current
                if road.isEmpty, step.distance > 100, !leg.isEmpty {
                    road = await geocodedStreet(leg[leg.count / 2]) ?? ""
                }
                if step.distance > 150 {
                    names.append("\(road.isEmpty ? "?" : road)[\(String(format: "%.1f", step.distance / 1609.344))]")
                }
                if c.keys.contains(where: { road.localizedCaseInsensitiveContains($0) }) {
                    matched += step.distance
                    if let last = chunks.last?.last, let first = leg.first,
                       CLLocation(latitude: last.latitude, longitude: last.longitude)
                        .distance(from: CLLocation(latitude: first.latitude, longitude: first.longitude)) < 60 {
                        chunks[chunks.count - 1] += leg.dropFirst()
                    } else {
                        chunks.append(leg)
                    }
                }
                if let n = roadName(step.instructions) { current = n }
            }
            try? await Task.sleep(nanoseconds: 500_000_000)
        }
        // Keep the longest unbroken stretch so a skipped connector can't fake a corner.
        let coords = chunks.max { CornerFinder.length($0) < CornerFinder.length($1) } ?? []
        if chunks.count > 1 { names.append("chunks=\(chunks.count)") }
        // Independent check: what Apple's geocoder calls points along the kept line.
        if coords.count > 2 {
            var seen: [String: Int] = [:]
            for p in LineSimplifier.sample(coords, count: 5) {
                if let n = await geocodedStreet(p) { seen[n, default: 0] += 1 }
            }
            names.append("geo=" + seen.sorted { $0.value > $1.value }.map { "\($0.key)x\($0.value)" }.joined(separator: ","))
        }
        return (coords, matched, total, names.joined(separator: " | "))
    }

    private static func geocodedStreet(_ c: CLLocationCoordinate2D) async -> String? {
        try? await Task.sleep(nanoseconds: 700_000_000)    // geocoder throttles bursts
        let pm = try? await CLGeocoder().reverseGeocodeLocation(CLLocation(latitude: c.latitude, longitude: c.longitude)).first
        return pm?.thoroughfare
    }

    /// "Turn right onto Hicks Rd" → "Hicks Rd"; "Continue on CA-9" → "CA-9".
    static func roadName(_ s: String) -> String? {
        let low = s.lowercased()
        if low.contains("destination") || low.contains("park your car") || low.hasPrefix("arrive") { return nil }
        for marker in [" onto ", " on ", " toward ", " to "] {
            if let r = s.range(of: marker, options: .backwards) {
                let n = s[r.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
                if !n.isEmpty { return n }
            }
        }
        return nil
    }
}
#endif
