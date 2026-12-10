import CoreLocation
import MapKit
import Observation
import SwiftUI

/// Golden hour: the sun between 6° above and 4° below the horizon, the soft
/// light photographers want. Pure, from SunCalc (no network).
enum GoldenHour {
    struct Window: Equatable { var start: Date; var end: Date }
    static let high = 6.0, low = -4.0

    /// Morning and evening windows for the day containing `date` (local calendar).
    static func windows(on date: Date, lat: Double, lng: Double, calendar: Calendar = .current) -> (morning: Window?, evening: Window?) {
        let day = calendar.startOfDay(for: date)
        let step: TimeInterval = 120
        var morningStart: Date?, morningEnd: Date?, eveningStart: Date?, eveningEnd: Date?
        var prev = SunCalc.position(at: day, lat: lat, lng: lng).elevation
        var t = day
        for _ in 0..<(24 * 30) {
            let n = t.addingTimeInterval(step)
            let e = SunCalc.position(at: n, lat: lat, lng: lng).elevation
            if prev < low, e >= low, morningStart == nil { morningStart = n }
            if prev < high, e >= high, morningEnd == nil { morningEnd = n }
            if prev > high, e <= high { eveningStart = n }
            if prev > low, e <= low { eveningEnd = n }
            prev = e; t = n
        }
        let m = zip2(morningStart, morningEnd).map { Window(start: $0, end: $1) }
        let ev = zip2(eveningStart, eveningEnd).map { Window(start: $0, end: $1) }
        return (m, ev)
    }

    /// The next window that hasn't ended yet (today's evening, else tomorrow's morning).
    static func next(after date: Date, lat: Double, lng: Double, calendar: Calendar = .current) -> Window? {
        let today = windows(on: date, lat: lat, lng: lng, calendar: calendar)
        for w in [today.morning, today.evening].compactMap({ $0 }) where w.end > date { return w }
        guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: date) else { return nil }
        return windows(on: tomorrow, lat: lat, lng: lng, calendar: calendar).morning
    }

    /// "southwest" for an azimuth in degrees from north.
    static func compass(_ azimuth: Double) -> String {
        let names = ["north", "northeast", "east", "southeast", "south", "southwest", "west", "northwest"]
        let i = Int(((azimuth.truncatingRemainder(dividingBy: 360) + 360 + 22.5) / 45).rounded(.down)) % 8
        return names[i]
    }

    private static func zip2(_ a: Date?, _ b: Date?) -> (Date, Date)? {
        guard let a, let b else { return nil }
        return (a, b)
    }
}

/// A place to stop for photos.
struct PhotoSpot: Codable, Identifiable, Hashable {
    enum Source: String, Codable { case pullout, highPoint, mine }
    var id: String
    var name: String
    var lat: Double
    var lng: Double
    var source: Source
    var road: String?
    var note: String?
    var coordinate: CLLocationCoordinate2D { .init(latitude: lat, longitude: lng) }
}

/// Spots from the catalogue (named pull-offs and each road's measured high
/// point) plus spots you save. Your spots stay on this phone; community photos
/// plug in here once the backend exists.
@MainActor
@Observable
final class PhotoSpotStore {
    static let shared = PhotoSpotStore()
    private static let key = "photoSpots.mine"

    private(set) var mine: [PhotoSpot] = []

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let saved = try? JSONDecoder().decode([PhotoSpot].self, from: data) { mine = saved }
    }

    var catalogSpots: [PhotoSpot] {
        let cat = DriveCatalog.shared
        var out: [PhotoSpot] = []
        for d in cat.drives {
            for p in d.pullouts {
                out.append(PhotoSpot(id: "\(d.id)-\(p.name)", name: p.name, lat: p.lat, lng: p.lng,
                                     source: .pullout, road: d.name, note: p.note))
            }
            if let g = cat.geometry[d.survey], let top = Self.highPoint(g) {
                out.append(PhotoSpot(id: "\(d.id)-top", name: "Top of \(d.name)", lat: top.point[0], lng: top.point[1],
                                     source: .highPoint, road: d.name,
                                     note: "Highest point on the traced line, \(Int((top.metres * 3.28084).rounded())) ft. Pull fully off the road."))
            }
        }
        return out
    }

    var all: [PhotoSpot] { mine + catalogSpots }

    /// Highest sampled point of a road line (needs elevations that line up with points).
    /// Elevations are either one per point or `count` samples spaced evenly
    /// along the line (how the survey and road loader fetch them).
    nonisolated static func highPoint(_ g: RoadGeometry) -> (point: [Double], metres: Double)? {
        guard g.points.count > 2, g.elevations.count > 2,
              let i = g.elevations.indices.max(by: { g.elevations[$0] < g.elevations[$1] }),
              g.elevations[i] > 0 else { return nil }
        if g.elevations.count == g.points.count { return (g.points[i], g.elevations[i]) }
        let samples = LineSimplifier.sample(g.coordinates, count: g.elevations.count)
        guard i < samples.count else { return nil }
        return ([samples[i].latitude, samples[i].longitude], g.elevations[i])
    }

    func add(name: String, at c: CLLocationCoordinate2D, note: String? = nil) {
        mine.insert(PhotoSpot(id: UUID().uuidString, name: name, lat: c.latitude, lng: c.longitude,
                              source: .mine, road: nil, note: note), at: 0)
        save()
    }

    func remove(_ s: PhotoSpot) {
        mine.removeAll { $0.id == s.id }
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(mine) { UserDefaults.standard.set(data, forKey: Self.key) }
    }
}

/// Navigation value for the golden-hour screen.
struct GoldenHourDestination: Hashable {}

/// Twisties > Golden-hour photo spots.
struct GoldenHourScreen: View {
    var store: PhotoSpotStore = .shared
    var location: LocationService? = AppModel.shared.trip.location
    @State private var now = Date()
    @State private var naming = false
    @State private var newName = ""
    @State private var position: MapCameraPosition = .region(
        MKCoordinateRegion(center: .init(latitude: 37.22, longitude: -121.98),
                           span: .init(latitudeDelta: 0.7, longitudeDelta: 0.7)))

    private var here: CLLocationCoordinate2D {
        location?.fix?.coordinate ?? .init(latitude: 37.3382, longitude: -121.8863)
    }

    private func miles(_ s: PhotoSpot) -> Double {
        CLLocation(latitude: s.lat, longitude: s.lng)
            .distance(from: CLLocation(latitude: here.latitude, longitude: here.longitude)) / 1609.344
    }

    var body: some View {
        List {
            Section { header }
            Section {
                Map(position: $position) {
                    UserAnnotation()
                    ForEach(store.all) { s in
                        Marker(s.name, systemImage: icon(s), coordinate: s.coordinate)
                            .tint(s.source == .mine ? Theme.accent : .orange)
                    }
                }
                .mapStyle(.hybrid(elevation: .realistic, pointsOfInterest: .excludingAll))
                .frame(height: 260)
                .listRowInsets(EdgeInsets())
            }
            Section {
                ForEach(store.all.sorted { miles($0) < miles($1) }) { s in
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: icon(s)).foregroundStyle(s.source == .mine ? Theme.accent : .orange).frame(width: 24)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.name).font(.subheadline.weight(.semibold))
                            if let r = s.road, s.source != .highPoint { Text(r).font(.caption).foregroundStyle(.secondary) }
                            if let n = s.note { Text(n).font(.caption).foregroundStyle(.secondary) }
                            Text(String(format: "%.1f mi away", miles(s))).font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer()
                        NavigationLink { PhotoWallView(title: s.name, spotID: s.id) } label: {
                            Image(systemName: "photo.stack").font(.title3)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Theme.accent)
                        .accessibilityLabel("Photos at \(s.name)")
                        .accessibilityIdentifier("spotPhotos")
                        Button { AppRouter.shared.drive(to: s.coordinate, name: s.name) } label: {
                            Image(systemName: "arrow.triangle.turn.up.right.circle.fill").font(.title2)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Theme.accent)
                        .accessibilityLabel("Drive to \(s.name)")
                    }
                    .swipeActions {
                        if s.source == .mine { Button("Delete", role: .destructive) { store.remove(s) } }
                    }
                }
                Button { newName = ""; naming = true } label: {
                    Label("Save a spot where I am", systemImage: "plus.circle.fill")
                }
                .disabled(location?.fix == nil)
                .accessibilityIdentifier("addPhotoSpot")
            } header: {
                Text("\(store.all.count) spot\(store.all.count == 1 ? "" : "s")")
            } footer: {
                Text("Spots you save stay on this phone. Tap the photo icon to see and share everyone's shots from a spot. Never stop on the road for a photo: use a pull-off or a lot.")
            }
        }
        .appBackground()
        .navigationTitle("Golden hour")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Name this spot", isPresented: $naming) {
            TextField("e.g. Hicks overlook", text: $newName)
            Button("Save") {
                if let c = location?.fix?.coordinate {
                    store.add(name: newName.trimmingCharacters(in: .whitespaces).isEmpty ? "My spot" : newName, at: c)
                }
            }
            Button("Cancel", role: .cancel) {}
        }
        .task {
            while !Task.isCancelled {
                now = Date()
                try? await Task.sleep(for: .seconds(30))
            }
        }
        .onAppear {
            if let w = GoldenHour.next(after: now, lat: here.latitude, lng: here.longitude) {
                print("SpeedWatch GOLDEN start=\(w.start) end=\(w.end) spots=\(store.all.count)"); fflush(stdout)
            }
        }
    }

    @ViewBuilder private var header: some View {
        let day = GoldenHour.windows(on: now, lat: here.latitude, lng: here.longitude)
        let next = GoldenHour.next(after: now, lat: here.latitude, lng: here.longitude)
        VStack(alignment: .leading, spacing: 8) {
            if let w = next {
                if w.start <= now {
                    Label("Golden hour now, until \(w.end.formatted(date: .omitted, time: .shortened))", systemImage: "sun.haze.fill")
                        .font(.headline).foregroundStyle(.orange)
                } else {
                    Label("Next golden hour \(w.start.formatted(date: .omitted, time: .shortened))", systemImage: "sun.horizon.fill")
                        .font(.headline).foregroundStyle(.orange)
                    Text("Starts in \(Self.duration(w.start.timeIntervalSince(now)))").font(.subheadline)
                }
                let sun = SunCalc.position(at: max(w.start, now), lat: here.latitude, lng: here.longitude)
                Text("Light comes from the \(GoldenHour.compass(sun.azimuth)). Face that way for silhouettes, away from it for lit-up paint.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                if let m = day.morning { times("Morning", m) }
                Spacer()
                if let e = day.evening { times("Evening", e) }
            }
        }
        .accessibilityIdentifier("goldenHeader")
    }

    private func times(_ title: String, _ w: GoldenHour.Window) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            Text("\(w.start.formatted(date: .omitted, time: .shortened))–\(w.end.formatted(date: .omitted, time: .shortened))")
                .font(.caption.weight(.semibold)).monospacedDigit()
        }
    }

    private func icon(_ s: PhotoSpot) -> String {
        switch s.source {
        case .pullout: "camera.fill"
        case .highPoint: "mountain.2.fill"
        case .mine: "star.fill"
        }
    }

    static func duration(_ s: TimeInterval) -> String {
        let m = Int(s / 60)
        return m >= 60 ? "\(m / 60) h \(m % 60) min" : "\(max(m, 1)) min"
    }
}
