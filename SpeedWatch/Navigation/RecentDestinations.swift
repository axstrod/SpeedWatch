import CoreLocation
import Foundation
import MapKit

/// The last few places you navigated to, for one-tap "Go" in Where to?.
struct RecentDestination: Codable, Equatable, Identifiable {
    var name: String
    var lat: Double
    var lng: Double
    var id: String { String(format: "%.5f,%.5f", lat, lng) }
    var coordinate: CLLocationCoordinate2D { .init(latitude: lat, longitude: lng) }
}

enum RecentDestinations {
    static let key = "recentDestinations"
    static let limit = 6

    static func load(_ defaults: UserDefaults = .standard) -> [RecentDestination] {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode([RecentDestination].self, from: $0) } ?? []
    }

    /// Newest first; the same place (within about 50 m) moves to the top instead of repeating.
    static func adding(_ d: RecentDestination, to list: [RecentDestination]) -> [RecentDestination] {
        let rest = list.filter {
            TripRecorder.metres($0.lat, $0.lng, d.lat, d.lng) > 50
        }
        return Array(([d] + rest).prefix(limit))
    }

    static func record(_ item: MKMapItem, defaults: UserDefaults = .standard) {
        let c = item.placemark.coordinate
        let name = item.name ?? item.placemark.title ?? CoordinateParser.format(c)
        let list = adding(RecentDestination(name: name, lat: c.latitude, lng: c.longitude), to: load(defaults))
        defaults.set(try? JSONEncoder().encode(list), forKey: key)
    }

    static func remove(_ d: RecentDestination, defaults: UserDefaults = .standard) {
        let list = load(defaults).filter { $0 != d }
        defaults.set(try? JSONEncoder().encode(list), forKey: key)
    }
}
