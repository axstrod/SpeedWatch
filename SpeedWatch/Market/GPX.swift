import CoreLocation
import Foundation

/// Reads track, route or waypoint points from a GPX file, and writes one back out.
enum GPX {
    struct Summary: Equatable {
        var points: [RoutePoint]
        var miles: Double
        var gainFt: Int?
        var lossFt: Int?
        var name: String?
    }

    static func parse(_ data: Data) -> Summary? {
        let d = Delegate()
        let p = XMLParser(data: data)
        p.delegate = d
        guard p.parse() || !d.track.isEmpty || !d.route.isEmpty else { return nil }
        let pts = !d.track.isEmpty ? d.track : (!d.route.isEmpty ? d.route : d.waypoints)
        guard pts.count >= 2 else { return nil }
        return summarize(pts, name: d.name)
    }

    static func summarize(_ pts: [RoutePoint], name: String? = nil) -> Summary {
        var meters = 0.0
        for i in 1..<max(pts.count, 1) where i < pts.count {
            meters += CLLocation(latitude: pts[i - 1].lat, longitude: pts[i - 1].lng)
                .distance(from: CLLocation(latitude: pts[i].lat, longitude: pts[i].lng))
        }
        var gain: Double?
        var loss: Double?
        let eles = pts.compactMap(\.eleFt)
        if eles.count == pts.count, eles.count >= 2 {
            // Ignore wiggles under 10 ft so GPS noise doesn't inflate climbing.
            var g = 0.0, l = 0.0, ref = eles[0]
            for e in eles.dropFirst() {
                let delta = e - ref
                if delta >= 10 { g += delta; ref = e } else if delta <= -10 { l -= delta; ref = e }
            }
            gain = g; loss = l
        }
        return Summary(points: pts, miles: meters / 1609.344, gainFt: gain.map { Int($0.rounded()) },
                       lossFt: loss.map { Int($0.rounded()) }, name: name)
    }

    static func write(name: String, points: [RoutePoint]) -> String {
        func esc(_ s: String) -> String {
            s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
        }
        var out = """
        <?xml version="1.0" encoding="UTF-8"?>
        <gpx version="1.1" creator="SpeedWatch" xmlns="http://www.topografix.com/GPX/1/1">
        <trk><name>\(esc(name))</name><trkseg>

        """
        for p in points {
            out += String(format: "<trkpt lat=\"%.6f\" lon=\"%.6f\">", p.lat, p.lng)
            if let e = p.eleFt { out += String(format: "<ele>%.1f</ele>", e * 0.3048) }
            out += "</trkpt>\n"
        }
        out += "</trkseg></trk>\n</gpx>\n"
        return out
    }

    /// Writes a GPX file to the temporary folder for sharing.
    static func file(name: String, points: [RoutePoint]) -> URL? {
        let safe = name.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(safe.isEmpty ? "route" : safe).gpx")
        do {
            try write(name: name, points: points).write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch { return nil }
    }

    private final class Delegate: NSObject, XMLParserDelegate {
        var track: [RoutePoint] = []
        var route: [RoutePoint] = []
        var waypoints: [RoutePoint] = []
        var name: String?
        private var current: RoutePoint?
        private var kind = ""
        private var text = ""

        func parser(_ parser: XMLParser, didStartElement el: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
            text = ""
            let tag = el.lowercased()
            if ["trkpt", "rtept", "wpt"].contains(tag), let la = attributes["lat"].flatMap(Double.init), let lo = attributes["lon"].flatMap(Double.init),
               (-90...90).contains(la), (-180...180).contains(lo) {
                current = RoutePoint(lat: la, lng: lo)
                kind = tag
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

        func parser(_ parser: XMLParser, didEndElement el: String, namespaceURI: String?, qualifiedName: String?) {
            let tag = el.lowercased()
            let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if tag == "ele", current != nil, let m = Double(t) { current?.eleFt = m / 0.3048 }
            if tag == "name", current == nil, name == nil, !t.isEmpty { name = t }
            if tag == kind, let c = current {
                switch tag {
                case "trkpt": track.append(c)
                case "rtept": route.append(c)
                default: waypoints.append(c)
                }
                current = nil
                kind = ""
            }
            text = ""
        }
    }
}
