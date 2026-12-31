import CoreLocation
import StoreKit
import SwiftUI
import WidgetKit

/// The closest good road to you, on the Home Screen, in StandBy and next to
/// the CarPlay Dashboard (iOS 26). Works without a CarPlay app or approval.
struct NearbyRoadWidget: Widget {
    /// The app reloads this kind as you drive (WidgetRefresh).
    static let kind = "nearbyRoad"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: NearbyRoadProvider()) { e in
            NearbyRoadCard(content: e.content)
                .containerBackground(for: .widget) { Color(red: 0.07, green: 0.08, blue: 0.10) }
        }
        .configurationDisplayName("Good road nearby")
        .description("The closest CurveCrew road and how far it is. Also works in CarPlay.")
        .supportedFamilies([.systemSmall])
    }
}

struct NearbyRoadEntry: TimelineEntry {
    var date: Date
    var content: NearbyRoadCard.Content
}

struct NearbyRoadProvider: TimelineProvider {
    static var sample: NearbyRoadCard.Content {
        .road(NearestRoad(road: WidgetRoad(id: "h9", name: "Highway 9", kind: "Twisty", miles: 27, free: true, ends: []),
                          away: 4.2, direction: "SW"))
    }

    func placeholder(in context: Context) -> NearbyRoadEntry { .init(date: .now, content: Self.sample) }

    func getSnapshot(in context: Context, completion: @escaping (NearbyRoadEntry) -> Void) {
        if context.isPreview { return completion(placeholder(in: context)) }
        Task { completion(await Self.entry()) }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<NearbyRoadEntry>) -> Void) {
        Task {
            let e = await Self.entry()
            completion(Timeline(entries: [e], policy: .after(e.date.addingTimeInterval(20 * 60))))
        }
    }

    private static func entry() async -> NearbyRoadEntry {
        guard let here = await WidgetLocation().fix() else { return .init(date: .now, content: .noLocation) }
        let near = NearestRoad.pick(NearestRoad.load(), lat: here.latitude, lng: here.longitude, premium: await isPremium())
        return .init(date: .now, content: near.map { .road($0) } ?? .noneNear)
    }

    /// Asks Apple directly, like the app does; without Premium the widget sticks to the free roads.
    private static func isPremium() async -> Bool {
        for await r in StoreKit.Transaction.currentEntitlements {
            if case .verified(let t) = r, t.revocationDate == nil,
               t.productID.hasPrefix("com.axstrod.CurveCrew.premium.") { return true }
        }
        return false
    }
}

/// One rough fix, or a recent one. The location never leaves the phone.
@MainActor
final class WidgetLocation: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var waiting: CheckedContinuation<CLLocation?, Never>?
    private static let latKey = "lastLat", lngKey = "lastLng", dateKey = "lastDate"

    func fix() async -> CLLocationCoordinate2D? {
        guard manager.isAuthorizedForWidgetUpdates else { return nil }
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
        var l = manager.location.flatMap { -$0.timestamp.timeIntervalSinceNow < 120 ? $0 : nil }
        if l == nil {
            l = await withCheckedContinuation { c in
                waiting = c
                manager.requestLocation()
                Task { try? await Task.sleep(for: .seconds(8)); self.finish(nil) }
            }
        }
        let d = UserDefaults.standard
        if let l {
            d.set(l.coordinate.latitude, forKey: Self.latKey)
            d.set(l.coordinate.longitude, forKey: Self.lngKey)
            d.set(l.timestamp, forKey: Self.dateKey)
            return l.coordinate
        }
        // iOS stops giving a widget your location after it's been off screen a while.
        guard let at = d.object(forKey: Self.dateKey) as? Date, -at.timeIntervalSinceNow < 30 * 60 else { return nil }
        return .init(latitude: d.double(forKey: Self.latKey), longitude: d.double(forKey: Self.lngKey))
    }

    private func finish(_ l: CLLocation?) {
        waiting?.resume(returning: l)
        waiting = nil
    }

    nonisolated func locationManager(_ m: CLLocationManager, didUpdateLocations locs: [CLLocation]) {
        let l = locs.last
        Task { @MainActor in self.finish(l) }
    }

    nonisolated func locationManager(_ m: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in self.finish(nil) }
    }
}
