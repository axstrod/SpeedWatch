import CoreLocation
import Foundation
import SwiftUI

// MARK: - Sun (pure)

/// Sun position and sunset from the NOAA solar equations (good to ~1 minute,
/// well within what a glare or "light left" check needs). No network.
enum SunCalc {
    struct Position { var azimuth: Double; var elevation: Double }   // degrees; azimuth from north, clockwise

    static func position(at date: Date, lat: Double, lng: Double) -> Position {
        let jd = date.timeIntervalSince1970 / 86_400 + 2_440_587.5
        let t = (jd - 2_451_545.0) / 36_525
        let l0 = (280.46646 + t * (36_000.76983 + t * 0.0003032)).truncatingRemainder(dividingBy: 360)
        let m = 357.52911 + t * (35_999.05029 - 0.0001537 * t)
        let e = 0.016708634 - t * (0.000042037 + 0.0000001267 * t)
        let mr = m * .pi / 180
        let c = sin(mr) * (1.914602 - t * (0.004817 + 0.000014 * t)) + sin(2 * mr) * (0.019993 - 0.000101 * t) + sin(3 * mr) * 0.000289
        let trueLong = l0 + c
        let omega = 125.04 - 1934.136 * t
        let lambda = trueLong - 0.00569 - 0.00478 * sin(omega * .pi / 180)
        let eps0 = 23 + (26 + (21.448 - t * (46.815 + t * (0.00059 - t * 0.001813))) / 60) / 60
        let eps = (eps0 + 0.00256 * cos(omega * .pi / 180)) * .pi / 180
        let decl = asin(sin(eps) * sin(lambda * .pi / 180))
        let y = pow(tan(eps / 2), 2)
        let l0r = l0 * .pi / 180
        let eqTime = 4 * (y * sin(2 * l0r) - 2 * e * sin(mr) + 4 * e * y * sin(mr) * cos(2 * l0r)
                          - 0.5 * y * y * sin(4 * l0r) - 1.25 * e * e * sin(2 * mr)) * 180 / .pi   // minutes
        let utcMinutes = date.timeIntervalSince1970.truncatingRemainder(dividingBy: 86_400) / 60
        var tst = (utcMinutes + eqTime + 4 * lng).truncatingRemainder(dividingBy: 1440)
        if tst < 0 { tst += 1440 }
        var ha = tst / 4 - 180
        if ha < -180 { ha += 360 }
        let latr = lat * .pi / 180, har = ha * .pi / 180
        let cosZen = max(-1, min(1, sin(latr) * sin(decl) + cos(latr) * cos(decl) * cos(har)))
        let zen = acos(cosZen)
        let elevation = 90 - zen * 180 / .pi
        var az = atan2(sin(har), cos(har) * sin(latr) - tan(decl) * cos(latr)) * 180 / .pi + 180
        az = az.truncatingRemainder(dividingBy: 360)
        return Position(azimuth: az, elevation: elevation)
    }

    /// Next time today the sun drops below the horizon (-0.833°), searching
    /// forward minute by minute from `date` for up to 18 hours.
    static func nextSunset(after date: Date, lat: Double, lng: Double) -> Date? {
        var prev = position(at: date, lat: lat, lng: lng).elevation
        var t = date
        for _ in 0..<(18 * 12) {
            let n = t.addingTimeInterval(300)
            let e = position(at: n, lat: lat, lng: lng).elevation
            if prev > -0.833, e <= -0.833 { return n }
            prev = e; t = n
        }
        return nil
    }
}

// MARK: - Verdict (pure)

/// Live inputs for one road, gathered from the network (any may be missing).
struct ConditionsInput {
    struct Hour { var start: Date; var tempF: Double; var rainChance: Int; var windMph: Double; var forecast: String }
    var hours: [Hour] = []           // NWS hourly forecast, next few hours
    var closures: [String] = []      // active Caltrans closures touching the road
    var weatherFailed = false
    var closuresChecked = false
}

struct RoadVerdict: Equatable {
    enum Call: String { case go = "Go", caution = "Go with care", wait = "Wait" }
    struct Reason: Equatable, Hashable { var icon: String; var text: String; var severity: Int }   // 0 info, 1 caution, 2 wait
    var call: Call
    var reasons: [Reason]
    var summary: String

    /// Turns live data plus the road's line into Go / Go with care / Wait.
    static func make(input: ConditionsInput, line: [CLLocationCoordinate2D], now: Date = Date(),
                     calendar: Calendar = .current, cyclists: String? = nil) -> RoadVerdict {
        var r: [Reason] = []
        let mid = line.isEmpty ? CLLocationCoordinate2D(latitude: 37.3382, longitude: -121.8863) : line[line.count / 2]

        // Closures (state highways only).
        for c in input.closures { r.append(.init(icon: "xmark.octagon.fill", text: "Caltrans: \(c)", severity: 2)) }

        // Weather over the next ~3 hours.
        let soon = input.hours.filter { $0.start < now.addingTimeInterval(3 * 3600) && $0.start > now.addingTimeInterval(-3600) }
        if let w = soon.first {
            let text = soon.map { $0.forecast.lowercased() }.joined(separator: " ")
            let maxRain = soon.map(\.rainChance).max() ?? 0
            if text.contains("thunder") {
                r.append(.init(icon: "cloud.bolt.rain.fill", text: "Thunderstorms in the forecast", severity: 2))
            } else if maxRain >= 50 || text.contains("rain") || text.contains("showers") || text.contains("drizzle") {
                r.append(.init(icon: "cloud.rain.fill", text: "Wet roads likely: \(maxRain)% chance of rain", severity: 2))
            } else if maxRain >= 25 {
                r.append(.init(icon: "cloud.drizzle", text: "\(maxRain)% chance of rain", severity: 1))
            }
            if text.contains("dense fog") {
                r.append(.init(icon: "cloud.fog.fill", text: "Dense fog", severity: 2))
            } else if text.contains("fog") || text.contains("haze") {
                r.append(.init(icon: "cloud.fog", text: "Fog patches possible", severity: 1))
            }
            let minT = soon.map(\.tempF).min() ?? w.tempF
            if minT <= 37 { r.append(.init(icon: "snowflake", text: String(format: "%.0f°F: watch for ice in shade", minT), severity: minT <= 32 ? 2 : 1)) }
            let maxWind = soon.map(\.windMph).max() ?? 0
            if maxWind >= 30 { r.append(.init(icon: "wind", text: String(format: "Wind to %.0f mph: debris and branches", maxWind), severity: 1)) }
            if r.allSatisfy({ $0.severity == 0 }) {
                r.append(.init(icon: "sun.max.fill", text: String(format: "%@, %.0f°F", w.forecast, w.tempF), severity: 0))
            }
        } else if input.weatherFailed {
            r.append(.init(icon: "wifi.slash", text: "Weather unavailable: check before you go", severity: 1))
        }

        // Light and glare.
        let sun = SunCalc.position(at: now, lat: mid.latitude, lng: mid.longitude)
        if sun.elevation < -6 {
            r.append(.init(icon: "moon.fill", text: "After dark: wildlife and no shoulders", severity: 1))
        } else {
            if let sunset = SunCalc.nextSunset(after: now, lat: mid.latitude, lng: mid.longitude) {
                let mins = Int(sunset.timeIntervalSince(now) / 60)
                if mins <= 60 {
                    r.append(.init(icon: "sunset.fill", text: "Sunset in \(mins) min", severity: mins <= 20 ? 1 : 0))
                } else if mins < 18 * 60 {
                    r.append(.init(icon: "sunset", text: "Sunset \(sunset.formatted(date: .omitted, time: .shortened))", severity: 0))
                }
            }
            if let g = glare(line: line, sun: sun) {
                r.append(.init(icon: "sun.max.trianglebadge.exclamationmark", text: "Sun glare heading \(g)", severity: 1))
            }
        }

        // Cyclists: weekend mornings on busy roads.
        let wd = calendar.component(.weekday, from: now), hr = calendar.component(.hour, from: now)
        if let c = cyclists?.lowercased(), c.contains("high") || c.contains("very"), (wd == 1 || wd == 7), (7..<12).contains(hr) {
            r.append(.init(icon: "bicycle", text: "Weekend morning: heavy cyclist traffic", severity: 1))
        }

        let worst = r.map(\.severity).max() ?? 0
        let call: Call = worst >= 2 ? .wait : worst == 1 ? .caution : .go
        let top = r.filter { $0.severity == worst }.first?.text
        let summary: String
        switch call {
        case .go: summary = "Looks good right now."
        case .caution: summary = top.map { "Go with care: \($0.prefix(1).lowercased() + $0.dropFirst())." } ?? "Go with care."
        case .wait: summary = top.map { "Better to wait: \($0.prefix(1).lowercased() + $0.dropFirst())." } ?? "Better to wait."
        }
        return RoadVerdict(call: call, reasons: r.sorted { $0.severity > $1.severity }, summary: summary)
    }

    /// Compass direction of travel ("east", "west"…) that points into a low sun
    /// on a meaningful share of the road, or nil.
    static func glare(line: [CLLocationCoordinate2D], sun: SunCalc.Position) -> String? {
        guard sun.elevation > 0, sun.elevation < 20, line.count > 1 else { return nil }
        var fwd = 0.0, back = 0.0, total = 0.0
        for i in 1..<line.count {
            let a = line[i - 1], b = line[i]
            let d = CLLocation(latitude: a.latitude, longitude: a.longitude).distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
            let brg = FlyoverPath.bearing([a.latitude, a.longitude], [b.latitude, b.longitude])
            total += d
            if angleDiff(brg, sun.azimuth) < 30 { fwd += d }
            if angleDiff((brg + 180).truncatingRemainder(dividingBy: 360), sun.azimuth) < 30 { back += d }
        }
        guard total > 0, max(fwd, back) / total > 0.15 else { return nil }
        return compass(sun.azimuth)
    }

    static func angleDiff(_ a: Double, _ b: Double) -> Double { abs((a - b + 540).truncatingRemainder(dividingBy: 360) - 180) }

    static func compass(_ deg: Double) -> String {
        ["north", "northeast", "east", "southeast", "south", "southwest", "west", "northwest"][Int(((deg + 22.5).truncatingRemainder(dividingBy: 360)) / 45)]
    }
}

// MARK: - Network

/// Live data for the conditions card: NWS hourly forecast (no key) and
/// Caltrans lane closures (California state highways). Cached
/// briefly so scrolling a list doesn't refetch.
actor ConditionsService {
    static let shared = ConditionsService()
    private var forecastURLs: [String: URL] = [:]
    private var hourly: [URL: (Date, [ConditionsInput.Hour])] = [:]
    private var closureFeeds: [Int: (Date, [Closure])] = [:]
    private var chainFeed: (Date, [Closure])?

    struct Closure { var begin: CLLocationCoordinate2D; var end: CLLocationCoordinate2D; var text: String }

    /// Caltrans districts, as rough boxes (south, north, west, east). They overlap
    /// on purpose: a road near an edge checks both.
    private static let districts: [(id: Int, s: Double, n: Double, w: Double, e: Double)] = [
        (1, 38.6, 42.1, -124.5, -122.3), (2, 39.6, 42.1, -123.2, -119.9), (3, 38.0, 40.3, -122.5, -119.8),
        (4, 36.8, 38.95, -123.7, -121.1), (5, 34.3, 37.4, -122.5, -119.4), (6, 34.7, 37.8, -121.0, -117.6),
        (7, 33.3, 34.95, -119.7, -117.6), (8, 33.4, 35.9, -117.9, -114.1), (9, 34.8, 38.8, -119.8, -115.6),
        (10, 36.7, 38.95, -121.7, -119.1), (11, 32.5, 33.6, -117.7, -114.4), (12, 33.3, 34.0, -118.2, -117.4),
    ]

    static func districts(for line: [CLLocationCoordinate2D]) -> [Int] {
        guard let a = line.first, let b = line.last else { return [] }
        let pts = [a, line[line.count / 2], b]
        return districts.filter { d in
            pts.contains { $0.latitude >= d.s && $0.latitude <= d.n && $0.longitude >= d.w && $0.longitude <= d.e }
        }.map(\.id)
    }

    /// `california` false skips Caltrans, which knows nothing about other states.
    func input(for line: [CLLocationCoordinate2D], california: Bool = true) async -> ConditionsInput {
        var out = ConditionsInput()
        guard !line.isEmpty else { return out }
        let mid = line[line.count / 2]
        do { out.hours = try await hours(at: mid) } catch { out.weatherFailed = true }
        guard california else { return out }
        if let feed = try? await closures(for: line) {
            out.closuresChecked = true
            out.closures = Self.matching(feed, line: line)
        }
        let chains = await chainControls()
        out.closures += Self.matching(chains, line: line, within: 400)
        return out
    }

    /// Closures and chain controls touching a road (for watched-road alerts).
    func alerts(for line: [CLLocationCoordinate2D]) async -> (checked: Bool, items: [String]) {
        let feed = try? await closures(for: line)
        let chains = await chainControls()
        return (feed != nil, Self.matching(feed ?? [], line: line) + Self.matching(chains, line: line, within: 400))
    }

    /// Caltrans chain controls in effect (Districts 3 and 10: the Sierra
    /// routes out of the Bay Area). R-0 means none, so it's skipped.
    private func chainControls() async -> [Closure] {
        if let (at, c) = chainFeed, Date().timeIntervalSince(at) < 600 { return c }
        var all: [Closure] = []
        for (d, dd) in [("d3", "D03"), ("d10", "D10")] {
            let url = URL(string: "https://cwwp2.dot.ca.gov/data/\(d)/cc/ccStatus\(dd).json")!
            guard let (data, _) = try? await URLSession.shared.data(for: request(url)) else { continue }
            all += Self.parseChainControls(data)
        }
        chainFeed = (Date(), all)
        return all
    }

    /// Lenient parse of the Caltrans chain-control feed.
    static func parseChainControls(_ data: Data) -> [Closure] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = root["data"] as? [[String: Any]] else { return [] }
        func num(_ v: Any?) -> Double? { (v as? NSNumber)?.doubleValue ?? (v as? String).flatMap(Double.init) }
        var out: [Closure] = []
        for item in items {
            guard let cc = item["cc"] as? [String: Any],
                  let loc = cc["location"] as? [String: Any],
                  let st = cc["statusData"] as? [String: Any],
                  let status = st["status"] as? String,
                  let lat = num(loc["latitude"]), let lng = num(loc["longitude"]) else { continue }
            if (cc["inService"] as? String) == "false" { continue }
            let code = status.replacingOccurrences(of: "-", with: "").uppercased()
            guard code.hasPrefix("R"), code != "R0" else { continue }
            let route = (loc["route"] as? String) ?? ""
            let place = (loc["locationName"] as? String) ?? ""
            let text = "Chain control \(status) on \(route)\(place.isEmpty ? "" : " at \(place)")"
            let p = CLLocationCoordinate2D(latitude: lat, longitude: lng)
            out.append(Closure(begin: p, end: p, text: text))
        }
        return out
    }

    private func request(_ url: URL) -> URLRequest {
        var r = URLRequest(url: url)
        r.timeoutInterval = 12
        r.setValue("CurveCrew iOS app", forHTTPHeaderField: "User-Agent")   // NWS asks every client for one
        r.setValue("application/geo+json", forHTTPHeaderField: "Accept")
        return r
    }

    private func hours(at c: CLLocationCoordinate2D) async throws -> [ConditionsInput.Hour] {
        let key = String(format: "%.3f,%.3f", c.latitude, c.longitude)
        var url = forecastURLs[key]
        if url == nil {
            let (d, _) = try await URLSession.shared.data(for: request(URL(string: "https://api.weather.gov/points/\(key)")!))
            struct P: Decodable { struct Props: Decodable { var forecastHourly: URL }; var properties: Props }
            url = try JSONDecoder().decode(P.self, from: d).properties.forecastHourly
            forecastURLs[key] = url
        }
        guard let url else { return [] }
        if let (at, h) = hourly[url], Date().timeIntervalSince(at) < 900 { return h }
        let (d, _) = try await URLSession.shared.data(for: request(url))
        let h = try Self.parseHourly(d)
        hourly[url] = (Date(), h)
        return h
    }

    static func parseHourly(_ d: Data) throws -> [ConditionsInput.Hour] {
        struct F: Decodable {
            struct Props: Decodable { var periods: [Period] }
            struct Period: Decodable {
                var startTime: String; var temperature: Double; var windSpeed: String; var shortForecast: String
                struct V: Decodable { var value: Double? }
                var probabilityOfPrecipitation: V?
            }
            var properties: Props
        }
        let f = try JSONDecoder().decode(F.self, from: d)
        let iso = ISO8601DateFormatter()
        return f.properties.periods.prefix(12).compactMap { p in
            guard let start = iso.date(from: p.startTime) else { return nil }
            let wind = p.windSpeed.split(whereSeparator: { !$0.isNumber }).compactMap { Double($0) }.max() ?? 0
            return .init(start: start, tempF: p.temperature, rainChance: Int(p.probabilityOfPrecipitation?.value ?? 0),
                         windMph: wind, forecast: p.shortForecast)
        }
    }

    private func closures(for line: [CLLocationCoordinate2D]) async throws -> [Closure] {
        var all: [Closure] = []
        let districts = Self.districts(for: line)
        guard !districts.isEmpty else { throw URLError(.unsupportedURL) }
        for d in districts {
            if let (at, c) = closureFeeds[d], Date().timeIntervalSince(at) < 600 { all += c; continue }
            let url = URL(string: "https://cwwp2.dot.ca.gov/data/d\(d)/lcs/lcsStatusD\(String(format: "%02d", d)).json")!
            // A failed read must not look like "No closures", so it throws.
            let (data, response) = try await URLSession.shared.data(for: request(url))
            guard (response as? HTTPURLResponse)?.statusCode == 200, Self.isFeed(data) else { throw URLError(.badServerResponse) }
            crashCount("closures d\(d) \(data.count / 1_048_576) MB downloaded")
            let c = Self.parseClosures(data, now: Date())
            crashCount("closures d\(d) read")
            closureFeeds[d] = (Date(), c)
            all += c
        }
        return all
    }

    static func isFeed(_ data: Data) -> Bool {
        ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["data"] is [Any]
    }

    /// Lenient parse of the Caltrans LCS feed: keeps closures in effect now
    /// with begin/end coordinates. Unknown shapes are skipped, not fatal.
    static func parseClosures(_ data: Data, now: Date) -> [Closure] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = root["data"] as? [[String: Any]] else { return [] }
        func num(_ v: Any?) -> Double? { (v as? NSNumber)?.doubleValue ?? (v as? String).flatMap(Double.init) }
        var out: [Closure] = []
        for item in items {
            guard let lcs = item["lcs"] as? [String: Any],
                  let loc = lcs["location"] as? [String: Any],
                  let b = loc["begin"] as? [String: Any],
                  let clo = lcs["closure"] as? [String: Any] else { continue }
            let e = loc["end"] as? [String: Any] ?? b
            guard let blat = num(b["beginLatitude"]), let blng = num(b["beginLongitude"]) else { continue }
            let elat = num(e["endLatitude"]) ?? blat, elng = num(e["endLongitude"]) ?? blng
            let ts = clo["closureTimestamp"] as? [String: Any] ?? [:]
            let start = num(ts["closureStartEpoch"]).map { Date(timeIntervalSince1970: $0) }
            let endT = num(ts["closureEndEpoch"]).flatMap { $0 > 0 ? Date(timeIntervalSince1970: $0) : nil }
            if let start, start > now { continue }
            if let endT, endT < now { continue }
            let type = (clo["typeOfClosure"] as? String) ?? "Closure"
            let work = (clo["typeOfWork"] as? String).map { " (\($0.lowercased()))" } ?? ""
            let lanes = (clo["lanesClosed"] as? String).map { ", \($0) lane(s)" } ?? ""
            out.append(Closure(begin: .init(latitude: blat, longitude: blng), end: .init(latitude: elat, longitude: elng),
                               text: "\(type)\(lanes)\(work)"))
        }
        return out
    }

    /// Closures whose begin or end point lies within 150 m of the road line.
    static func matching(_ feed: [Closure], line: [CLLocationCoordinate2D], within: Double = 150) -> [String] {
        let pts = line.count > 400 ? stride(from: 0, to: line.count, by: line.count / 400 + 1).map { line[$0] } : line
        let locs = pts.map { CLLocation(latitude: $0.latitude, longitude: $0.longitude) }
        var seen = Set<String>()
        return feed.filter { c in
            [c.begin, c.end].contains { p in
                let l = CLLocation(latitude: p.latitude, longitude: p.longitude)
                return locs.contains { $0.distance(from: l) < within }
            }
        }.map(\.text).filter { seen.insert($0).inserted }
    }
}

// MARK: - View

/// "Is it good right now?" card: Go / Go with care / Wait with the reasons.
struct ConditionsCard: View {
    let line: [CLLocationCoordinate2D]
    var cyclists: String?
    var isStateHighway = false
    /// Set to offer "Watch this road" (closure and chain-control alerts).
    var watchID: String?
    var watchName = ""
    var california = true
    @State private var watch = RoadWatch.shared
    @State private var verdict: RoadVerdict?
    @State private var loading = false
    @State private var checkedAt: Date?
    @State private var closuresChecked = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.title2).foregroundStyle(color)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verdict?.call.rawValue ?? (loading ? "Checking…" : "Right now"))
                        .font(.headline).foregroundStyle(color)
                    Text(verdict?.summary ?? (california ? "Weather, light, glare and closures" : "Weather, light and glare"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button { Task { await refresh() } } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless)
                    .disabled(loading)
                    .accessibilityLabel("Refresh conditions")
            }
            if let v = verdict {
                ForEach(v.reasons, id: \.self) { r in
                    Label(r.text, systemImage: r.icon)
                        .font(.subheadline)
                        .foregroundStyle(r.severity == 2 ? .red : r.severity == 1 ? .orange : .primary)
                }
                Text(footer).font(.caption2).foregroundStyle(.secondary)
            }
            if let watchID, california, line.count > 1 {
                let on = watch.isWatched(watchID)
                Button {
                    Task { await watch.toggle(id: watchID, name: watchName, line: line) }
                } label: {
                    Label(on ? "Watching for closures and chain controls" : "Alert me about closures and chain controls",
                          systemImage: on ? "bell.badge.fill" : "bell")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("watchRoad")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("conditionsCard")
        .task { if verdict == nil { await refresh() } }
    }

    private var footer: String {
        let when = checkedAt.map { "Checked \($0.formatted(date: .omitted, time: .shortened))" } ?? ""
        let what = !california ? " and sun position. Closures aren't checked outside California: look at the state's 511 site."
            : (closuresChecked ? ", Caltrans closures and chain controls" : " (couldn't check Caltrans closures)") + ", sun position."
        return when + ". National Weather Service forecast" + what + " Surface and gravel aren't live: look before you commit."
    }

    private var icon: String {
        switch verdict?.call { case .go: "checkmark.circle.fill"; case .caution: "exclamationmark.triangle.fill"; case .wait: "hand.raised.fill"; case nil: "clock" }
    }
    private var color: Color {
        switch verdict?.call { case .go: .green; case .caution: .orange; case .wait: .red; case nil: .secondary }
    }

    private func refresh() async {
        loading = true
        let input = await ConditionsService.shared.input(for: line, california: california)
        verdict = RoadVerdict.make(input: input, line: line, cyclists: cyclists)
        checkedAt = Date()
        loading = false
        closuresChecked = input.closuresChecked
        print("SpeedWatch CONDITIONS \(verdict?.call.rawValue ?? "-") hours=\(input.hours.count) closures=\(input.closures.count) weatherFailed=\(input.weatherFailed)"); fflush(stdout)
    }
}
