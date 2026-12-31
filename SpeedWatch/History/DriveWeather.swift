import Foundation
import SwiftUI

/// What the weather was during a drive, from the nearest National Weather
/// Service station. Saved with the drive.
struct DriveWeather: Codable, Equatable {
    struct Sample: Codable, Equatable {
        /// Seconds into the drive this describes.
        var t: Double
        var tempF: Double
        /// The station's own words ("Light Rain"), empty when it gave none.
        var text = ""
        var windMph: Double?
        var gustMph: Double?
        var visibilityMiles: Double?
        var humidity: Double?
        var night = false
        var station = ""
        /// When the station measured it.
        var measured: Date
    }
    var samples: [Sample]
    /// False when a closer reading may still arrive (stations report about once an hour).
    var final: Bool

    /// The sample closest to a moment in the drive.
    func at(_ t: Double) -> Sample? { samples.min { abs($0.t - t) < abs($1.t - t) } }

    /// "58°F" or "52 to 61°F".
    var temperature: String {
        let v = samples.map { Int($0.tempF.rounded()) }
        guard let lo = v.min(), let hi = v.max() else { return "" }
        return hi - lo < 2 ? "\(v[0])°F" : "\(lo) to \(hi)°F"
    }

    /// "Fog, then Clear".
    var sky: String {
        var out: [String] = []
        for s in samples where !s.text.isEmpty && s.text != out.last { out.append(s.text) }
        return out.joined(separator: ", then ")
    }

    var short: String { sky.isEmpty ? temperature : "\(temperature), \(sky)" }
    /// For one line in a list: only the most notable sky, the one the picture shows.
    var brief: String { notable.map { $0.text.isEmpty ? temperature : "\(temperature), \($0.text)" } ?? "" }
    private var notable: Sample? { samples.max { Self.weight($0.text) < Self.weight($1.text) } }
    var icon: String { notable.map(Self.icon) ?? "cloud" }

    private static func weight(_ text: String) -> Int {
        let t = text.lowercased()
        if t.contains("thunder") { return 5 }
        if t.contains("snow") || t.contains("ice") || t.contains("freezing") { return 4 }
        if t.contains("rain") || t.contains("drizzle") || t.contains("shower") { return 3 }
        if t.contains("fog") || t.contains("mist") || t.contains("haze") || t.contains("smoke") { return 2 }
        return t.contains("cloud") || t.contains("overcast") ? 1 : 0
    }

    static func icon(_ s: Sample) -> String {
        if s.text.isEmpty { return "thermometer.medium" }     // many stations don't report the sky
        switch weight(s.text) {
        case 5: return "cloud.bolt.rain.fill"
        case 4: return "cloud.snow.fill"
        case 3: return "cloud.rain.fill"
        case 2: return "cloud.fog.fill"
        case 1:
            if s.text.lowercased().contains("overcast") || s.text.lowercased().contains("mostly") { return "cloud.fill" }
            return s.night ? "cloud.moon.fill" : "cloud.sun.fill"
        default: return s.night ? "moon.stars.fill" : "sun.max.fill"
        }
    }

    // MARK: What to ask for

    struct Ask: Equatable { var t: Double; var lat, lng: Double }

    /// The middle of a short drive; the start, middle and end of a long one.
    /// Places are rounded to 0.05 degrees (within about 2 miles), so the
    /// weather service never gets where a drive really began or ended.
    static func asks(for trip: TripRecord) -> [Ask] {
        let when = trip.duration < 1800 ? [0.5] : [0, 0.5, 1]
        return when.map { f in
            let t = trip.duration * f
            let p = trip.path.filter { $0.count > 2 }.min { abs($0[2] - t) < abs($1[2] - t) }
                ?? (f == 1 ? [trip.endLat, trip.endLng] : [trip.startLat, trip.startLng])
            return Ask(t: t, lat: (p[0] * 20).rounded() / 20, lng: (p[1] * 20).rounded() / 20)
        }
    }

    /// The reading closest to `date`, from a station's observations. nil when none is within 75 minutes.
    static func reading(_ data: Data, near date: Date, t: Double, lat: Double, lng: Double) -> Sample? {
        struct Feed: Decodable { var features: [Feature] }
        struct Feature: Decodable { var properties: Props }
        struct Value: Decodable { var value: Double?; var unitCode: String? }
        struct Props: Decodable {
            var timestamp: String
            var station: String?
            var textDescription: String?
            var temperature, windSpeed, windGust, visibility, relativeHumidity: Value?
        }
        guard let feed = try? JSONDecoder().decode(Feed.self, from: data) else { return nil }
        let iso = ISO8601DateFormatter()
        let best = feed.features.compactMap { f -> (Props, Date, Double)? in
            guard let d = iso.date(from: f.properties.timestamp), let v = f.properties.temperature, let c = v.value,
                  abs(d.timeIntervalSince(date)) <= 75 * 60 else { return nil }
            return (f.properties, d, v.unitCode?.hasSuffix("degF") == true ? c : c * 9 / 5 + 32)
        }
        // Some reports leave out the sky: one up to 20 minutes further away that has it is better.
        .min { a, b in
            func far(_ x: (Props, Date, Double)) -> Double {
                abs(x.1.timeIntervalSince(date)) + ((x.0.textDescription ?? "").isEmpty ? 1200 : 0)
            }
            return far(a) < far(b)
        }
        guard let (p, when, tempF) = best, (-80...140).contains(tempF) else { return nil }
        func mph(_ v: Value?) -> Double? {
            guard let v, let x = v.value else { return nil }
            return v.unitCode?.hasSuffix("m_s-1") == true ? x * 2.236936 : x * 0.621371
        }
        return Sample(t: t, tempF: tempF, text: p.textDescription ?? "", windMph: mph(p.windSpeed), gustMph: mph(p.windGust),
                      visibilityMiles: p.visibility?.value.map { $0 / 1609.344 }, humidity: p.relativeHumidity?.value,
                      night: SunCalc.position(at: date, lat: lat, lng: lng).elevation < -0.833,
                      station: p.station?.split(separator: "/").last.map(String.init) ?? "", measured: when)
    }
}

/// Looks up the weather for recorded drives. The weather service keeps a week
/// of readings, so a drive older than that can't get any.
@MainActor
final class DriveWeatherService {
    static let shared = DriveWeatherService()
    static let kept: TimeInterval = 6.8 * 86_400

    private var stations: [String: [String]] = [:]
    private var busy: Set<UUID> = []
    private var tried: [UUID: Date] = [:]
    private let load: (URL) async throws -> Data

    init(load: @escaping (URL) async throws -> Data = DriveWeatherService.fetch) { self.load = load }

    static func wants(_ t: TripRecord, now: Date = .now) -> Bool {
        t.kind != .aircraft && now.timeIntervalSince(t.start) < kept && t.weather?.final != true
    }

    /// Fills in recent drives that have none yet, newest first.
    func fill(_ history: HistoryStore) async {
        for t in history.trips.prefix(40).filter({ Self.wants($0) }).prefix(12) { await update(t.id, in: history) }
    }

    func update(_ id: UUID, in history: HistoryStore, now: Date = .now) async {
        guard let t = history.trip(id: id), Self.wants(t, now: now), !busy.contains(id),
              tried[id].map({ now.timeIntervalSince($0) > 600 }) ?? true else { return }
        busy.insert(id); tried[id] = now
        defer { busy.remove(id) }
        guard let w = await weather(for: t, now: now), var current = history.trip(id: id), current.end == t.end else { return }
        current.weather = w
        history.update(current)
        print("SpeedWatch WEATHER \(w.short)"); fflush(stdout)
    }

    func weather(for t: TripRecord, now: Date = .now) async -> DriveWeather? {
        var out: [DriveWeather.Sample] = []
        let asks = DriveWeather.asks(for: t)
        for a in asks {
            if let s = try? await sample(a, at: t.start.addingTimeInterval(a.t)) { out.append(s) }
        }
        guard !out.isEmpty else { return nil }
        let close = out.count == asks.count && out.allSatisfy { abs($0.measured.timeIntervalSince(t.start.addingTimeInterval($0.t))) <= 35 * 60 }
        return DriveWeather(samples: out, final: close || now.timeIntervalSince(t.end) > 3 * 3600)
    }

    private func sample(_ a: DriveWeather.Ask, at date: Date) async throws -> DriveWeather.Sample? {
        let iso = ISO8601DateFormatter()
        var best: DriveWeather.Sample?
        for id in try await nearby(a).prefix(3) {
            var c = URLComponents(string: "https://api.weather.gov/stations/\(id)/observations")!
            c.queryItems = [.init(name: "start", value: iso.string(from: date.addingTimeInterval(-75 * 60))),
                            .init(name: "end", value: iso.string(from: date.addingTimeInterval(75 * 60)))]
            if let d = try? await load(c.url!), let s = DriveWeather.reading(d, near: date, t: a.t, lat: a.lat, lng: a.lng) {
                // The closest station's numbers; the sky from the next one when it doesn't say.
                if best == nil { best = s } else { best?.text = s.text }
                if best?.text.isEmpty == false { break }
            }
        }
        return best
    }

    /// Station names near a place, closest first.
    private func nearby(_ a: DriveWeather.Ask) async throws -> [String] {
        let key = String(format: "%.2f,%.2f", a.lat, a.lng)
        if let s = stations[key] { return s }
        struct Point: Decodable { struct Props: Decodable { var observationStations: URL }; var properties: Props }
        struct List: Decodable {
            struct Feature: Decodable { struct Props: Decodable { var stationIdentifier: String }; var properties: Props }
            var features: [Feature]
        }
        let url = try JSONDecoder().decode(Point.self, from: await load(URL(string: "https://api.weather.gov/points/\(key)")!)).properties.observationStations
        guard url.scheme == "https", url.host == "api.weather.gov" else { throw URLError(.badURL) }
        let ids = try JSONDecoder().decode(List.self, from: await load(url)).features.map(\.properties.stationIdentifier)
            .filter { !$0.isEmpty && $0.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) } }
        stations[key] = ids
        return ids
    }

    nonisolated static func fetch(_ url: URL) async throws -> Data {
        var r = URLRequest(url: url)
        r.timeoutInterval = 12
        r.setValue("CurveCrew iOS app", forHTTPHeaderField: "User-Agent")   // the weather service asks every client for one
        r.setValue("application/geo+json", forHTTPHeaderField: "Accept")
        let (d, resp) = try await URLSession.shared.data(for: r)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return d
    }
}

// MARK: Views

/// "58°F, Light Rain" with its picture, for lists. Nothing when there's no weather.
struct DriveWeatherLabel: View {
    let weather: DriveWeather?
    var body: some View {
        if let w = weather {
            HStack(spacing: 4) { Image(systemName: w.icon); Text(w.brief) }
                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Weather: \(w.short)")
        }
    }
}

/// The weather during one drive.
struct DriveWeatherSection: View {
    let trip: TripRecord
    let history: HistoryStore

    var body: some View {
        Section {
            if let w = trip.weather {
                ForEach(w.samples, id: \.t) { s in
                    HStack(spacing: 12) {
                        Image(systemName: DriveWeather.icon(s)).symbolRenderingMode(.multicolor).font(.title2).frame(width: 36)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("\(Int(s.tempF.rounded()))°F" + (s.text.isEmpty ? "" : ", \(s.text)")).font(.headline)
                            Text(Self.detail(s)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(trip.start.addingTimeInterval(s.t).formatted(date: .omitted, time: .shortened))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
            } else if DriveWeatherService.wants(trip) {
                Text("No reading yet. It fills in when you're online.").font(.footnote).foregroundStyle(.secondary)
            } else {
                Text("Not available for this drive. The weather service only keeps the last 7 days.").font(.footnote).foregroundStyle(.secondary)
            }
        } header: { Text("Weather during the drive") } footer: {
            Text("Measured by the nearest National Weather Service station, so a hill or the coast can differ. To look it up, your phone sends the time and one to three places along the drive, each rounded to within about 2 miles, without your account.")
        }
        .task(id: trip.id) { await DriveWeatherService.shared.update(trip.id, in: history) }
    }

    static func detail(_ s: DriveWeather.Sample) -> String {
        var out: [String] = []
        if let w = s.windMph {
            let gust = s.gustMph.flatMap { $0 > w + 5 ? String(format: ", gusts %.0f", $0) : nil } ?? ""
            out.append(w < 1 ? "No wind" : String(format: "Wind %.0f mph", w) + gust)
        }
        if let v = s.visibilityMiles, v < 6 { out.append(String(format: v < 1 ? "See %.1f mi" : "See %.0f mi", v)) }
        if let h = s.humidity { out.append(String(format: "Humidity %.0f%%", h)) }
        return out.joined(separator: " · ")
    }
}
