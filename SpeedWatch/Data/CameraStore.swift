import CoreLocation
import Foundation
import Observation
import os

@Observable
final class CameraStore {
    static let shared = CameraStore()

    private(set) var cameras: [Camera] = []
    private(set) var dataVersion: String?

    @ObservationIgnored private var index: [String: Camera] = [:]
    @ObservationIgnored private let log = Logger(subsystem: "SpeedWatch", category: "CameraStore")

    private init(bundle: Bundle = .main) {
        load(from: bundle)
    }

    /// A store seeded with in-memory cameras, for previews and tests.
    init(cameras: [Camera], dataVersion: String? = "preview") {
        self.cameras = cameras
        self.dataVersion = dataVersion
        self.index = Dictionary(cameras.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    var byDistrict: [Int: [Camera]] {
        Dictionary(grouping: cameras, by: \.district)
    }

    func camera(id: String) -> Camera? { index[id] }

    /// Closest camera with any enforcement zone within `meters` of `coordinate`.
    /// The nearest camera the car hasn't driven past yet, for the car's screens.
    func nearestAhead(of l: CLLocation, within meters: CLLocationDistance) -> Camera? {
        cameras
            .map { ($0, $0.distance(from: l.coordinate)) }
            .filter { $0.1 <= meters && !Self.isPassed(l, lat: $0.0.lat, lng: $0.0.lng, meters: $0.1) }
            .min { $0.1 < $1.1 }?
            .0
    }

    /// Moving, and the camera is well behind. Not known while stopped, so it stays shown.
    static func isPassed(_ l: CLLocation, lat: Double, lng: Double, meters: CLLocationDistance) -> Bool {
        guard l.speed > 2, l.course >= 0, meters > 60 else { return false }
        let b = HazardAlertEngine.bearing(l.coordinate.latitude, l.coordinate.longitude, lat, lng)
        return abs((b - l.course + 540).truncatingRemainder(dividingBy: 360) - 180) > 100
    }

    func nearest(to coordinate: CLLocationCoordinate2D, within meters: CLLocationDistance) -> Camera? {
        cameras
            .map { ($0, $0.distance(from: coordinate)) }
            .filter { $0.1 <= meters }
            .min { $0.1 < $1.1 }?
            .0
    }

    private func load(from bundle: Bundle) {
        guard let url = bundle.url(forResource: "cameras", withExtension: "json") else {
            log.error("cameras.json missing from bundle")
            return
        }
        do {
            let file = try JSONDecoder().decode(CameraFile.self, from: Data(contentsOf: url))
            var kept: [Camera] = []
            for (i, entry) in file.cameras.enumerated() {
                guard let cam = entry.camera else {
                    log.warning("Skipping record \(i): \(entry.error ?? "decode failed", privacy: .public)")
                    continue
                }
                let dropped = cam.zones.count - cam.validZones.count
                if dropped > 0 {
                    log.warning("\(cam.id, privacy: .public): ignoring \(dropped) zone(s) with fewer than two points")
                }
                guard !cam.validZones.isEmpty else {
                    log.warning("Skipping \(cam.id, privacy: .public): no zone has two or more points")
                    continue
                }
                kept.append(cam)
            }
            cameras = kept
            dataVersion = file.version
            index = Dictionary(kept.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            log.info("Loaded \(kept.count) of \(file.cameras.count) cameras (data \(file.version ?? "?", privacy: .public))")
        } catch {
            log.error("Failed to decode cameras.json: \(error.localizedDescription, privacy: .public)")
        }
    }
}

/// Top-level shape written by tools/build_cameras.py.
private struct CameraFile: Decodable {
    let version: String?
    let cameras: [LossyCamera]
}

/// Decodes one record without failing the whole file.
private struct LossyCamera: Decodable {
    let camera: Camera?
    let error: String?

    init(from decoder: Decoder) throws {
        do {
            camera = try Camera(from: decoder)
            error = nil
        } catch {
            camera = nil
            self.error = String(describing: error)
        }
    }
}
