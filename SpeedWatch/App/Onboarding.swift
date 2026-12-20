import SwiftUI

/// First launch: four short pages. What the app does, what Premium is (and
/// that it's free right now), why it asks for location, then your scene.
struct WelcomeSheet: View {
    @AppStorage(MyScenes.key) private var raw = ""
    @AppStorage(MyScenes.onboardedKey) private var onboarded = false
    @State private var picked: [CarScene] = []
    @State private var page = 0
    @State private var autoMode = AutoRecordMode.load()
    private let last = 3

    var body: some View {
        NavigationStack {
            TabView(selection: $page) {
                ScrollView { intro.padding() }.tag(0)
                ScrollView { premium.padding() }.tag(1)
                ScrollView { privacy.padding() }.tag(2)
                ScrollView { scene.padding() }.tag(3)
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            .indexViewStyle(.page(backgroundDisplayMode: .always))
            .appBackground()
            .navigationTitle(page == 0 ? "Welcome to SpeedWatch" : "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if page < last {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Skip") { finish() }.accessibilityIdentifier("welcomeSkip")
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button {
                    if page < last { withAnimation { page += 1 } } else { finish() }
                } label: {
                    Text(buttonTitle).font(.headline).frame(maxWidth: .infinity).padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier(page == last ? "welcomeDone" : "welcomeNext")
                .padding()
                .background(.bar)
            }
        }
        .onAppear {
            picked = MyScenes.parse(raw)
            #if DEBUG
            if UserDefaults.standard.object(forKey: "SWWelcomePage") != nil { page = UserDefaults.standard.integer(forKey: "SWWelcomePage") }
            #endif
        }
        .interactiveDismissDisabled()
    }

    private var buttonTitle: String {
        if page < last { return "Next" }
        return picked.isEmpty ? "Skip for now" : "Let's go"
    }

    private func finish() {
        raw = MyScenes.join(picked)
        onboarded = true
    }

    // MARK: Pages

    private var intro: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Built for people who love to drive.").font(.title2.bold())
            Text("Everything here is about the drive itself: the roads, the people and staying out of trouble on the way.")
                .font(.subheadline).foregroundStyle(.secondary)
            row("steeringwheel", "Drive", "Turn-by-turn navigation that knows every speed camera, red-light camera and school zone, and calls out police and cyclists other drivers report.")
            row(SectionName.icon, SectionName.navLabel, "Measured mountain roads with corner counts, live conditions, a co-driver that calls the corners, and your best runs.")
            row("person.3", "Meets", "Cars & Coffee, meets, track days, drift days, autocross, the drag strip and shows across the Bay Area, with a live map of what's on now.")
            row("car.side", "Garage", "Your cars and their specs, the best roads for each one, fuel, builds, and drive history for mileage logs.")
        }
    }

    private var premium: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Image(systemName: "crown.fill").font(.title).foregroundStyle(.orange)
                Text("Premium").font(.title2.bold())
            }
            if Premium.launchFree {
                Text("Free while we launch. Every Premium feature is unlocked for everyone right now, no account or payment needed. When subscriptions start, you'll be asked first. Nothing renews on its own.")
                    .font(.subheadline)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
            } else {
                Text("The core app is free. Premium adds the tools below.").font(.subheadline)
            }
            Text("What Premium adds").font(.headline)
            row("text.bubble", "Describe your drive", "Say what you're after (\"fast and twisty, no traffic, at night\") and get roads that fit, checked against live conditions.")
            row("gauge.with.needle", "Apex coach", "Corner-by-corner coaching, ghost runs and smoothness scores on measured roads.")
            row("gauge.with.dots.needle.67percent", "Cornering coach", "Every corner graded: braking point, throttle and line, with trends across your runs.")
            row("engine.combustion", "OBD-II link", "Live RPM, throttle, boost and coolant from your car on runs and drives.")
            row("map", "Road trip planner", "Trips across California on its best driving roads, with stops and seasonal closures.")
            row("bicycle", "Locals-only trails and rankings", "The full UCSC trail network, trail rankings and ride coaching.")
            Text("Free for everyone, always: drive tracking (automatic or manual) with full stats and history, unlimited cars in your garage, your own car photos, camera alerts, navigation, police and cyclist reports, meets, clubs, car spotting and the road list. No trial that turns into a charge, and no ads.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private var privacy: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Your location stays yours.").font(.title2.bold())
            row("location.fill", "Location", "Used on your phone to warn about cameras ahead and record drives. \"While Using\" is all it needs: drives keep recording and alerts keep talking with the screen off. \"Always\" is asked for only if you turn on automatic drive detection.")
            row("figure.walk.motion", "Motion", "Optional. Lets drives start recording on their own.")
            row("person.crop.circle.badge.checkmark", "Reports are anonymous", "Meet check-ins and road reports never show who sent them. For check-ins the server checks you're there, then throws your position away.")
            row("iphone", "Drives stay on your phone", "Drive history, garage and photos are stored on this phone. Delete your account any time in You.")
            Text("Record drives automatically?").font(.headline).padding(.top, 4)
            ForEach(AutoRecordMode.allCases) { m in
                Button {
                    autoMode = m
                    AppModel.shared.autoDrive.setMode(m)
                } label: {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: autoMode == m ? "largecircle.fill.circle" : "circle")
                            .foregroundStyle(Theme.accent).font(.title3)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(m.title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                            Text(m.detail).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(10)
                    .background(autoMode == m ? Theme.accent.opacity(0.12) : Color.clear, in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(autoMode == m ? .isSelected : [])
                .accessibilityIdentifier("autoMode-\(m.rawValue)")
            }
            Text("Change it any time in Garage › Drives.").font(.caption2).foregroundStyle(.secondary)
        }
    }

    private var scene: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("What's your scene?").font(.title2.bold())
            Text("Pick as many as you like. We'll put your meets and your kind of roads first.")
                .font(.subheadline).foregroundStyle(.secondary)
            ScenePicker(selection: $picked)
        }
    }

    private func row(_ icon: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).font(.title3).foregroundStyle(Theme.accent).frame(width: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(text).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
