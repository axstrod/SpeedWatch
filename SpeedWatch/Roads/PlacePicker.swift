import CoreLocation
import MapKit
import SwiftUI

/// Pick a town, park or address to look for roads around.
struct PlacePicker: View {
    var pick: (String, CLLocationCoordinate2D) -> Void
    @State private var text = ""
    @State private var results: [MKMapItem] = []
    @State private var message = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(results, id: \.self) { item in
                    Button {
                        pick(item.placemark.locality ?? item.name ?? text, item.placemark.coordinate)
                        dismiss()
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.name ?? "Place").font(.headline).foregroundStyle(.primary)
                            Text([item.placemark.locality, item.placemark.administrativeArea].compactMap { $0 }.joined(separator: ", "))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                if !message.isEmpty { Text(message).font(.subheadline).foregroundStyle(.secondary) }
            }
            .appBackground()
            .searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Town, park or ZIP code")
            .onSubmit(of: .search) { Task { await search() } }
            .navigationTitle("Look somewhere else")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }

    private func search() async {
        let req = MKLocalSearch.Request()
        req.naturalLanguageQuery = text
        // Roads cover the US, so look there first wherever the phone is.
        req.region = MKCoordinateRegion(center: .init(latitude: 39.5, longitude: -98.4), span: .init(latitudeDelta: 40, longitudeDelta: 60))
        let found = (try? await MKLocalSearch(request: req).start())?.mapItems ?? []
        results = found.filter { $0.placemark.isoCountryCode == "US" }
        message = results.isEmpty ? "No US place found for that." : ""
    }
}
