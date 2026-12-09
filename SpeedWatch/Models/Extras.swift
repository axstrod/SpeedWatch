import CoreLocation
import Foundation
import os

/// Red-light camera at an intersection.
struct RedLightCamera: Codable, Identifiable, Hashable {
    var id: String
    var type: String?
    var name: String
    var direction: String?
    var district: String?
    var lat: Double
    var lng: Double
    var coordinate: CLLocationCoordinate2D { .init(latitude: lat, longitude: lng) }
}

/// A school; the school zone is the road within 500 ft of it.
struct School: Codable, Hashable, Identifiable {
    var name: String
    var kind: String?
    var lat: Double
    var lng: Double
    var acres: Double?
    /// Rough campus radius in metres (a circle with the campus's area).
    var campusRadiusM: Double { min(250, sqrt(max(0, acres ?? 0) * 4046.86 / .pi)) }
    var id: String { String(format: "%@@%.5f,%.5f", name, lat, lng) }
    var coordinate: CLLocationCoordinate2D { .init(latitude: lat, longitude: lng) }
}

/// Bundled red-light cameras and schools (extras.json). Empty if the file is absent.
final class ExtrasStore {
    static let shared = ExtrasStore()

    let redLights: [RedLightCamera]
    let schools: [School]
    let version: String?

    private struct File: Decodable {
        var version: String?
        var redLightCameras: [Lossy<RedLightCamera>]?
        var schools: [Lossy<School>]?
    }
    private struct Lossy<T: Decodable>: Decodable {
        var value: T?
        init(from d: Decoder) throws { value = try? T(from: d) }
    }

    init(redLights: [RedLightCamera], schools: [School], version: String? = "preview") {
        self.redLights = redLights; self.schools = schools; self.version = version
    }

    private convenience init(bundle: Bundle = .main) {
        guard let url = bundle.url(forResource: "extras", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let file = try? JSONDecoder().decode(File.self, from: data) else {
            self.init(redLights: [], schools: [], version: nil)
            return
        }
        let red = (file.redLightCameras ?? []).compactMap(\.value)
        // School-zone limits are for K–12 schools, not colleges.
        let schools = (file.schools ?? []).compactMap(\.value)
            .filter { !["College", "University"].contains($0.kind ?? "") }
        Logger(subsystem: "SpeedWatch", category: "Extras")
            .info("extras: \(red.count) red-light cameras, \(schools.count) schools")
        self.init(redLights: red, schools: schools, version: file.version)
    }
}
