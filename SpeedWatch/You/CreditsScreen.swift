import SwiftUI

/// One row, "Credits", kept apart from everything else. Opens the page that names
/// every data source. OpenStreetMap is named on the row itself because its license
/// wants the credit where the map data is used.
struct CreditBar: View {
    @State private var open = false

    var body: some View {
        Button { open = true } label: {
            HStack(spacing: 10) {
                Image(systemName: "info.circle").foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Credits").font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                    Text(DataCredits.short).font(.caption2).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("creditBar")
        .sheet(isPresented: $open) { CreditsScreen() }
    }
}

/// Every source of map, road, sign and weather data in the app.
struct CreditsScreen: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(DataCredits.groups) { g in
                    Section(g.title) {
                        ForEach(g.sources) { s in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(s.name).font(.subheadline.weight(.semibold))
                                Text(s.what).font(.caption).foregroundStyle(.secondary)
                                if let link = s.link { Link(link.title, destination: link.url).font(.caption) }
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }
                Section {
                    Text("We changed the records to fit the app: working signs and signals only, merged and rounded. They can be missing, old or wrong, so always follow the real signs. None of these sources endorse CurveCrew.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .appBackground()
            .navigationTitle("Credits")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

/// Credit for the open data the app is built on (OpenStreetMap's license requires it).
/// A new data source gets a line here before it ships.
enum DataCredits {
    struct Source: Identifiable {
        var name, what: String
        var link: (title: String, url: URL)?
        var id: String { name + what }
    }
    struct Group: Identifiable {
        var title: String
        var sources: [Source]
        var id: String { title }
    }

    static let short = "© OpenStreetMap contributors, cities and more"
    static let osm = URL(string: "https://www.openstreetmap.org/copyright")!
    static let ccBy = URL(string: "https://creativecommons.org/licenses/by/4.0/")!

    static let ccBySa = URL(string: "https://creativecommons.org/licenses/by-sa/3.0/us/")!
    static let sonoma = URL(string: "https://socogis.sonomacounty.ca.gov/map/rest/services/TPWPublic/Signage_All/FeatureServer")!

    static let groups = [
        Group(title: "Community map", sources: [
            Source(name: "© OpenStreetMap contributors",
                   what: "Road and trail lines, speed limits, and stop signs, yield signs, traffic lights and crossings added by volunteers. Open Database License.",
                   link: ("Copyright and license", osm)),
        ]),
        Group(title: "Traffic signs and signals", sources: [
            Source(name: "City of San José", what: "Stop-controlled intersections, traffic lights, beacons, speed cameras and school zones."),
            Source(name: "City and County of San Francisco", what: "Stop signs, traffic lights, beacons and your-speed signs."),
            Source(name: "City of Mountain View", what: "Stop, yield and warning signs, and traffic lights."),
            Source(name: "City of Cupertino", what: "Stop, yield and warning signs, traffic lights, pedestrian signals, beacons and speed bumps."),
            Source(name: "City of Campbell", what: "Stop, yield and warning signs, traffic lights, beacons, HAWK crossings and your-speed signs."),
            Source(name: "City of San Ramon", what: "Stop, yield and warning signs, traffic lights, beacons and your-speed signs."),
            Source(name: "City of Oakland", what: "Traffic lights, beacons, HAWK crossings and your-speed signs."),
            Source(name: "County of Sonoma", what: "Stop, yield and warning signs, from Signage_All. Converted, with duplicates and unverified records removed. CC BY-SA 3.0 US.",
                   link: ("Original data", sonoma)),
            Source(name: "County of Sonoma, license", what: "The adapted sign records are shared under the same license.",
                   link: ("CC BY-SA 3.0 US", ccBySa)),
            Source(name: "County of Sonoma, signals", what: "Traffic lights."),
            Source(name: "California Department of Transportation (Caltrans)", what: "Traffic lights, beacons and stops on state highways. CC BY 4.0, adapted.",
                   link: ("CC BY 4.0", ccBy)),
        ]),
        Group(title: "FasTrak tolls", sources: [
            Source(name: "California Department of Transportation (Caltrans)", what: "Where the toll bridges, express lanes and toll roads run. CC BY 4.0, adapted.",
                   link: ("CC BY 4.0", ccBy)),
            Source(name: "Metropolitan Transportation Commission and the toll operators", what: "Prices, hours and carpool rules, from their public pages. CurveCrew is not affiliated with FasTrak."),
        ]),
        Group(title: "Backroads across the US", sources: [
            Source(name: "US Census Bureau", what: "Road lines and names, from TIGER/Line® Shapefiles, 2026 and 2025."),
            Source(name: "Federal Highway Administration", what: "Road surface, traffic counts, posted limits and who owns the road (HPMS, 2024)."),
            Source(name: "US Forest Service", what: "Forest roads: surface, seasons and public access."),
            Source(name: "Bureau of Land Management", what: "Public roads on BLM land."),
            Source(name: "US Geological Survey", what: "Elevation, place names, parks and boundaries, and park roads."),
            Source(name: "© ESA WorldCover project 2021", what: "Forest, farmland and towns. Contains modified Copernicus Sentinel data (2021) processed by the ESA WorldCover consortium. CC BY 4.0, adapted.",
                   link: ("CC BY 4.0", ccBy)),
        ]),
        Group(title: "Bike and dirt trails", sources: [
            Source(name: "© OpenStreetMap contributors, trails", what: "Trail lines, names, difficulty and bike access across California. The app's trail list is shared under the same Open Database License.",
                   link: ("Copyright and license", osm)),
            Source(name: "US Forest Service, trails", what: "Trails open to bikes, and the motor vehicle use maps for dirt bikes."),
            Source(name: "Bureau of Land Management, trails", what: "Trails open to bikes and dirt bikes on BLM land."),
        ]),
        Group(title: "Weather, closures and elevation", sources: [
            Source(name: "National Weather Service", what: "Forecasts, and the weather during your drives."),
            Source(name: "Caltrans", what: "Road closures and chain controls."),
            Source(name: "Open-Meteo (Copernicus DEM) and USGS", what: "Elevation."),
            Source(name: "USGS and USDA (NAIP)", what: "The aerial photo under the Sim drives demo."),
        ]),
        Group(title: "3D cars", sources: [
            Source(name: "\u{201C}Car Concept\u{201D} by Eric Chadwick, Darmstadt Graphics Group GmbH",
                   what: "The sample car, from a public domain model by Unity Fan. We removed the logos and extra colors and made the pictures smaller. CC BY 4.0.",
                   link: ("CC BY 4.0", ccBy)),
            Source(name: "Poly Haven", what: "The real places around the car: photos by its artists, public domain (CC0)."),
            Source(name: "three.js and meshoptimizer", what: "The 3D drawing. MIT License, © three.js authors and Arseny Kapoulkine."),
        ]),
    ]
}
