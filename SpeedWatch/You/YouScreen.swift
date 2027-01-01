import SwiftUI

/// You tab: drives and history, saved places, the Cameras screen, settings,
/// and plain-language privacy.
struct YouScreen: View {
    var history: HistoryStore = .shared
    var bookmarks: BookmarkStore = .shared
    var cameras: CameraStore = .shared
    @AppStorage("displayMode") private var displayMode: DisplayMode = .dark
    @State private var showAppearance = false
    @AppStorage(SpatialVoice.defaultsKey) private var spatialCoDriver = true
    @AppStorage(MyScenes.key) private var scenesRaw = ""
    @AppStorage(DriveLiveActivity.defaultsKey) private var liveActivity = true
    @AppStorage(Leaderboards.postKey) private var postScores = true
    @AppStorage(AIConsent.defaultsKey) private var aiConsent = ""
    @AppStorage(PhotoCheckChoice.key) private var photoCheck = ""
    var community: Community = .shared
    @State private var review = ReviewStore.shared

    private var header: some View {
        HStack(spacing: 14) {
            Image(systemName: "person.crop.circle.fill")
                .font(.system(size: 44))
                .foregroundStyle(Theme.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text(community.profile.map { "@\($0.handle)" } ?? "Driver").font(.headline)
                Text("Drives and cars stay on this phone unless you post them. Community posts use your account.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }

    var body: some View {
        let _ = crashCount("You")
        NavigationStack {
            List {
                Section {
                    if let p = community.profile {
                        NavigationLink { PersonProfile(user: p.id, handle: p.handle) } label: { header }
                            .accessibilityIdentifier("youProfile")
                        if !AgeCheck.shared.isUnder13 {
                            NavigationLink { PeopleScreen() } label: { Label("Friends and messages", systemImage: "bubble.left.and.bubble.right") }
                                .badge(PeopleStore.shared.badge)
                        }
                    } else { header }
                    NavigationLink { SceneSettingsView() } label: {
                        let mine = MyScenes.parse(scenesRaw)
                        if mine.isEmpty {
                            Label("Pick your scene: JDM, Euro, trucks, bikes...", systemImage: "person.2.crop.square.stack")
                        } else {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Your scene").font(.subheadline.weight(.semibold))
                                SceneChips(tags: mine.map(\.rawValue), mine: mine)
                            }
                        }
                    }
                    .accessibilityIdentifier("youScene")
                    .crashNote("You row youScene")
                    HStack {
                        stat(String(format: "%.0f", history.trips.reduce(0) { $0 + $1.miles }), "miles")
                        stat("\(history.trips.count)", "drives")
                        stat("\(streak)", "day streak")
                    }
                }

                Section {
                    NavigationLink { PaywallView() } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("CurveCrew Premium")
                                Text(premiumStatus)
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        } icon: { Image(systemName: "crown.fill").foregroundStyle(.orange) }
                    }
                    .accessibilityIdentifier("youPremium")
                    .crashNote("You row youPremium")
                }

                Section("Community") {
                    NavigationLink { AccountView() } label: {
                        Label("Account", systemImage: "person.badge.key")
                    }
                    .accessibilityIdentifier("youAccount")
                    .crashNote("You row youAccount")
                    if review.isAdmin {
                        NavigationLink { ReviewScreen() } label: {
                            Label("Review", systemImage: "flag").badge(review.waiting)
                        }
                        .accessibilityIdentifier("youReview")
                    }
                }

                Section("Driving") {
                    NavigationLink { DrivesScreen(history: history) } label: {
                        Label("Drive stats", systemImage: "chart.bar.xaxis").crashNote("You row stats")
                    }
                    NavigationLink { HistoryList(history: history) } label: {
                        Label("History (\(history.trips.count))", systemImage: "clock.arrow.circlepath").crashNote("You row history")
                    }
                }

                Section("Safety and offline") {
                    NavigationLink { CrashSettingsScreen() } label: {
                        Label("Crash detection and SOS", systemImage: "car.side.rear.and.collision.and.car.side.front")
                    }
                    .accessibilityIdentifier("youCrash")
                    .crashNote("You row youCrash")
                    NavigationLink { OfflineMapsScreen() } label: {
                        Label("Offline maps", systemImage: "map").crashNote("You row offline")
                    }
                    Toggle(isOn: $postScores) {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Post smooth runs to leaderboards")
                                Text("Only your handle and smoothness score. Never times, speeds or where you are.")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        } icon: { Image(systemName: "list.number").crashNote("You row leaderboard") }
                    }
                }

                Section("Saved") {
                    NavigationLink { BookmarksList(bookmarks: bookmarks) } label: {
                        Label("Bookmarks (\(bookmarks.records.count))", systemImage: "star").crashNote("You row bookmarks")
                    }
                    NavigationLink { CamerasScreen(store: cameras) } label: {
                        Label("Cameras (\(cameras.cameras.count))", systemImage: "camera")
                    }
                    .accessibilityIdentifier("youCameras")
                    .crashNote("You row youCameras")
                    NavigationLink { RoadVideosScreen() } label: {
                        Label("Road videos (\(RoadVideoStore.shared.videos.count))", systemImage: "video")
                    }
                    .accessibilityIdentifier("youRoadVideos")
                    .crashNote("You row youRoadVideos")
                    NavigationLink { WatchedRoadsView() } label: {
                        Label("Watched roads (\(RoadWatch.shared.roads.count))", systemImage: "bell.badge")
                    }
                    .accessibilityIdentifier("youWatchedRoads")
                    .crashNote("You row youWatchedRoads")
                }

                Section("Settings") {
                    NavigationLink { AppearanceScreen() } label: {
                        Label("Appearance: colours, background, font", systemImage: "paintpalette")
                    }
                    .accessibilityIdentifier("youAppearance")
                    .crashNote("You row youAppearance")
                    Picker(selection: $displayMode) {
                        ForEach(DisplayMode.allCases) { Text($0.title).tag($0) }
                    } label: {
                        Label("Display", systemImage: "moon")
                    }
                    .accessibilityIdentifier("displayMode")
                    .crashNote("You row displayMode")
                    NavigationLink { NightDriveSettings() } label: {
                        Label("Night drive: \(NightDrive.shared.mode.title.lowercased())", systemImage: "moon.stars")
                    }
                    .accessibilityIdentifier("youNightDrive")
                    .crashNote("You row youNightDrive")
                    Toggle(isOn: $liveActivity) {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Speed on the lock screen")
                                Text("Speed, limit and the next camera on the lock screen and Dynamic Island while you drive.")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        } icon: { Image(systemName: "platter.filled.top.iphone") }
                    }
                    .accessibilityIdentifier("liveActivityToggle")
                    .crashNote("You row liveActivityToggle")
                    NavigationLink { CarScreenSettings() } label: {
                        Label("Car screens: CarPlay, HDMI, AirPlay", systemImage: "display")
                    }
                    .accessibilityIdentifier("youCarScreens")
                    .crashNote("You row youCarScreens")
                    Toggle(isOn: $spatialCoDriver) {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Spatial co-driver")
                                Text("Corner call-outs come from the side of the corner. Best with headphones or a car stereo.")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        } icon: { Image(systemName: "ear.and.waveform") }
                    }
                    .accessibilityIdentifier("spatialCoDriver")
                    .crashNote("You row spatialCoDriver")
                }

                Section {
                    Toggle(isOn: Binding(get: { aiConsent == "yes" }, set: { aiConsent = $0 ? "yes" : "no" })) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("AI answers (Claude by Anthropic)").foregroundStyle(.primary)
                            Text(AIConsent.explanation)
                        }
                    }
                    .accessibilityIdentifier("aiConsent")
                    .crashNote("You row aiConsent")
                    Picker(selection: $photoCheck) {
                        if photoCheck.isEmpty { Text("Ask when I post").tag("") }
                        Text("AI").tag(PhotoCheckChoice.ai.rawValue)
                        Text("A person").tag(PhotoCheckChoice.person.rawValue)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Who checks photos you post").foregroundStyle(.primary)
                            Text(PhotoCheckChoice.explanation)
                        }
                    }
                    .accessibilityIdentifier("photoCheck")
                    Text("Stays on this phone: drives, runs, cars, bookmarks and saved spots, unless you choose to share one, and your own road preview videos. Your private driving stats (speed, hard braking, launches and corners, possible missed stops, traffic lights) and replays are worked out here and not sent, unless you post a drive to your profile and leave its speed on. To show the weather during a drive, the phone sends the National Weather Service the time and one to three places along it, each rounded to within about 2 miles, without your account.")
                    Text("Sim drives: the app looks for your gaming PC on your own Wi-Fi only when you tap Connect. Sim sessions and gameplay videos stay on this phone.")
                    Text("Goes to CurveCrew's server only when you use community features: your handle, the photos, captions, car, road and comments you post, spots and builds you share, bike rides you upload, road hazards you report, your reactions, reports and blocks, and meet check-ins. Photos have location and camera details removed, and readable licence plates blurred, before upload.")
                    Text("Your profile shows your handle, car, bio, picture,\(FeedSwitch.on ? " photos," : "") posted roads, posted meets and how many friends you have to other CurveCrew users. Posting a drive sends its road shape, date, distance, car and smoothness. If you leave speed on, it also sends your speed along the road, top speed and drive time. A notice says so before every post. The phone first cuts out the start, the end and at least half a mile around places you often park. Delete a posted drive any time.")
                    Text("Messages go through CurveCrew's server, and only friends or people in the same convoy can send them. They aren't end-to-end encrypted. We read a message only when someone reports it, or when the law requires it. Unsending or deleting your account deletes your messages, and a convoy's chat is cleared out once the convoy has been over for 30 days.")
                    Text("Your account is created the first time you need the server: posting, checking in, asking for an AI answer or loading roads near you. It has no name or email until you add them. Adding an email is optional and only used for sign-in codes. Delete your account any time in You > Account, and everything you posted goes with it.")
                    Text("Your age group (\(AgeCheck.shared.bracket?.title ?? "not known yet")) stays on this phone and is never sent to CurveCrew's server. Where the law calls for it, the app gets it from Apple. Otherwise it asks your birth year once, before you first post or join something. Under 13, community features are off. Under 18, you also can't tell clubs you started driving, post your own meet, or use public convoys.")
                    Text("Buying Premium doesn't need an account. If you have one, the server keeps which plan you bought and when it ends, so AI answers work. Payment details stay with Apple.")
                    Text("Location is used while you record or navigate, for automatic drive detection if you turn it on, and to confirm you're at a meet when you check in. Meet check-ins share only that you're there, never your live position.")
                    Text("To list roads near you, the app asks CurveCrew's server for the map squares around you, or around a place you search for. Each is about 60 miles across. The server keeps which squares your account asked for, and a scrambled form of your network address, for up to 30 days, to stop the list being copied. It doesn't get your exact position for this.")
                    Text("Road leaderboards get your handle and smoothness score for built-in routes. The weekly Leaderboard is off until you join: then it gets your handle, car, and weekly miles, driving time, number of drives and average smoothness, and leaving deletes them. Neither gets speeds, routes or positions; CurveCrew never ranks speed. Crash SOS sends your location only to your emergency contact, only after a detected crash you didn't cancel. Convoy positions are shared only with the people in that convoy, only while it runs, and are deleted when you leave, pause or it ends. Anyone with a convoy's invite link can see its name, the leader's handle, how many people are in it and the area the leader typed. A public convoy shows the same, plus the leader's car, to every CurveCrew user. Neither shows where anyone is.")
                    Text("Custom drives stay on this phone until you publish one. Then the server stores its name, note, road, pins, length, corners and usual driving time, and other users see them with your handle. Opening Custom drives sends your position to find published drives nearby; it isn't saved.")
                    Text("Finishing a published drive puts your score on its leaderboard unless you switch that off first. The server keeps your best smoothness, how many runs you sent, and when your best and latest runs were. Others see your handle, car, best score and its date. The score doesn't include your speed or how long a run took. You can take your score off, and stopping publishing deletes the drive and its leaderboard. We keep a count of drives you've published, because the first 3 are free.")
                    Link("Manage or cancel subscriptions", destination: URL(string: "https://apps.apple.com/account/subscriptions")!)
                    Link("Ask Apple for a refund", destination: URL(string: "https://reportaproblem.apple.com")!)
                    Link("Privacy policy", destination: LegalLinks.privacy).crashNote("You row privacy link")
                    Link("Community rules and terms", destination: LegalLinks.terms)
                } header: { Text("Privacy") }
                .font(.footnote)
                .foregroundStyle(.secondary)

                Section { CreditBar().crashNote("You row credits") }
            }
            .appBackground()
            .navigationTitle("You")
            .navigationDestination(for: UUID.self) { id in TripDetailView(history: history, id: id) }
            .navigationDestination(isPresented: $showAppearance) { AppearanceScreen() }
        }
        #if DEBUG
        .task { if UserDefaults.standard.bool(forKey: "SWAppearance") { showAppearance = true } }
        #endif
    }

    private var premiumStatus: String {
        guard let plan = PremiumStore.shared.plan else { return "Coaches, trip planner, AI road finder, OBD-II and more" }
        return plan == .lifetime ? "Yours for life" : "\(plan.title) plan"
    }

    private var streak: Int {
        DriveStats.records(history.trips, calendar: .current).longestStreakDays
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value).font(Theme.instrument(22, weight: .bold))
            DashLabel(label)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Rename, reorder and delete bookmarks.
struct BookmarksList: View {
    let bookmarks: BookmarkStore
    @State private var editing: Bookmark?
    @State private var name = ""

    var body: some View {
        List {
            if bookmarks.records.isEmpty {
                Text("Tap \"Bookmark this spot\" under Where to? on the Drive map, or the star on a route.")
                    .foregroundStyle(.secondary)
            }
            ForEach(bookmarks.records) { b in
                Button { name = b.name; editing = b } label: {
                    HStack {
                        Image(systemName: b.symbol).foregroundStyle(Theme.accent).frame(width: 26)
                        Text(b.name).foregroundStyle(.primary)
                        Spacer()
                        Text(String(format: "%.4f, %.4f", b.lat, b.lng))
                            .font(Theme.instrument(11)).foregroundStyle(.secondary)
                    }
                }
                .contextMenu {
                    ForEach(Bookmark.symbols, id: \.self) { sym in
                        Button { var c = b; c.symbol = sym; bookmarks.upsert(c) } label: { Image(systemName: sym) }
                    }
                }
            }
            .onDelete { idx in idx.map { bookmarks.records[$0].id }.forEach(bookmarks.delete(id:)) }
            .onMove { bookmarks.move(from: $0, to: $1) }
        }
        .appBackground()
        .navigationTitle("Bookmarks")
        .toolbar { EditButton() }
        .alert("Rename", isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } })) {
            TextField("Name", text: $name)
            Button("Save") {
                if var b = editing, !name.trimmingCharacters(in: .whitespaces).isEmpty { b.name = name; bookmarks.upsert(b) }
                editing = nil
            }
            Button("Cancel", role: .cancel) { editing = nil }
        }
    }
}
