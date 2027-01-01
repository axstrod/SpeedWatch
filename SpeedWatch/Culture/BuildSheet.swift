import Observation
import PhotosUI
import SwiftUI

enum ModCategory: String, Codable, CaseIterable, Identifiable {
    case engine, intake, exhaust, forcedInduction, fuel, cooling, drivetrain, suspension, brakes, wheelsTires, aero, exterior, interior, electronics, safety, other
    var id: Self { self }
    var title: String {
        switch self {
        case .engine: "Engine"
        case .intake: "Intake"
        case .exhaust: "Exhaust"
        case .forcedInduction: "Turbo / supercharger"
        case .fuel: "Fuel"
        case .cooling: "Cooling"
        case .drivetrain: "Drivetrain"
        case .suspension: "Suspension"
        case .brakes: "Brakes"
        case .wheelsTires: "Wheels & tires"
        case .aero: "Aero"
        case .exterior: "Exterior"
        case .interior: "Interior"
        case .electronics: "Electronics"
        case .safety: "Safety"
        case .other: "Other"
        }
    }
    var icon: String {
        switch self {
        case .engine: "engine.combustion"
        case .intake: "wind"
        case .exhaust: "flame"
        case .forcedInduction: "fanblades"
        case .fuel: "fuelpump"
        case .cooling: "thermometer.snowflake"
        case .drivetrain: "gearshape.2"
        case .suspension: "arrow.up.and.down"
        case .brakes: "exclamationmark.brakesignal"
        case .wheelsTires: "circle.circle"
        case .aero: "airplane"
        case .exterior: "car.side"
        case .interior: "carseat.left"
        case .electronics: "cpu"
        case .safety: "shield.lefthalf.filled"
        case .other: "wrench.and.screwdriver"
        }
    }
}

struct BuildMod: Codable, Identifiable, Hashable {
    var id = UUID()
    var category: ModCategory = .engine
    var part = ""
    var brand = ""
    var price: Int?
    var date: Date?
    var installedBy = ""
    var note = ""
}

/// The ECU side of the build.
struct TuneSheet: Codable, Hashable {
    static let platforms = ["Cobb Accessport", "HP Tuners", "EcuTek", "Hondata", "KTuner", "bootmod3", "MHD", "Unitronic", "APR",
                            "Integrated Engineering", "Haltech", "Link", "AEM Infinity", "MoTeC", "Other"]
    static let fuels = ["87", "91", "93", "E30", "E50", "E85", "Race fuel", "Methanol injection"]
    static let featureList = ["Launch control", "Flat-foot shift", "Rolling anti-lag", "Boost by gear", "Traction control", "Flex fuel",
                              "Map switching", "Pops and crackles", "Raised rev limit", "Cold start delete"]
    enum Use: String, Codable, CaseIterable { case street, track
        var title: String { self == .street ? "Street (CARB EO)" : "Track / off-road only" }
    }

    var tuner = ""
    var platform = ""
    var mapName = ""
    var stage = ""
    var fuel = "91"
    var boostPsi: Double?
    var revLimit: Int?
    var afrTarget = ""
    var timing = ""
    var features: [String] = []
    var use: Use = .street
    var carbEO = ""
    var notes = ""

    var isEmpty: Bool { tuner.isEmpty && platform.isEmpty && mapName.isEmpty && stage.isEmpty && boostPsi == nil && revLimit == nil && features.isEmpty && notes.isEmpty }
}

struct BuildSpecs: Codable, Hashable {
    static let aspirations = ["Naturally aspirated", "Turbo", "Twin turbo", "Supercharged", "Hybrid", "Electric"]
    static let drivetrains = ["FWD", "RWD", "AWD", "4WD"]
    var engine = ""
    var aspiration = "Naturally aspirated"
    var drivetrain = "RWD"
    var transmission = ""
    var weightLb: Int?
    var stockHP: Int?
    var stockTQ: Int?
    var whp: Int?
    var wtq: Int?
    var dyno = ""
    var wheels = ""
    var tires = ""
}

/// A build sheet: specs, mods, tune and the story. Local first; sharing
/// posts a copy that others can see (and replaces the last shared copy).
struct BuildSheet: Codable, Identifiable, Hashable {
    var id = UUID()
    var vehicleID: UUID?
    var title = ""
    var year: Int?
    var make = ""
    var model = ""
    var scene: String?
    var specs = BuildSpecs()
    var mods: [BuildMod] = []
    var tune = TuneSheet()
    var story = ""
    var updatedAt = Date()
    var sharedID: UUID?
    var sharedAt: Date?

    var carName: String { [year.map(String.init), make, model].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ") }
    var displayTitle: String { title.isEmpty ? (carName.isEmpty ? "Untitled build" : carName) : title }
    var spent: Int { mods.compactMap(\.price).reduce(0, +) }
    var gain: Int? {
        guard let w = specs.whp, let s = specs.stockHP, s > 0 else { return nil }
        // Rough wheel-to-crank: 15% drivetrain loss (wheel numbers are what dynos read).
        return Int((Double(w) / 0.85).rounded()) - s
    }
    var byCategory: [ModGroup] {
        ModCategory.allCases.compactMap { c in
            let m = mods.filter { $0.category == c }
            return m.isEmpty ? nil : ModGroup(category: c, mods: m)
        }
    }
    var changedSinceShare: Bool { sharedID != nil && (sharedAt ?? .distantPast) < updatedAt }
}

struct ModGroup: Identifiable {
    var category: ModCategory
    var mods: [BuildMod]
    var id: ModCategory { category }
}

/// Feed row.
/// A build in the community feed. The feed (build_feed, migration 0011) sends
/// counts instead of the whole sheet; the sheet loads when you open a build.
/// Older servers send the sheet and every like, so both shapes decode.
struct SharedBuild: Codable, Identifiable, Hashable {
    struct Author: Codable, Hashable { var handle: String; var car: String? }
    struct Like: Codable, Hashable { var user_id: String }
    var id: UUID
    var author: UUID
    var title: String
    var whp: Int?
    var scene: String?
    var sheet: BuildSheet?
    var photo_key: String?
    var status: String
    var updated_at: Date
    var profiles: Author?
    var build_likes: [Like]?
    var handle: String?
    var car: String?
    var mod_count: Int?
    var platform: String?
    var like_count: Int?
    var liked: Bool?

    var authorHandle: String? { handle ?? profiles?.handle }
    var modCount: Int { mod_count ?? sheet?.mods.count ?? 0 }
    var tunePlatform: String { platform ?? sheet?.tune.platform ?? "" }
    var likes: Int { like_count ?? build_likes?.count ?? 0 }
    func liked(by me: String?) -> Bool {
        liked ?? build_likes?.contains { $0.user_id.lowercased() == me?.lowercased() } ?? false
    }
}

@MainActor
@Observable
final class BuildStore {
    static let shared = BuildStore()
    private(set) var builds: [BuildSheet] = []
    private(set) var feed: [SharedBuild] = []
    private(set) var feedProblem: String?
    var community: Community { .shared }

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    private static var dir: URL {
        let d = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("builds", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    private static var file: URL { dir.appendingPathComponent("builds.json") }
    static func photoURL(_ id: UUID) -> URL { dir.appendingPathComponent("\(id.uuidString.lowercased()).jpg") }

    init() {
        if let data = try? Data(contentsOf: Self.file),
           let saved = try? Community.decoder.decode([BuildSheet].self, from: data) { builds = saved }
    }

    private func save() {
        if let data = try? Self.encoder.encode(builds) { try? data.write(to: Self.file, options: .atomic) }
    }

    func newBuild(for v: Vehicle?) -> BuildSheet {
        var b = BuildSheet()
        if let v {
            b.vehicleID = v.id
            b.year = v.year
            b.make = v.make
            b.model = v.model
            b.title = v.name
        }
        b.scene = MyScenes.parse(UserDefaults.standard.string(forKey: MyScenes.key) ?? "").first?.rawValue
        builds.insert(b, at: 0)
        save()
        return b
    }

    func update(_ b: BuildSheet) {
        var b = b
        b.updatedAt = Date()
        if let i = builds.firstIndex(where: { $0.id == b.id }) { builds[i] = b } else { builds.insert(b, at: 0) }
        save()
    }

    func remove(_ b: BuildSheet) async {
        if b.sharedID != nil { try? await unshare(b) }
        builds.removeAll { $0.id == b.id }
        try? FileManager.default.removeItem(at: Self.photoURL(b.id))
        save()
    }

    func photo(_ id: UUID) -> UIImage? { (try? Data(contentsOf: Self.photoURL(id))).flatMap(UIImage.init(data:)) }

    func setPhoto(_ img: UIImage?, for id: UUID) {
        if let img, let data = PhotoPrep.resize(img).jpegData(compressionQuality: 0.8) {
            try? data.write(to: Self.photoURL(id), options: .atomic)
        } else {
            try? FileManager.default.removeItem(at: Self.photoURL(id))
        }
        if let b = builds.first(where: { $0.id == id }) { update(b) }
    }

    // MARK: Sharing

    func share(_ b: BuildSheet) async throws {
        try await community.ensureSignedIn()
        guard let uid = community.api.session?.userID else { throw SupabaseError.notSignedIn }
        var photoKey: Any = NSNull()
        if let img = photo(b.id), let jpeg = await PhotoPrep.prepare(img) {
            let key = "\(uid.lowercased())/build-\(b.id.uuidString.lowercased())-\(Int(Date().timeIntervalSince1970)).jpg"
            try await community.api.uploadPhoto(jpeg, key: key)
            photoKey = key
        }
        var copy = b
        copy.sharedID = nil
        copy.sharedAt = nil
        copy.vehicleID = nil
        let sheet = try JSONSerialization.jsonObject(with: Self.encoder.encode(copy))
        // The old shared copy's photo goes once the new copy is in.
        let old = try? await community.api.rest("builds?select=photo_key&author=eq.\(uid)&local_id=eq.\(b.id)")
        func orNull(_ v: Any?) -> Any { v ?? NSNull() }
        let args: [String: Any] = [
            "p_local_id": b.id.uuidString, "p_title": String(b.displayTitle.prefix(80)),
            "p_make": orNull(b.make.isEmpty ? nil : String(b.make.prefix(40))),
            "p_model": orNull(b.model.isEmpty ? nil : String(b.model.prefix(60))),
            "p_year": orNull(b.year), "p_scene": orNull(b.scene),
            "p_whp": orNull(b.specs.whp), "p_sheet": sheet, "p_photo_key": photoKey,
        ]
        let data: Data
        do {
            data = try await community.api.rest("rpc/share_build", method: "POST", json: args)
        } catch {
            // Refused (the word filter, a limit): don't leave the new photo behind.
            if error is SupabaseError, let key = photoKey as? String { try? await community.api.deletePhotos([key]) }
            throw error
        }
        let id = (try? JSONDecoder().decode(UUID.self, from: data))
            ?? UUID(uuidString: String(data: data, encoding: .utf8)?.trimmingCharacters(in: CharacterSet(charactersIn: "\" \n")) ?? "")
        if let old, let rows = (try? JSONSerialization.jsonObject(with: old)) as? [[String: Any]] {
            let newKey = photoKey as? String
            let keys = rows.compactMap { $0["photo_key"] as? String }.filter { $0 != newKey }
            try? await community.api.deletePhotos(keys)
        }
        var mine = b
        mine.sharedID = id
        mine.sharedAt = Date().addingTimeInterval(1)
        if let i = builds.firstIndex(where: { $0.id == b.id }) { builds[i] = mine; save() }
        print("SpeedWatch BUILDS shared \(b.displayTitle)"); fflush(stdout)
        await loadFeed()
    }

    func unshare(_ b: BuildSheet) async throws {
        guard let id = b.sharedID else { return }
        let data = try await community.api.rest("builds?id=eq.\(id)&select=photo_key", method: "DELETE", prefer: "return=representation")
        if let rows = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] {
            try? await community.api.deletePhotos(rows.compactMap { $0["photo_key"] as? String })
        }
        if let i = builds.firstIndex(where: { $0.id == b.id }) {
            builds[i].sharedID = nil
            builds[i].sharedAt = nil
            save()
        }
        await loadFeed()
    }

    func loadFeed() async {
        do {
            try await community.ensureSignedIn()
            let data: Data
            do {
                data = try await community.api.rest("rpc/build_feed", method: "POST", json: ["p_limit": 60])
            } catch SupabaseError.http(let code, _) where code == 404 {
                // Server without migration 0011: the old, heavier query.
                data = try await community.api.rest("builds?select=id,author,title,whp,scene,sheet,photo_key,status,updated_at,profiles(handle,car),build_likes(user_id)&order=updated_at.desc&limit=60")
            }
            feed = try Community.decoder.decode([SharedBuild].self, from: data)
            feedProblem = nil
        } catch SupabaseError.http(let code, _) where code == 404 {
            feedProblem = "Shared builds switch on once the server update is in. Your own build sheets work now."
        } catch {
            feedProblem = "Couldn't load builds: \(error.localizedDescription)"
        }
    }

    /// The full sheet of a shared build, loaded when you open it.
    func sheet(for b: SharedBuild) async -> BuildSheet? {
        if let s = b.sheet { return s }
        struct Row: Decodable { var sheet: BuildSheet }
        guard let data = try? await community.api.rest("builds?select=sheet&id=eq.\(b.id)"),
              let row = try? Community.decoder.decode([Row].self, from: data).first else { return nil }
        return row.sheet
    }

    func toggleLike(_ b: SharedBuild) async {
        guard let me = community.api.session?.userID else { return }
        if b.liked(by: me) {
            _ = try? await community.api.rest("build_likes?build_id=eq.\(b.id)&user_id=eq.\(me)", method: "DELETE")
        } else {
            _ = try? await community.api.rest("build_likes", method: "POST", json: ["build_id": b.id.uuidString])
        }
        await loadFeed()
    }

    func deleteShared(_ b: SharedBuild) async {
        _ = try? await community.api.rest("builds?id=eq.\(b.id)", method: "DELETE")
        if let k = b.photo_key { try? await community.api.deletePhotos([k]) }
        if let i = builds.firstIndex(where: { $0.sharedID == b.id }) { builds[i].sharedID = nil; save() }
        await loadFeed()
    }
}

// MARK: - Views

/// Garage > Builds & tunes.
struct BuildsScreen: View {
    var store: BuildStore = .shared
    var history: HistoryStore = .shared
    @State private var sort = 0
    @State private var path: [UUID] = []
    @State private var picking = false

    private var sortedFeed: [SharedBuild] {
        switch sort {
        case 1: store.feed.sorted { ($0.whp ?? 0) > ($1.whp ?? 0) }
        case 2: store.feed.sorted { $0.likes > $1.likes }
        default: store.feed
        }
    }

    var body: some View {
        List {
            Section {
                ForEach(store.builds) { b in
                    NavigationLink { BuildEditorView(buildID: b.id, store: store) } label: { MyBuildRow(build: b) }
                }
                Button { picking = true } label: { Label("Start a build sheet", systemImage: "plus.circle.fill") }
                    .accessibilityIdentifier("newBuild")
            } header: {
                Text("Your builds")
            } footer: {
                Text("Specs, every mod with what it cost, and the tune. Stays on your phone until you share it.")
            }

            Section {
                Picker("Sort", selection: $sort) {
                    Text("Recent").tag(0)
                    Text("Most power").tag(1)
                    Text("Most liked").tag(2)
                }
                .pickerStyle(.segmented)
                if let p = store.feedProblem { Text(p).font(.footnote).foregroundStyle(.secondary) }
                else if store.feed.isEmpty { Text("No shared builds yet.").font(.subheadline).foregroundStyle(.secondary) }
                ForEach(sortedFeed) { b in
                    NavigationLink { SharedBuildView(build: b, store: store) } label: { SharedBuildRow(build: b, store: store) }
                }
            } header: {
                Text("Builds from the community")
            }
        }
        .appBackground()
        .navigationTitle("Builds & tunes")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Which car?", isPresented: $picking, titleVisibility: .visible) {
            ForEach(history.vehicles.filter { $0.kind == .car || $0.kind == .motorcycle }) { v in
                Button(v.title) { path.append(store.newBuild(for: v).id) }
            }
            Button("A car that's not in my garage") { path.append(store.newBuild(for: nil).id) }
        }
        .navigationDestination(isPresented: Binding(get: { !path.isEmpty }, set: { if !$0 { path = [] } })) {
            if let id = path.last { BuildEditorView(buildID: id, store: store) }
        }
        .task { await store.loadFeed() }
        .refreshable { await store.loadFeed() }
    }
}

private struct MyBuildRow: View {
    let build: BuildSheet
    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(build.displayTitle).font(.headline)
                Text("\(build.mods.count) mod\(build.mods.count == 1 ? "" : "s")" + (build.spent > 0 ? " · $\(build.spent.formatted())" : "")
                     + (build.tune.platform.isEmpty ? "" : " · \(build.tune.platform)"))
                    .font(.caption).foregroundStyle(.secondary)
                if build.sharedID != nil {
                    Label(build.changedSinceShare ? "Shared · changes not posted" : "Shared", systemImage: "globe")
                        .font(.caption2).foregroundStyle(build.changedSinceShare ? Color.orange : Theme.accent)
                }
            }
            Spacer()
            if let w = build.specs.whp {
                VStack(alignment: .trailing, spacing: 0) {
                    Text("\(w)").font(Theme.instrument(20, weight: .bold))
                    DashLabel("WHP")
                }
            }
        }
    }
}

private struct SharedBuildRow: View {
    let build: SharedBuild
    var store: BuildStore
    @State private var image: UIImage?

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Color.primary.opacity(0.07)
                if let image { Image(uiImage: image).resizable().scaledToFill() }
                else { Image(systemName: "car.side").foregroundStyle(.secondary) }
            }
            .frame(width: 72, height: 54)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 2) {
                Text(build.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text("@\(build.authorHandle ?? "driver") · \(build.modCount) mods").font(.caption).foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    if let w = build.whp { Text("\(w) whp").font(Theme.instrument(12, weight: .semibold)) }
                    if !build.tunePlatform.isEmpty { Text(build.tunePlatform).font(.caption2).foregroundStyle(.secondary) }
                    Spacer()
                    Label("\(build.likes)", systemImage: "flame").font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
        .task(id: build.photo_key) { if let k = build.photo_key { image = await store.community.image(k) } }
    }
}

/// Edit your own build.
struct BuildEditorView: View {
    let buildID: UUID
    var store: BuildStore
    @State private var b = BuildSheet()
    @State private var loaded = false
    @State private var item: PhotosPickerItem?
    @State private var editingMod: BuildMod?
    @State private var sharing = false
    @State private var error: String?
    @State private var needsProfile = false
    @State private var confirmDelete = false
    @State private var preview = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            Section {
                if let img = store.photo(b.id) {
                    Image(uiImage: img).resizable().scaledToFill().frame(height: 180).clipped().listRowInsets(EdgeInsets())
                }
                PhotosPicker(selection: $item, matching: .images) {
                    Label(store.photo(b.id) == nil ? "Add a photo of the car" : "Change photo", systemImage: "camera")
                }
                TextField("Build name, e.g. \"Track rat\"", text: $b.title)
                HStack {
                    TextField("Year", value: $b.year, format: .number.grouping(.never)).keyboardType(.numberPad).frame(width: 64)
                    TextField("Make", text: $b.make)
                    TextField("Model", text: $b.model)
                }
                Picker("Scene", selection: Binding(get: { b.scene ?? "" }, set: { b.scene = $0.isEmpty ? nil : $0 })) {
                    Text("None").tag("")
                    ForEach(CarScene.allCases) { Text($0.title).tag($0.rawValue) }
                }
            } header: { Text("The car") }

            Section {
                TextField("Engine, e.g. K20C1 2.0L I4", text: $b.specs.engine)
                Picker("Aspiration", selection: $b.specs.aspiration) { ForEach(BuildSpecs.aspirations, id: \.self) { Text($0) } }
                Picker("Drivetrain", selection: $b.specs.drivetrain) { ForEach(BuildSpecs.drivetrains, id: \.self) { Text($0) } }
                TextField("Transmission, e.g. 6MT, LSD", text: $b.specs.transmission)
                numberRow("Curb weight", "lb", $b.specs.weightLb)
                TextField("Wheels, e.g. TE37 18x9.5 +40", text: $b.specs.wheels)
                TextField("Tires, e.g. PS4S 265/35", text: $b.specs.tires)
            } header: { Text("Specs") }

            Section {
                numberRow("Stock", "hp", $b.specs.stockHP)
                numberRow("Stock", "lb-ft", $b.specs.stockTQ)
                numberRow("Now", "whp", $b.specs.whp)
                numberRow("Now", "wtq", $b.specs.wtq)
                TextField("Dyno, e.g. Dynojet, SAE, 93 octane", text: $b.specs.dyno)
            } header: {
                Text("Power")
            } footer: {
                Text("Wheel numbers from a dyno sheet. Stock numbers are the factory's crank figures.")
            }

            Section {
                ForEach(b.byCategory) { g in
                    let cat = g.category, mods = g.mods
                    ForEach(mods) { m in
                        Button { editingMod = m } label: {
                            HStack {
                                Image(systemName: cat.icon).frame(width: 22).foregroundStyle(Theme.accent)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text([m.brand, m.part].filter { !$0.isEmpty }.joined(separator: " ")).foregroundStyle(.primary)
                                    Text(cat.title).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if let p = m.price { Text("$\(p.formatted())").font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
                            }
                        }
                    }
                    .onDelete { idx in
                        let ids = idx.map { mods[$0].id }
                        b.mods.removeAll { ids.contains($0.id) }
                    }
                }
                Button { editingMod = BuildMod() } label: { Label("Add a mod", systemImage: "plus") }
                    .accessibilityIdentifier("addMod")
            } header: {
                Text("Mods (\(b.mods.count))")
            } footer: {
                if b.spent > 0 { Text("$\(b.spent.formatted()) in parts so far.") }
            }

            Section {
                Group {
                TextField("Tuner or shop", text: $b.tune.tuner)
                Picker("Platform", selection: $b.tune.platform) {
                    Text("None").tag("")
                    ForEach(TuneSheet.platforms, id: \.self) { Text($0) }
                }
                TextField("Map, e.g. Stage 2 v3.1 custom pro tune", text: $b.tune.mapName)
                Picker("Fuel", selection: $b.tune.fuel) { ForEach(TuneSheet.fuels, id: \.self) { Text($0) } }
                HStack {
                    Text("Peak boost")
                    Spacer()
                    TextField("psi", value: $b.tune.boostPsi, format: .number).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 80)
                    Text("psi").foregroundStyle(.secondary)
                }
                numberRow("Rev limit", "rpm", $b.tune.revLimit)
                TextField("AFR target, e.g. 11.5 WOT", text: $b.tune.afrTarget)
                }
                TextField("Timing notes", text: $b.tune.timing, axis: .vertical).lineLimit(1...3)
                NavigationLink {
                    FeaturePicker(selected: $b.tune.features)
                } label: {
                    HStack {
                        Text("Features")
                        Spacer()
                        Text(b.tune.features.isEmpty ? "None" : b.tune.features.joined(separator: ", "))
                            .foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Picker("Use", selection: $b.tune.use) { ForEach(TuneSheet.Use.allCases, id: \.self) { Text($0.title).tag($0) } }
                if b.tune.use == .street {
                    TextField("CARB EO number, e.g. D-662-12", text: $b.tune.carbEO).textInputAutocapitalization(.characters)
                }
                TextField("Tune notes", text: $b.tune.notes, axis: .vertical).lineLimit(1...5)
            } header: {
                Text("ECU tune")
            } footer: {
                Text("In California, a street car's tune needs a CARB Executive Order number to pass smog. Mark race-only tunes as track/off-road.")
            }

            Section {
                TextField("How it started, what's next", text: $b.story, axis: .vertical).lineLimit(3...10)
            } header: { Text("Story") }

            Section {
                Button { preview = true } label: { Label("See the sheet", systemImage: "doc.text.magnifyingglass") }
                Button { Task { await share() } } label: {
                    if sharing { ProgressView() } else {
                        Label(b.sharedID == nil ? "Share this build" : (b.changedSinceShare ? "Post your changes" : "Shared. Post again"),
                              systemImage: "globe")
                    }
                }
                .disabled(sharing)
                .accessibilityIdentifier("shareBuild")
                if b.sharedID != nil {
                    Button("Stop sharing") { Task { try? await store.unshare(b); reload() } }
                }
                if let error { Text(error).font(.footnote).foregroundStyle(.orange) }
            } footer: {
                Text("Shared builds show your handle, the sheet and the photo (plates blurred, location removed). Prices are shown; leave them blank if you'd rather not.")
            }

            Section {
                Button("Delete build sheet", role: .destructive) { confirmDelete = true }
            }
        }
        .navigationTitle(b.displayTitle)
        .navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .onAppear { if !loaded { reload(); loaded = true } }
        .onChange(of: b) { _, new in if loaded { store.update(new) } }
        .onChange(of: item) { _, new in
            Task {
                if let data = try? await new?.loadTransferable(type: Data.self), let img = UIImage(data: data) {
                    store.setPhoto(img, for: b.id)
                    reload()
                }
            }
        }
        .sheet(item: $editingMod) { m in
            ModEditor(mod: m) { saved in
                if let i = b.mods.firstIndex(where: { $0.id == saved.id }) { b.mods[i] = saved } else { b.mods.append(saved) }
            }
        }
        .sheet(isPresented: $preview) {
            NavigationStack {
                ScrollView { BuildSheetView(sheet: b, photo: store.photo(b.id), handle: store.community.profile?.handle) }
                    .appBackground()
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { preview = false } } }
            }
        }
        .sheet(isPresented: $needsProfile) { ProfileSetupSheet(community: store.community) { Task { await share() } } }
        .confirmationDialog("Delete this build sheet?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { Task { await store.remove(b); dismiss() } }
        }
    }

    private func reload() {
        if let x = store.builds.first(where: { $0.id == buildID }) { b = x }
    }

    private func numberRow(_ title: String, _ unit: String, _ value: Binding<Int?>) -> some View {
        HStack {
            Text(title)
            Spacer()
            TextField(unit, value: value, format: .number.grouping(.never))
                .keyboardType(.numberPad).multilineTextAlignment(.trailing).frame(width: 90)
            Text(unit).foregroundStyle(.secondary).frame(width: 44, alignment: .leading)
        }
    }

    private func share() async {
        sharing = true
        error = nil
        defer { sharing = false }
        do {
            try await store.community.ensureSignedIn()
            guard store.community.profile != nil else { needsProfile = true; return }
            store.update(b)
            try await store.share(b)
            reload()
        } catch SupabaseError.http(let code, _) where code == 404 {
            error = "Sharing builds switches on once the server update is in."
        } catch {
            self.error = "Couldn't share: \(error.localizedDescription)"
        }
    }
}

struct FeaturePicker: View {
    @Binding var selected: [String]
    var body: some View {
        List(TuneSheet.featureList, id: \.self) { f in
            Button {
                if selected.contains(f) { selected.removeAll { $0 == f } } else { selected.append(f) }
            } label: {
                HStack {
                    Text(f).foregroundStyle(.primary)
                    Spacer()
                    if selected.contains(f) { Image(systemName: "checkmark").foregroundStyle(Theme.accent) }
                }
            }
        }
        .navigationTitle("Tune features")
    }
}

struct ModEditor: View {
    @State var mod: BuildMod
    var done: (BuildMod) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var hasDate = false

    var body: some View {
        NavigationStack {
            Form {
                Picker("Category", selection: $mod.category) {
                    ForEach(ModCategory.allCases) { Label($0.title, systemImage: $0.icon).tag($0) }
                }
                TextField("Brand, e.g. Garrett", text: $mod.brand)
                TextField("Part, e.g. G25-660 turbo kit", text: $mod.part)
                TextField("Price paid ($)", value: $mod.price, format: .number.grouping(.never)).keyboardType(.numberPad)
                Toggle("Install date", isOn: $hasDate)
                if hasDate {
                    DatePicker("Installed", selection: Binding(get: { mod.date ?? Date() }, set: { mod.date = $0 }), displayedComponents: .date)
                }
                TextField("Installed by (you, or the shop)", text: $mod.installedBy)
                TextField("Notes", text: $mod.note, axis: .vertical).lineLimit(1...4)
            }
            .navigationTitle(mod.part.isEmpty ? "New mod" : mod.part)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if !hasDate { mod.date = nil }
                        done(mod); dismiss()
                    }
                    .disabled(mod.part.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear { hasDate = mod.date != nil }
        }
    }
}

/// The printed-sheet look: big numbers, a spec table, mods by category, the tune.
struct BuildSheetView: View {
    let sheet: BuildSheet
    var photo: UIImage?
    var handle: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if let photo {
                Image(uiImage: photo).resizable().scaledToFill().frame(height: 220).frame(maxWidth: .infinity).clipped()
            }
            VStack(alignment: .leading, spacing: 4) {
                if !sheet.carName.isEmpty, sheet.carName != sheet.displayTitle {
                    Text(sheet.carName.uppercased()).font(Theme.label(.caption)).tracking(1.2).foregroundStyle(Theme.accent)
                }
                Text(sheet.displayTitle).font(.title2.weight(.heavy))
                if let handle { HandleMenu(handle: handle) { Text("@\(handle)").font(.subheadline).foregroundStyle(.secondary) } }
            }
            .padding(.horizontal)

            HStack(spacing: 0) {
                big(sheet.specs.whp.map(String.init) ?? "—", "WHP")
                big(sheet.specs.wtq.map(String.init) ?? "—", "WTQ")
                big("\(sheet.mods.count)", "MODS")
                if sheet.spent > 0 { big("$" + Self.short(sheet.spent), "IN PARTS") }
            }
            .padding(.vertical, 10)
            .dashPanel(radius: 10)
            .padding(.horizontal)

            block("Specs") {
                row("Engine", sheet.specs.engine)
                row("Induction", sheet.specs.aspiration)
                row("Drivetrain", sheet.specs.drivetrain)
                row("Transmission", sheet.specs.transmission)
                row("Weight", sheet.specs.weightLb.map { "\($0.formatted()) lb" } ?? "")
                row("Stock", [sheet.specs.stockHP.map { "\($0) hp" }, sheet.specs.stockTQ.map { "\($0) lb-ft" }].compactMap { $0 }.joined(separator: " / "))
                row("Dyno", sheet.specs.dyno)
                row("Wheels", sheet.specs.wheels)
                row("Tires", sheet.specs.tires)
            }

            if !sheet.mods.isEmpty {
                block("Mods") {
                    ForEach(sheet.byCategory) { g in
                        let cat = g.category, mods = g.mods
                        VStack(alignment: .leading, spacing: 4) {
                            Label(cat.title.uppercased(), systemImage: cat.icon).font(Theme.label(.caption2)).foregroundStyle(.secondary)
                            ForEach(mods) { m in
                                HStack(alignment: .firstTextBaseline) {
                                    Text([m.brand, m.part].filter { !$0.isEmpty }.joined(separator: " ")).font(.subheadline)
                                    Spacer()
                                    if let p = m.price { Text("$\(p.formatted())").font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
                                }
                            }
                        }
                        .padding(.bottom, 4)
                    }
                }
            }

            if !sheet.tune.isEmpty {
                block("Tune") {
                    Group {
                    row("Tuner", sheet.tune.tuner)
                    row("Platform", sheet.tune.platform)
                    row("Map", [sheet.tune.stage, sheet.tune.mapName].filter { !$0.isEmpty }.joined(separator: " "))
                    row("Fuel", sheet.tune.fuel)
                    row("Boost", sheet.tune.boostPsi.map { String(format: "%.1f psi peak", $0) } ?? "")
                    row("Rev limit", sheet.tune.revLimit.map { "\($0.formatted()) rpm" } ?? "")
                    row("AFR", sheet.tune.afrTarget)
                    row("Timing", sheet.tune.timing)
                    }
                    if !sheet.tune.features.isEmpty {
                        FlowChips(items: sheet.tune.features).padding(.vertical, 2)
                    }
                    HStack {
                        Image(systemName: sheet.tune.use == .street ? "checkmark.seal" : "flag.checkered")
                        Text(sheet.tune.use == .street
                             ? (sheet.tune.carbEO.isEmpty ? "Street tune, no CARB EO listed" : "CARB EO \(sheet.tune.carbEO)")
                             : "Track / off-road only")
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(sheet.tune.use == .street && !sheet.tune.carbEO.isEmpty ? Color.green : Color.secondary)
                    if !sheet.tune.notes.isEmpty { Text(sheet.tune.notes).font(.subheadline).foregroundStyle(.secondary) }
                }
            }

            if !sheet.story.isEmpty {
                block("Story") { Text(sheet.story).font(.subheadline) }
            }
            Text("Updated \(sheet.updatedAt.formatted(date: .abbreviated, time: .omitted))")
                .font(.caption2).foregroundStyle(.secondary).padding(.horizontal)
        }
        .padding(.bottom, 24)
    }

    static func short(_ n: Int) -> String { n >= 10_000 ? String(format: "%.1fk", Double(n) / 1000) : n.formatted() }

    private func big(_ v: String, _ k: String) -> some View {
        VStack(spacing: 2) {
            Text(v).font(Theme.instrument(22, weight: .bold)).lineLimit(1).minimumScaleFactor(0.6)
            DashLabel(k)
        }
        .frame(maxWidth: .infinity)
    }

    private func block<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            DashLabel(title)
            VStack(alignment: .leading, spacing: 6) { content() }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .dashPanel(radius: 10)
        }
        .padding(.horizontal)
    }

    @ViewBuilder private func row(_ k: String, _ v: String) -> some View {
        if !v.isEmpty {
            HStack(alignment: .firstTextBaseline) {
                Text(k).font(.subheadline).foregroundStyle(.secondary).frame(width: 96, alignment: .leading)
                Text(v).font(.subheadline)
                Spacer(minLength: 0)
            }
        }
    }
}

/// Wrapping chips.
struct FlowChips: View {
    let items: [String]
    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) { chips }
            VStack(alignment: .leading, spacing: 6) {
                ForEach(stride(from: 0, to: items.count, by: 3).map { Array(items[$0..<min($0 + 3, items.count)]) }, id: \.self) { rowItems in
                    HStack(spacing: 6) { ForEach(rowItems, id: \.self) { chip($0) } }
                }
            }
        }
    }
    private var chips: some View { ForEach(items, id: \.self) { chip($0) } }
    private func chip(_ s: String) -> some View {
        Text(s).font(.caption2.weight(.semibold))
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(Theme.accent.opacity(0.18), in: Capsule())
            .foregroundStyle(Theme.accent)
    }
}

/// Someone's shared build.
struct SharedBuildView: View {
    let build: SharedBuild
    var store: BuildStore
    @State private var image: UIImage?
    @State private var sheet: BuildSheet?
    @State private var sheetFailed = false
    @State private var reporting = false
    @State private var message: String?
    @Environment(\.dismiss) private var dismiss

    private var me: String? { store.community.api.session?.userID }
    private var mine: Bool { build.author.uuidString.lowercased() == me?.lowercased() }
    private var current: SharedBuild { store.feed.first { $0.id == build.id } ?? build }

    var body: some View {
        ScrollView {
            if let sheet = sheet ?? build.sheet {
                BuildSheetView(sheet: sheet, photo: image, handle: build.authorHandle)
            } else if sheetFailed {
                Text("Couldn't load this build. Pull to refresh the list and try again.")
                    .font(.footnote).foregroundStyle(.secondary).padding()
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 200)
            }
            VStack(spacing: 10) {
                if build.status != "visible" {
                    Label("Waiting for review: only you can see this", systemImage: "hourglass").font(.caption).foregroundStyle(.orange)
                }
                HStack {
                    Button { Task { await store.toggleLike(current) } } label: {
                        Label("\(current.likes)", systemImage: current.liked(by: me) ? "flame.fill" : "flame")
                            .frame(maxWidth: .infinity, minHeight: 40)
                    }
                    .buttonStyle(.bordered)
                    .tint(current.liked(by: me) ? Theme.accent : .secondary)
                    .accessibilityLabel(current.liked(by: me) ? "Liked, \(current.likes)" : "Like, \(current.likes)")
                    ShareLink(item: shareText) {
                        Label("Send", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity, minHeight: 40)
                    }
                    .buttonStyle(.bordered)
                }
                if let message { Text(message).font(.footnote).foregroundStyle(.secondary) }
            }
            .padding(.horizontal)
        }
        .appBackground()
        .navigationTitle(build.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if mine {
                        Button("Stop sharing", role: .destructive) { Task { await store.deleteShared(build); dismiss() } }
                    } else {
                        Button("Report", systemImage: "flag") { reporting = true }
                        Button("Block @\(build.authorHandle ?? "user")", systemImage: "hand.raised", role: .destructive) {
                            Task { try? await store.community.block(build.author); await store.loadFeed(); dismiss() }
                        }
                    }
                } label: { Image(systemName: "ellipsis.circle") }
                .accessibilityLabel("Options")
            }
        }
        .task(id: build.photo_key) { if let k = build.photo_key { image = await store.community.image(k) } }
        .task(id: build.id) {
            if build.sheet == nil, sheet == nil {
                sheet = await store.sheet(for: build)
                sheetFailed = sheet == nil
            }
        }
        .confirmationDialog("Why are you reporting this build?", isPresented: $reporting, titleVisibility: .visible) {
            ForEach(Community.reportReasons, id: \.self) { r in
                Button(r.capitalized) {
                    Task { try? await store.community.report(type: "build", id: build.id, reason: r); message = "Thanks. Reported." }
                }
            }
        }
    }

    private var shareText: String {
        var t = "\(build.title) by @\(build.authorHandle ?? "driver")"
        if let w = build.whp { t += ", \(w) whp" }
        t += ", \(build.modCount) mods"
        if !build.tunePlatform.isEmpty { t += ", \(build.tunePlatform)" }
        return t + ". On CurveCrew."
    }
}
