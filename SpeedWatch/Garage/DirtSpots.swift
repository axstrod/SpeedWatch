import CoreLocation
import MapKit
import SwiftUI

/// A legal place to ride or wheel: an OHV park, motocross track or open area.
struct DirtSpot: Codable, Identifiable, Hashable {
    let id: String
    var name: String
    var town: String
    var region: String
    var lat: Double
    var lng: Double
    /// dirtbike, atv, sxs, truck
    var vehicles: [String]
    /// mx, jumps, trails, hillclimb, 4x4, dunes, open, rock
    var features: [String]
    var note: String
    var url: String

    var coordinate: CLLocationCoordinate2D { .init(latitude: lat, longitude: lng) }

    static func vehicleLabel(_ v: String) -> String {
        switch v { case "dirtbike": "Dirt bike"; case "atv": "ATV"; case "sxs": "Side-by-side"; case "truck": "Truck / 4x4"; default: v }
    }
    static func featureLabel(_ f: String) -> String {
        switch f {
        case "mx": "MX track"; case "jumps": "Jumps"; case "trails": "Trails"; case "hillclimb": "Hill climbs"
        case "4x4": "4x4 course"; case "dunes": "Dunes"; case "open": "Open riding"; case "rock": "Rock crawling"
        default: f.capitalized
        }
    }
}

enum DirtCatalog {
    struct File: Codable { var source: String; var asOf: String; var places: [DirtSpot] }
    static let all: [DirtSpot] = load()

    static func load(bundle: Bundle = .main) -> [DirtSpot] {
        guard let url = bundle.url(forResource: "dirt.california", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let f = try? JSONDecoder().decode(File.self, from: data) else { return [] }
        return f.places
    }

    /// Spots that allow the vehicle and have the feature (nil = any), nearest first.
    static func filter(_ spots: [DirtSpot], vehicle: String?, feature: String?, near: CLLocationCoordinate2D?) -> [DirtSpot] {
        let f = spots.filter { s in
            (vehicle.map { s.vehicles.contains($0) } ?? true) && (feature.map { s.features.contains($0) } ?? true)
        }
        guard let near else { return f }
        let here = CLLocation(latitude: near.latitude, longitude: near.longitude)
        return f.sorted {
            here.distance(from: CLLocation(latitude: $0.lat, longitude: $0.lng)) < here.distance(from: CLLocation(latitude: $1.lat, longitude: $1.lng))
        }
    }
}

/// Dirt: legal OHV parks, motocross tracks and truck areas near you.
struct DirtScreen: View {
    @AppStorage("dirtVehicle") private var vehicle = "dirtbike"
    @State private var feature: String?
    @State private var selected: DirtSpot?

    private var here: CLLocationCoordinate2D? { AppModel.shared.trip.location.fix?.coordinate }
    private var spots: [DirtSpot] { DirtCatalog.filter(DirtCatalog.all, vehicle: vehicle, feature: feature, near: here) }

    var body: some View {
        List {
            Section {
                NavigationLink { OffroadMapScreen() } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Off-road map (beta)").font(.headline)
                            Text("Legal Forest Service and BLM routes for your vehicle, Green / Yellow / Red.").font(.caption).foregroundStyle(.secondary)
                        }
                    } icon: { Image(systemName: "map.fill").foregroundStyle(Theme.accent) }
                }
                .accessibilityIdentifier("offroadMap")
            }
            Section {
                Picker("I ride", selection: $vehicle) {
                    ForEach(["dirtbike", "atv", "sxs", "truck"], id: \.self) { Text(DirtSpot.vehicleLabel($0)).tag($0) }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("dirtVehicle")
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        chip(nil, "All")
                        ForEach(["mx", "jumps", "trails", "hillclimb", "4x4", "dunes", "rock"], id: \.self) { chip($0, DirtSpot.featureLabel($0)) }
                    }
                }
                Map {
                    ForEach(spots) { s in
                        Marker(s.name, systemImage: s.features.contains("mx") ? "flag.checkered" : "mountain.2.fill", coordinate: s.coordinate)
                            .tint(.orange)
                    }
                    UserAnnotation()
                }
                .mapStyle(.hybrid(elevation: .realistic))
                .frame(height: 240)
                .listRowInsets(EdgeInsets())
            }
            Section(spots.isEmpty ? "Nothing matches" : "\(spots.count) places") {
                ForEach(spots) { s in
                    NavigationLink { DirtSpotDetail(spot: s) } label: { row(s) }
                }
            }
            Section {
                NavigationLink { OffroadScreen() } label: { Label("Off-road mode: AIR TIME!", systemImage: "arrow.up.forward.circle.fill") }
            } footer: {
                Text("Every place here is legal to ride: state vehicular recreation areas, federal open areas and motocross tracks. Street jumps aren't listed: getting air on public roads is illegal and has killed riders. Hours, fees and closures change; check the official site before you go.")
            }
        }
        .appBackground()
        .navigationTitle("Dirt")
    }

    private func chip(_ f: String?, _ label: String) -> some View {
        Button { feature = f } label: {
            Text(label).font(.caption.weight(.semibold))
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(feature == f ? Theme.accent : Color.secondary.opacity(0.2), in: Capsule())
                .foregroundStyle(feature == f ? .black : .primary)
        }
        .buttonStyle(.plain)
    }

    private func row(_ s: DirtSpot) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(s.name).font(.subheadline.weight(.semibold))
                Spacer()
                if let h = here {
                    Text(Units.distance(CLLocation(latitude: h.latitude, longitude: h.longitude).distance(from: CLLocation(latitude: s.lat, longitude: s.lng))))
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            Text("\(s.town) · " + s.features.prefix(4).map(DirtSpot.featureLabel).joined(separator: " · "))
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct DirtSpotDetail: View {
    let spot: DirtSpot

    var body: some View {
        List {
            Section {
                Map {
                    Marker(spot.name, systemImage: "flag.checkered", coordinate: spot.coordinate).tint(.orange)
                }
                .mapStyle(.hybrid(elevation: .realistic))
                .frame(height: 220)
                .listRowInsets(EdgeInsets())
                VStack(alignment: .leading, spacing: 8) {
                    Text("\(spot.town) · \(spot.region)").font(.caption).foregroundStyle(.secondary)
                    Text(spot.note).font(.subheadline)
                    Text("Vehicles: " + spot.vehicles.map(DirtSpot.vehicleLabel).joined(separator: ", ")).font(.caption)
                    Text("Features: " + spot.features.map(DirtSpot.featureLabel).joined(separator: ", ")).font(.caption)
                }
            }
            Section {
                Button { AppRouter.shared.drive(to: spot.coordinate, name: spot.name) } label: {
                    Label("Route there", systemImage: "car.fill")
                }
                if let u = URL(string: spot.url) {
                    Link(destination: u) { Label("Official info, hours and fees", systemImage: "safari") }
                }
            } footer: {
                Text("Location is the approximate entrance. California OHVs need a green or red sticker; bring a spark arrestor and a helmet.")
            }
        }
        .appBackground()
        .navigationTitle(spot.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}
