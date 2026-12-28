import SwiftUI

/// Garage section for the car-culture tools.
struct CarCultureSection: View {
    var builds: BuildStore = .shared
    var spots: SpotStore = .shared

    var body: some View {
        let _ = crashCount("culture rows")
        Section {
            NavigationLink { BuildsScreen() } label: {
                row("doc.text.fill", "Builds & tunes",
                    builds.builds.isEmpty ? "Your build sheet and ECU tune. Share it, see other people's cars."
                        : "\(builds.builds.count) build sheet\(builds.builds.count == 1 ? "" : "s") · see what others are running")
            }
            .accessibilityIdentifier("garageBuilds")
            NavigationLink { SpottingScreen() } label: {
                row("camera.viewfinder", "Car spotting",
                    spots.cars.isEmpty ? "Snap a car, get its name. Rare ones score more."
                        : "\(spots.cars.count) spotted · \(spots.score.points.formatted()) points")
            }
            .accessibilityIdentifier("garageSpotting")
            NavigationLink { PhotoStudioScreen() } label: {
                row("camera.aperture", "Photo studio", "Golden-hour timing, shoot spots, clean backdrops.")
            }
            .accessibilityIdentifier("garageStudio")
            NavigationLink { ParkingScreen() } label: { ParkingGarageCard() }
                .accessibilityIdentifier("garageParking")
        } header: {
            Text("Car culture")
        }
    }

    private func row(_ icon: String, _ title: String, _ sub: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.title2).foregroundStyle(Theme.accent).frame(width: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(sub).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// Meets tab row for the calendar: the next thing on.
struct ShowCalendarCard: View {
    var store: ShowStore = .shared

    var body: some View {
        let next = store.upcoming(days: 30).first
        HStack(spacing: 12) {
            Image(systemName: "calendar").font(.title2).foregroundStyle(Theme.accent).frame(width: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text("Shows, Cars & Coffee, track days").font(.headline)
                if let n = next {
                    Text("Next: \(n.show.name), \(ShowCalendarScreen.dayHeader(n.start))")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                } else {
                    Text("Bay Area calendar").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}

extension BuildSheet {
    /// Example sheet for previews and CI screenshots.
    static var demo: BuildSheet {
        var b = BuildSheet()
        b.title = "Street/track FK8"
        b.year = 2019; b.make = "Honda"; b.model = "Civic Type R"; b.scene = "jdm"
        b.specs = BuildSpecs(engine: "K20C1 2.0L I4", aspiration: "Turbo", drivetrain: "FWD", transmission: "6MT, helical LSD",
                             weightLb: 3117, stockHP: 306, stockTQ: 295, whp: 368, wtq: 381, dyno: "Dynojet, SAE, 91 + E30",
                             wheels: "Titan7 T-S5 18x9.5 +45", tires: "Yokohama A052 265/35R18")
        b.mods = [
            BuildMod(category: .intake, part: "Turbo inlet pipe", brand: "PRL", price: 329),
            BuildMod(category: .forcedInduction, part: "Intercooler", brand: "PRL", price: 1199),
            BuildMod(category: .exhaust, part: "3\" downpipe (race)", brand: "27WON", price: 649),
            BuildMod(category: .fuel, part: "Flex fuel kit", brand: "Hondata", price: 695),
            BuildMod(category: .suspension, part: "Coilovers", brand: "Ohlins Road & Track", price: 2899),
            BuildMod(category: .brakes, part: "Pads, front", brand: "Hawk DTC-60", price: 259),
            BuildMod(category: .wheelsTires, part: "T-S5 18x9.5", brand: "Titan7", price: 1880),
            BuildMod(category: .safety, part: "Fixed-back seat", brand: "Bride Zeta IV", price: 1650),
        ]
        b.tune = TuneSheet(tuner: "Ktuned (pro tune)", platform: "Hondata", mapName: "custom E30 v4", stage: "Stage 2", fuel: "E30",
                           boostPsi: 24.5, revLimit: 7200, afrTarget: "11.8 WOT", timing: "",
                           features: ["Launch control", "Flat-foot shift", "Boost by gear", "Flex fuel"],
                           use: .track, carbEO: "", notes: "Race downpipe: track car, trailered to Thunderhill.")
        b.story = "Bought it stock in 2021. Track days at Thunderhill and Laguna since. Next: oil cooler and a bigger turbo."
        return b
    }
}
