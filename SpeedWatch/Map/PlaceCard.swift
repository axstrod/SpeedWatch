import MapKit
import SwiftUI

/// Shown over the Drive map's controls when you tap a named place (shop,
/// restaurant, park…): what it is, how far away, and a button to drive there.
struct PlaceCard: View {
    let place: MapFeature
    /// Your position, for the distance. Nil until there's a GPS fix.
    let from: CLLocation?
    let isRouting: Bool
    var onDrive: (MKMapItem) -> Void
    var onClose: () -> Void
    /// Apple's full record (address, entrance). Drive works without it, so a
    /// slow connection never holds the button up.
    @State private var item: MKMapItem?

    private var name: String { place.title ?? item?.name ?? "This place" }

    private var detail: String? {
        let distance = from.map {
            RouteProgress.shortDistance($0.distance(from: CLLocation(latitude: place.coordinate.latitude,
                                                                     longitude: place.coordinate.longitude))) + " away"
        }
        let parts = [distance, item?.placemark.title].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// The name and spot on the map, for when Apple's record hasn't loaded.
    private var fallback: MKMapItem {
        let i = MKMapItem(placemark: MKPlacemark(coordinate: place.coordinate))
        i.name = name
        return i
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.headline).lineLimit(2)
                        .accessibilityIdentifier("placeName")
                    if let detail {
                        Text(detail).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark.circle.fill").font(.title2).foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")
            }
            Button { onDrive(item ?? fallback) } label: {
                Group {
                    if isRouting {
                        ProgressView().tint(.black)
                    } else {
                        Label("Drive", systemImage: "arrow.triangle.turn.up.right.diamond.fill")
                    }
                }
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 48)
                .foregroundStyle(.black)
                .background(Theme.accent, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(isRouting)
            .accessibilityLabel("Drive to \(name)")
            .accessibilityIdentifier("driveToPlace")
        }
        .padding(16)
        .dashPanel(radius: 20)
        .padding(.horizontal)
        .task(id: place) {
            item = nil
            let found = try? await MKMapItemRequest(feature: place).mapItem
            if !Task.isCancelled { item = found }
        }
    }
}
