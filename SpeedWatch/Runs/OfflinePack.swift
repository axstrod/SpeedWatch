import CoreLocation
import Foundation
import MapKit
import Observation
import SwiftUI
import UIKit

/// One routed leg of a run, in a form that can be saved to disk. A run is
/// planned from these whether they came from Apple Maps just now or from an
/// offline pack saved earlier.
struct PlannedLeg: Codable, Hashable {
    struct Step: Codable, Hashable {
        var instructions: String
        var end: [Double]          // [lat, lng] where the maneuver happens
    }
    var points: [[Double]]         // [lat, lng]
    var steps: [Step]
    var seconds: Double

    init(points: [[Double]], steps: [Step], seconds: Double) {
        self.points = points; self.steps = steps; self.seconds = seconds
    }

    @MainActor
    init(_ route: MKRoute) {
        points = NavigationModel.coordinates(route.polyline).map { [$0.latitude, $0.longitude] }
        steps = route.steps.compactMap { s in
            guard let c = NavigationModel.coordinates(s.polyline).last else { return nil }
            return Step(instructions: s.instructions, end: [c.latitude, c.longitude])
        }
        seconds = route.expectedTravelTime
    }
}

/// A map picture of part of a route, with what's needed to place it again:
/// the Web Mercator position of its centre and its scale in points.
struct OfflineTile: Codable, Hashable {
    var file: String
    var centerX: Double            // Web Mercator, 0…1
    var centerY: Double
    var pointsPerUnit: Double      // image points per Mercator unit
    var size: Double               // image side, points
}

/// Everything a run needs with no signal: the routed legs (so the briefing,
/// corners and call-outs work) and, when downloaded, map pictures along the
/// whole route.
struct OfflinePack: Codable {
    var key: String
    var routeName: String
    var savedAt: Date
    var legs: [PlannedLeg]
    var tiles: [OfflineTile] = []

    var hasMap: Bool { !tiles.isEmpty }
}

/// Web Mercator helpers (the projection Apple Maps uses), 0…1 on both axes.
enum Mercator {
    static func x(_ lng: Double) -> Double { (lng + 180) / 360 }
    static func y(_ lat: Double) -> Double {
        let φ = max(-85, min(85, lat)) * .pi / 180
        return (1 - log(tan(φ) + 1 / cos(φ)) / .pi) / 2
    }
    /// Where a coordinate lands on screen, given the screen centre's coordinate,
    /// its position on screen and the scale.
    static func screen(lat: Double, lng: Double, centerLat: Double, centerLng: Double,
                       at mid: CGPoint, pointsPerUnit s: Double) -> CGPoint {
        CGPoint(x: mid.x + (x(lng) - x(centerLng)) * s, y: mid.y + (y(lat) - y(centerLat)) * s)
    }
}

/// Offline packs on the phone. Every route planned with signal is saved
/// (legs only, a few KB), so a road you've opened once arms in a dead zone.
/// "Download offline map" adds map pictures along the route.
@MainActor
@Observable
final class OfflinePackStore {
    static let shared = OfflinePackStore()
    private(set) var downloading: Set<String> = []
    private(set) var progress: [String: Double] = [:]
    private(set) var version = 0     // bumps on every save, so views refresh

    /// Map pictures: 512-point squares about 1.6 km across, every ~1.1 km.
    static let tileSize = 512.0
    static let tileMeters = 1_600.0
    static let tileSpacing = 1_100.0

    private let dir: URL? = {
        guard let base = try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                      appropriateFor: nil, create: true) else { return nil }
        let d = base.appendingPathComponent("OfflinePacks", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    /// A route's key changes when its stops change, so an edited route never
    /// reuses an old pack.
    nonisolated static func key(for r: SavedRoute) -> String {
        let stops = r.waypoints.map { String(format: "%.5f,%.5f", $0.lat, $0.lng) }.joined(separator: ";")
        var h: UInt64 = 1469598103934665603          // FNV-1a, stable across launches
        for b in stops.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
        let base = (r.templateID ?? r.id.uuidString).replacingOccurrences(of: "/", with: "-")
        return "\(base)-\(String(h, radix: 16))"
    }

    func pack(for r: SavedRoute) -> OfflinePack? { load(Self.key(for: r)) }

    func load(_ key: String) -> OfflinePack? {
        _ = version
        guard let url = dir?.appendingPathComponent("\(key).json"), let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(OfflinePack.self, from: data)
    }

    /// Saves the routed legs; keeps any map pictures already downloaded.
    func saveLegs(_ legs: [PlannedLeg], for r: SavedRoute) {
        let key = Self.key(for: r)
        var p = load(key) ?? OfflinePack(key: key, routeName: r.name, savedAt: Date(), legs: legs)
        p.legs = legs; p.savedAt = Date(); p.routeName = r.name
        write(p)
    }

    private func write(_ p: OfflinePack) {
        guard let url = dir?.appendingPathComponent("\(p.key).json"), let data = try? JSONEncoder().encode(p) else { return }
        try? data.write(to: url, options: [.atomic])
        version += 1
    }

    func image(_ tile: OfflineTile) -> UIImage? {
        guard let url = dir?.appendingPathComponent(tile.file) else { return nil }
        return UIImage(contentsOfFile: url.path)
    }

    /// Downloaded packs with map pictures, newest first, with their size on disk.
    func downloaded() -> [(pack: OfflinePack, bytes: Int)] {
        _ = version
        guard let dir, let files = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return [] }
        return files.filter { $0.hasSuffix(".json") }
            .compactMap { load(String($0.dropLast(5))) }
            .filter(\.hasMap)
            .map { p in (pack: p, bytes: bytes(of: p, in: dir)) }
            .sorted { $0.pack.savedAt > $1.pack.savedAt }
    }

    private func bytes(of p: OfflinePack, in dir: URL) -> Int {
        var total = 0
        for t in p.tiles {
            let attrs = try? FileManager.default.attributesOfItem(atPath: dir.appendingPathComponent(t.file).path)
            total += (attrs?[.size] as? Int) ?? 0
        }
        return total
    }

    func deleteMap(_ key: String) {
        guard var p = load(key), let dir else { return }
        for t in p.tiles { try? FileManager.default.removeItem(at: dir.appendingPathComponent(t.file)) }
        p.tiles = []
        write(p)
    }

    /// Centres for map pictures: the route sampled every `spacing` metres.
    nonisolated static func tileCenters(_ points: [[Double]], spacing: Double = tileSpacing) -> [[Double]] {
        guard let first = points.first else { return [] }
        var out = [first]
        var since = 0.0
        for k in 1..<max(1, points.count) {
            since += RouteProgress.metres(points[k - 1], points[k])
            if since >= spacing { out.append(points[k]); since = 0 }
        }
        if let last = points.last, last != out.last { out.append(last) }
        return out
    }

    /// Downloads map pictures along a route (routing it first if needed).
    func downloadMap(for r: SavedRoute) async {
        let key = Self.key(for: r)
        guard !downloading.contains(key), let dir else { return }
        downloading.insert(key); progress[key] = 0
        defer { downloading.remove(key); progress[key] = nil }
        var legs = load(key)?.legs ?? []
        if legs.isEmpty {
            legs = (try? await Self.route(r)) ?? []
            if legs.isEmpty { return }
        }
        let centers = Self.tileCenters(legs.flatMap(\.points))
        var tiles: [OfflineTile] = []
        for (i, c) in centers.enumerated() {
            let opts = MKMapSnapshotter.Options()
            let centre = CLLocationCoordinate2D(latitude: c[0], longitude: c[1])
            opts.region = MKCoordinateRegion(center: centre, latitudinalMeters: Self.tileMeters, longitudinalMeters: Self.tileMeters)
            opts.size = CGSize(width: Self.tileSize, height: Self.tileSize)
            opts.scale = 2
            opts.mapType = .hybrid
            opts.pointOfInterestFilter = .excludingAll
            opts.traitCollection = UITraitCollection(userInterfaceStyle: .dark)
            guard let snap = try? await MKMapSnapshotter(options: opts).start() else { continue }
            // Scale from two known points (the snapshot can adjust the region to fit).
            let p0 = snap.point(for: centre)
            let east = CLLocationCoordinate2D(latitude: c[0], longitude: c[1] + 0.004)
            let p1 = snap.point(for: east)
            let du = Mercator.x(east.longitude) - Mercator.x(centre.longitude)
            guard du > 0, p1.x > p0.x else { continue }
            let ppu = Double(p1.x - p0.x) / du
            // Store the image's own centre, not the requested one.
            let cx = Mercator.x(c[1]) + (Self.tileSize / 2 - Double(p0.x)) / ppu
            let cy = Mercator.y(c[0]) + (Self.tileSize / 2 - Double(p0.y)) / ppu
            let file = "\(key)-\(i).jpg"
            guard let jpg = snap.image.jpegData(compressionQuality: 0.7) else { continue }
            try? jpg.write(to: dir.appendingPathComponent(file), options: [.atomic])
            tiles.append(OfflineTile(file: file, centerX: cx, centerY: cy, pointsPerUnit: ppu, size: Self.tileSize))
            progress[key] = Double(i + 1) / Double(centers.count)
        }
        var p = load(key) ?? OfflinePack(key: key, routeName: r.name, savedAt: Date(), legs: legs)
        p.legs = legs; p.tiles = tiles; p.savedAt = Date()
        write(p)
        print("SpeedWatch OFFLINE PACK \(r.name) tiles=\(tiles.count)"); fflush(stdout)
    }

    /// Routes every leg of a saved route on Apple Maps.
    static func route(_ r: SavedRoute) async throws -> [PlannedLeg] {
        let wps = r.waypoints.map(\.coordinate)
        guard wps.count >= 2 else { return [] }
        var legs: [PlannedLeg] = []
        for k in 1..<wps.count {
            let req = MKDirections.Request()
            req.source = MKMapItem(placemark: MKPlacemark(coordinate: wps[k - 1]))
            req.destination = MKMapItem(placemark: MKPlacemark(coordinate: wps[k]))
            req.transportType = .automobile
            if let leg = try await MKDirections(request: req).calculate().routes.first { legs.append(PlannedLeg(leg)) }
        }
        return legs
    }
}

/// The run map with no signal: downloaded map pictures placed under the
/// route line and your position, north up.
struct OfflineRunMap: View {
    let pack: OfflinePack
    let points: [[Double]]
    let fix: CLLocation?

    var body: some View {
        GeometryReader { geo in
            let mid = CGPoint(x: geo.size.width / 2, y: geo.size.height * 0.6)
            let here = fix?.coordinate ?? points.first.map { CLLocationCoordinate2D(latitude: $0[0], longitude: $0[1]) }
                ?? CLLocationCoordinate2D(latitude: 37.3, longitude: -121.9)
            let s = pack.tiles.first?.pointsPerUnit ?? 1
            let ux = Mercator.x(here.longitude), uy = Mercator.y(here.latitude)
            let reach = Double(max(geo.size.width, geo.size.height)) / s
            ZStack {
                Color.black
                ForEach(pack.tiles.filter { abs($0.centerX - ux) < reach && abs($0.centerY - uy) < reach }, id: \.file) { t in
                    if let img = OfflinePackStore.shared.image(t) {
                        Image(uiImage: img)
                            .resizable()
                            .frame(width: t.size * s / t.pointsPerUnit, height: t.size * s / t.pointsPerUnit)
                            .position(x: mid.x + (t.centerX - ux) * s, y: mid.y + (t.centerY - uy) * s)
                    }
                }
                Canvas { ctx, _ in
                    var path = Path()
                    for (i, p) in points.enumerated() {
                        let q = Mercator.screen(lat: p[0], lng: p[1], centerLat: here.latitude, centerLng: here.longitude,
                                                at: mid, pointsPerUnit: s)
                        if i == 0 { path.move(to: q) } else { path.addLine(to: q) }
                    }
                    ctx.stroke(path, with: .color(Theme.accent), style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round))
                }
                Image(systemName: "location.north.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(.white)
                    .shadow(radius: 4)
                    .rotationEffect(.degrees((fix?.course ?? -1) >= 0 ? fix!.course : 0))
                    .position(mid)
            }
            .clipped()
        }
        .ignoresSafeArea()
        .accessibilityLabel("Offline map")
    }
}

/// Briefing row: save this route's map for no-signal roads.
struct OfflinePackRow: View {
    let route: SavedRoute
    @State private var store = OfflinePackStore.shared

    var body: some View {
        let key = OfflinePackStore.key(for: route)
        let pack = store.pack(for: route)
        Section {
            if store.downloading.contains(key) {
                HStack {
                    ProgressView(value: store.progress[key] ?? 0)
                    Text("Saving map…").font(.footnote).foregroundStyle(.secondary)
                }
            } else if let pack, pack.hasMap {
                Label("Offline map saved (\(pack.tiles.count) sections)", systemImage: "checkmark.icloud")
                    .foregroundStyle(.green)
                Button("Delete offline map", role: .destructive) { store.deleteMap(key) }
            } else {
                Button {
                    Task { await store.downloadMap(for: route) }
                } label: {
                    Label("Download offline map", systemImage: "arrow.down.circle")
                }
                .accessibilityIdentifier("downloadOfflineMap")
            }
        } header: {
            Text("No signal?")
        } footer: {
            Text(pack == nil
                 ? "Twisties often have no signal. Download the map here before you go; the run, corner call-outs and cameras then work with none."
                 : "The route, corners and call-outs are saved on this phone, so this run arms with no signal.")
        }
    }
}

/// You › Offline maps: what's saved and how much room it takes.
struct OfflineMapsScreen: View {
    @State private var store = OfflinePackStore.shared

    var body: some View {
        List {
            let packs = store.downloaded()
            if packs.isEmpty {
                Text("No offline maps yet. Open a route in Twisties and tap Download offline map.")
                    .foregroundStyle(.secondary)
            }
            ForEach(packs, id: \.pack.key) { p in
                VStack(alignment: .leading, spacing: 2) {
                    Text(p.pack.routeName).font(.headline)
                    Text("\(p.pack.tiles.count) map sections · \(ByteCountFormatter.string(fromByteCount: Int64(p.bytes), countStyle: .file)) · saved \(p.pack.savedAt.formatted(date: .abbreviated, time: .omitted))")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .swipeActions { Button("Delete", role: .destructive) { store.deleteMap(p.pack.key) } }
            }
        }
        .appBackground()
        .navigationTitle("Offline maps")
    }
}
