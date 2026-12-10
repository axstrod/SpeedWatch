import SwiftUI

/// The car scenes a driver identifies with. Picking one or more tailors the
/// app: meets for your scene come first, the drive picker leads with the kind
/// of road your scene likes, and the home cards speak your language.
enum CarScene: String, CaseIterable, Identifiable, Codable {
    case jdm, euro, muscle, exotics, trucks, bikes, canyon, classics
    var id: Self { self }

    var title: String {
        switch self {
        case .jdm: "JDM & tuners"
        case .euro: "Euro"
        case .muscle: "Muscle & American"
        case .exotics: "Exotics & supercars"
        case .trucks: "Trucks & off-road"
        case .bikes: "Motorcycles"
        case .canyon: "Canyon carvers"
        case .classics: "Classics & vintage"
        }
    }

    var short: String {
        switch self {
        case .jdm: "JDM"
        case .euro: "Euro"
        case .muscle: "Muscle"
        case .exotics: "Exotics"
        case .trucks: "Trucks"
        case .bikes: "Bikes"
        case .canyon: "Canyon"
        case .classics: "Classics"
        }
    }

    var example: String {
        switch self {
        case .jdm: "Civics, Supras, WRXs, GT-Rs"
        case .euro: "BMW, Porsche, VW, Audi"
        case .muscle: "Mustangs, Camaros, Hellcats, Corvettes"
        case .exotics: "Ferrari, Lambo, McLaren"
        case .trucks: "Lifted, lowered, overland, Raptors"
        case .bikes: "Sport, naked, adventure, cruisers"
        case .canyon: "Any car, as long as the road bends"
        case .classics: "Air-cooled, chrome bumpers, hot rods"
        }
    }

    var icon: String {
        switch self {
        case .jdm: "bolt.car"
        case .euro: "car.side"
        case .muscle: "flame"
        case .exotics: "sparkles"
        case .trucks: "truck.pickup.side"
        case .bikes: "motorcycle"
        case .canyon: "road.lanes.curved.right"
        case .classics: "clock.arrow.circlepath"
        }
    }

    /// Kinds of drive this scene usually goes looking for, best first.
    var drives: [DriveType] {
        switch self {
        case .jdm: [.tight, .flowing]
        case .euro: [.flowing, .sweepers]
        case .muscle: [.sweepers, .cruise]
        case .exotics: [.sweepers, .climb]
        case .trucks: [.climb, .cruise]
        case .bikes: [.flowing, .tight]
        case .canyon: [.tight, .flowing]
        case .classics: [.cruise, .climb]
        }
    }
}

/// The user's scenes, kept on the phone (UserDefaults, comma separated).
enum MyScenes {
    static let key = "myScenes"
    static let onboardedKey = "sceneOnboarded"

    static func parse(_ raw: String) -> [CarScene] {
        raw.split(separator: ",").compactMap { CarScene(rawValue: String($0)) }
    }

    static func join(_ s: [CarScene]) -> String {
        CarScene.allCases.filter(s.contains).map(\.rawValue).joined(separator: ",")
    }

    static var current: [CarScene] { parse(UserDefaults.standard.string(forKey: key) ?? "") }

    /// How many of `tags` (scene raw values on a meet or road) match `mine`.
    static func overlap(_ tags: [String], _ mine: [CarScene]) -> Int {
        Set(tags).intersection(mine.map(\.rawValue)).count
    }

    /// Drive types ordered for these scenes: ones the scenes like first, in the
    /// order they're liked, then the rest in their normal order.
    static func driveOrder(_ mine: [CarScene]) -> [DriveType] {
        var out: [DriveType] = []
        for rank in 0..<2 { for s in mine where rank < s.drives.count && !out.contains(s.drives[rank]) { out.append(s.drives[rank]) } }
        return out + DriveType.allCases.filter { !out.contains($0) }
    }

    static func suggested(_ mine: [CarScene]) -> Set<DriveType> { Set(mine.flatMap(\.drives)) }
}

/// Tiles for picking scenes. Used by the welcome sheet and You > Your scene.
struct ScenePicker: View {
    @Binding var selection: [CarScene]

    var body: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            ForEach(CarScene.allCases) { s in
                let on = selection.contains(s)
                Button {
                    if on { selection.removeAll { $0 == s } } else { selection.append(s) }
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Image(systemName: s.icon).font(.title2)
                            Spacer()
                            Image(systemName: on ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(on ? Theme.accent : .secondary)
                        }
                        Text(s.title).font(.headline).multilineTextAlignment(.leading)
                        Text(s.example).font(.caption).foregroundStyle(.secondary)
                            .multilineTextAlignment(.leading).lineLimit(2, reservesSpace: true)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(on ? Theme.accent.opacity(0.18) : Theme.panel, in: RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(on ? Theme.accent : Theme.panelStroke, lineWidth: on ? 2 : 1))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityIdentifier("scene-\(s.rawValue)")
            }
        }
    }
}

/// First-launch welcome: what the app does in three lines, then "what's your
/// scene?". Skippable; can be changed any time in You > Your scene.
struct WelcomeSheet: View {
    @AppStorage(MyScenes.key) private var raw = ""
    @AppStorage(MyScenes.onboardedKey) private var onboarded = false
    @State private var picked: [CarScene] = []

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 10) {
                        row("person.3", "Meets", "See if tonight's meet is on, dead or moved, from people who are actually there.")
                        row(SectionName.icon, SectionName.navLabel, "Measured mountain roads, a co-driver that calls the corners, and your best runs.")
                        row("steeringwheel", "Drive", "Navigation that knows where the speed cameras are.")
                    }
                    Text("What's your scene?").font(.title2.bold())
                    Text("Pick as many as you like. We'll put your meets and your kind of roads first.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    ScenePicker(selection: $picked)
                }
                .padding()
            }
            .appBackground()
            .navigationTitle("Welcome to SpeedWatch")
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 8) {
                    Button {
                        raw = MyScenes.join(picked); onboarded = true
                    } label: {
                        Text(picked.isEmpty ? "Skip for now" : "Let's go").font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("welcomeDone")
                }
                .padding()
                .background(.bar)
            }
        }
        .onAppear { picked = MyScenes.parse(raw) }
        .interactiveDismissDisabled()
    }

    private func row(_ icon: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).font(.title3).foregroundStyle(Theme.accent).frame(width: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(text).font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }
}

/// You > Your scene.
struct SceneSettingsView: View {
    @AppStorage(MyScenes.key) private var raw = ""
    @State private var picked: [CarScene] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Meets for your scene show first, and the drive picker leads with the roads your scene likes.")
                    .font(.footnote).foregroundStyle(.secondary)
                ScenePicker(selection: $picked)
            }
            .padding()
        }
        .appBackground()
        .navigationTitle("Your scene")
        .onAppear { picked = MyScenes.parse(raw) }
        .onChange(of: picked) { _, v in raw = MyScenes.join(v) }
    }
}
