import Observation
import PhotosUI
import SwiftUI
import Vision

enum SpotRarity: String, Codable, CaseIterable, Identifiable, Comparable {
    case common, uncommon, rare, epic, legendary
    var id: Self { self }
    var title: String { rawValue.capitalized }
    var points: Int {
        switch self {
        case .common: 1
        case .uncommon: 3
        case .rare: 10
        case .epic: 30
        case .legendary: 100
        }
    }
    var color: Color {
        switch self {
        case .common: Color(white: 0.62)
        case .uncommon: Color(red: 0.36, green: 0.72, blue: 0.42)
        case .rare: Color(red: 0.30, green: 0.56, blue: 0.95)
        case .epic: Color(red: 0.66, green: 0.42, blue: 0.93)
        case .legendary: Color(red: 0.96, green: 0.70, blue: 0.20)
        }
    }
    static func < (a: Self, b: Self) -> Bool { a.points < b.points }
}

/// What the lookup thinks the car is.
struct SpotGuess: Codable, Hashable {
    var is_vehicle = true
    var make = ""
    var model = ""
    var trim = ""
    var years = ""
    var body = ""
    var confidence = 0.0
    var rarity: SpotRarity = .common
    var why_rare = ""
    var tells = ""
    /// false when it's the phone's own guess (body style only).
    var fromAI = true

    enum CodingKeys: String, CodingKey { case is_vehicle, make, model, trim, years, body, confidence, rarity, why_rare, tells }
}

/// One car in your collection (stays on the phone unless you share it).
struct SpottedCar: Codable, Identifiable, Hashable {
    var id = UUID()
    var date = Date()
    var make: String
    var model: String
    var trim = ""
    var years = ""
    var rarity: SpotRarity
    var note = ""
    var tells = ""
    var fromAI = true
    var sharedID: UUID?

    var name: String { [make, model, trim].filter { !$0.isEmpty }.joined(separator: " ") }
    var key: String { "\(make.lowercased())|\(model.lowercased())" }
}

/// Feed row (migration 0010).
struct SpotPost: Codable, Identifiable, Hashable {
    struct Author: Codable, Hashable { var handle: String }
    var id: UUID
    var author: UUID
    var make: String
    var model: String
    var years: String?
    var rarity: SpotRarity
    var caption: String?
    var photo_key: String
    var status: String
    var created_at: Date
    var profiles: Author?
}

@MainActor
@Observable
final class SpotStore {
    static let shared = SpotStore()
    private(set) var cars: [SpottedCar] = []
    private(set) var feed: [SpotPost] = []
    private(set) var feedProblem: String?
    var community: Community { .shared }

    private static var dir: URL {
        let d = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("spotted", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    private static var file: URL { dir.appendingPathComponent("collection.json") }
    static func photoURL(_ id: UUID) -> URL { dir.appendingPathComponent("\(id.uuidString.lowercased()).jpg") }

    init() {
        if let data = try? Data(contentsOf: Self.file),
           let saved = try? JSONDecoder().decode([SpottedCar].self, from: data) { cars = saved }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(cars) { try? data.write(to: Self.file, options: .atomic) }
    }

    // MARK: Collection

    /// First of a model scores its rarity; repeats score 1.
    nonisolated static func score(_ cars: [SpottedCar]) -> (points: Int, models: Int) {
        var seen: [String: SpotRarity] = [:]
        var dupes = 0
        for c in cars {
            if let r = seen[c.key] { dupes += 1; if c.rarity > r { seen[c.key] = c.rarity } } else { seen[c.key] = c.rarity }
        }
        return (seen.values.reduce(0) { $0 + $1.points } + dupes, seen.count)
    }

    var score: (points: Int, models: Int) { Self.score(cars) }
    func isNew(_ make: String, _ model: String) -> Bool {
        !cars.contains { $0.key == "\(make.lowercased())|\(model.lowercased())" }
    }

    func add(_ car: SpottedCar, photo: UIImage) {
        if let data = photo.jpegData(compressionQuality: 0.8) { try? data.write(to: Self.photoURL(car.id), options: .atomic) }
        cars.insert(car, at: 0)
        save()
        print("SpeedWatch SPOTTED added \(car.name) \(car.rarity.rawValue)"); fflush(stdout)
    }

    func update(_ car: SpottedCar) {
        if let i = cars.firstIndex(where: { $0.id == car.id }) { cars[i] = car; save() }
    }

    func remove(_ car: SpottedCar) async {
        if car.sharedID != nil { try? await unshare(car) }
        cars.removeAll { $0.id == car.id }
        try? FileManager.default.removeItem(at: Self.photoURL(car.id))
        save()
    }

    func photo(_ car: SpottedCar) -> UIImage? {
        (try? Data(contentsOf: Self.photoURL(car.id))).flatMap(UIImage.init(data:))
    }

    // MARK: Lookup

    /// Asks the server's AI; if it isn't set up (or you're offline), falls
    /// back to the phone's own image classifier, which only knows body style.
    func identify(_ image: UIImage) async -> (guess: SpotGuess?, note: String?) {
        let small = Self.resized(image, maxSide: 1280)
        let prepared = await PhotoPrep.blurPlates(small) ?? small
        if let jpeg = prepared.jpegData(compressionQuality: 0.75) {
            do {
                try await community.ensureSignedIn()
                let data = try await community.api.function("spot-car", json: ["image": jpeg.base64EncodedString()])
                var g = try JSONDecoder().decode(SpotGuess.self, from: data)
                g.fromAI = true
                if !g.is_vehicle { return (nil, "No car in that one. Get closer, or crop to the car.") }
                return (g, nil)
            } catch SupabaseError.http(let code, let msg) {
                let local = await Self.localGuess(small)
                switch code {
                case 404, 501: return (local, "AI lookup isn't switched on yet, so this is the phone's guess. Type the make and model.")
                case 403, 429: return (local, msg)
                default: return (local, "Lookup failed (\(code)). Type the make and model.")
                }
            } catch SupabaseError.aiDeclined {
                return (await Self.localGuess(small), "AI lookup is off, so this is the phone's guess. Turn it on in You › Privacy, or type the make and model.")
            } catch {
                return (await Self.localGuess(small), "Couldn't reach the lookup. Type the make and model.")
            }
        }
        return (await Self.localGuess(small), nil)
    }

    nonisolated static func resized(_ image: UIImage, maxSide: CGFloat) -> UIImage {
        let s = image.size
        let scale = min(1, maxSide / max(s.width, s.height))
        let size = CGSize(width: (s.width * scale).rounded(), height: (s.height * scale).rounded())
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        return UIGraphicsImageRenderer(size: size, format: fmt).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
    }

    nonisolated static func localGuess(_ image: UIImage) async -> SpotGuess? {
        guard let cg = image.cgImage else { return nil }
        let labels: [VNClassificationObservation] = await Task.detached {
            let req = VNClassifyImageRequest()
            try? VNImageRequestHandler(cgImage: cg).perform([req])
            return req.results ?? []
        }.value
        let vehicleWords = ["car", "truck", "vehicle", "motorcycle", "suv", "jeep", "van", "convertible", "limousine", "race"]
        guard let top = labels.filter({ l in vehicleWords.contains { l.identifier.lowercased().contains($0) } })
            .max(by: { $0.confidence < $1.confidence }) else { return nil }
        var g = SpotGuess()
        g.body = top.identifier.replacingOccurrences(of: "_", with: " ").capitalized
        g.confidence = Double(top.confidence)
        g.fromAI = false
        return g
    }

    // MARK: Feed

    func loadFeed() async {
        do {
            try await community.ensureSignedIn()
            let data = try await community.api.rest("car_spots?select=id,author,make,model,years,rarity,caption,photo_key,status,created_at,profiles(handle)&order=created_at.desc&limit=60")
            feed = try Community.decoder.decode([SpotPost].self, from: data)
            feedProblem = nil
        } catch SupabaseError.http(let code, _) where code == 404 {
            feedProblem = "The Spotted feed switches on once the server update is in. Your collection works now."
        } catch {
            feedProblem = "Couldn't load the feed: \(error.localizedDescription)"
        }
    }

    func share(_ car: SpottedCar, caption: String) async throws {
        try await community.ensureSignedIn()
        guard let uid = community.api.session?.userID, let img = photo(car),
              let jpeg = await PhotoPrep.prepare(img) else { throw SupabaseError.notSignedIn }
        let key = "\(uid.lowercased())/spot-\(car.id.uuidString.lowercased()).jpg"
        try await community.api.uploadPhoto(jpeg, key: key)
        var row: [String: Any] = ["make": String(car.make.prefix(40)), "model": String(car.model.prefix(60)),
                                  "rarity": car.rarity.rawValue, "photo_key": key]
        if !car.years.isEmpty { row["years"] = String(car.years.prefix(20)) }
        if !caption.isEmpty { row["caption"] = String(caption.prefix(300)) }
        let data: Data
        do {
            data = try await community.api.rest("car_spots", method: "POST", json: row, prefer: "return=representation")
        } catch {
            // Refused (the word filter, a limit): clear the photo so a retry can upload it again.
            if error is SupabaseError { try? await community.api.deletePhotos([key]) }
            throw error
        }
        let id = (try? Community.decoder.decode([SpotPost].self, from: data))?.first?.id
        var c = car
        c.sharedID = id
        update(c)
        await loadFeed()
    }

    func unshare(_ car: SpottedCar) async throws {
        guard let id = car.sharedID else { return }
        let data = try await community.api.rest("car_spots?id=eq.\(id)&select=photo_key", method: "DELETE", prefer: "return=representation")
        if let rows = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] {
            try? await community.api.deletePhotos(rows.compactMap { $0["photo_key"] as? String })
        }
        var c = car
        c.sharedID = nil
        update(c)
        await loadFeed()
    }

    func delete(_ p: SpotPost) async {
        _ = try? await community.api.rest("car_spots?id=eq.\(p.id)", method: "DELETE")
        if let i = cars.firstIndex(where: { $0.sharedID == p.id }) { cars[i].sharedID = nil; save() }
        await loadFeed()
    }
}

// MARK: - Views

/// Garage > Car spotting.
struct SpottingScreen: View {
    var store: SpotStore = .shared
    @State private var tab = 0
    @State private var item: PhotosPickerItem?
    @State private var cameraOpen = false
    @State private var picked: IdentifiedImage?

    var body: some View {
        List {
            Section { header }
            Section {
                Picker("View", selection: $tab) {
                    Text("My collection").tag(0)
                    Text("Spotted feed").tag(1)
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
            if tab == 0 { collection } else { feedSection }
        }
        .appBackground()
        .navigationTitle("Car spotting")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if UIImagePickerController.isSourceTypeAvailable(.camera) {
                        Button("Take a photo", systemImage: "camera") { cameraOpen = true }
                    }
                    PhotosPicker(selection: $item, matching: .images) { Label("Choose from library", systemImage: "photo") }
                } label: { Label("Spot a car", systemImage: "camera.viewfinder") }
                .accessibilityIdentifier("spotACar")
            }
        }
        .fullScreenCover(isPresented: $cameraOpen) { CameraPicker { picked = IdentifiedImage(image: $0) }.ignoresSafeArea() }
        .sheet(item: $picked) { p in
            SpotIdentifySheet(image: p.image, store: store)
        }
        .onChange(of: item) { _, new in
            Task {
                if let data = try? await new?.loadTransferable(type: Data.self), let img = UIImage(data: data) { picked = IdentifiedImage(image: img) }
                item = nil
            }
        }
        .task(id: tab) { if tab == 1 { await store.loadFeed() } }
        .refreshable { if tab == 1 { await store.loadFeed() } }
    }

    private var header: some View {
        let s = store.score
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 0) {
                stat("\(store.cars.count)", "SPOTTED")
                stat("\(s.models)", "MODELS")
                stat(s.points.formatted(), "POINTS")
            }
            HStack(spacing: 3) {
                ForEach(SpotRarity.allCases) { r in
                    let n = store.cars.filter { $0.rarity == r }.count
                    VStack(spacing: 3) {
                        RoundedRectangle(cornerRadius: 2).fill(n > 0 ? r.color : r.color.opacity(0.2)).frame(height: 5)
                        Text("\(n) \(r.title.lowercased())").font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
                    }
                }
            }
        }
        .accessibilityIdentifier("spotHeader")
    }

    private func stat(_ v: String, _ k: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(v).font(Theme.instrument(24, weight: .bold))
            DashLabel(k)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var collection: some View {
        if store.cars.isEmpty {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Nothing spotted yet").font(.headline)
                    Text("See something good at a light or a meet? Snap it. The app names the car, and rarer finds are worth more. First of each model scores full points.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
        } else {
            Section {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    ForEach(store.cars) { c in
                        NavigationLink { SpotDetailView(car: c, store: store) } label: { SpotCard(car: c, image: store.photo(c)) }
                            .buttonStyle(.plain)
                    }
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            } footer: {
                Text("Your collection stays on this phone. Share single cars to the feed if you want.")
            }
        }
    }

    @ViewBuilder private var feedSection: some View {
        if let p = store.feedProblem {
            Section { Text(p).font(.subheadline).foregroundStyle(.secondary) }
        } else if store.feed.isEmpty {
            Section { Text("Nobody has shared a spot yet. Be the first.").font(.subheadline).foregroundStyle(.secondary) }
        }
        ForEach(store.feed) { p in
            Section { SpotFeedCard(post: p, store: store) }
        }
    }
}

struct IdentifiedImage: Identifiable {
    let id = UUID()
    let image: UIImage
}

/// Collection tile: photo, rarity edge, name.
struct SpotCard: View {
    let car: SpottedCar
    let image: UIImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topTrailing) {
                Color.primary.opacity(0.06)
                if let image { Image(uiImage: image).resizable().scaledToFill() }
                if car.sharedID != nil {
                    Image(systemName: "globe").font(.caption2).padding(5).background(.black.opacity(0.5), in: Circle())
                        .foregroundStyle(.white).padding(6)
                }
            }
            .frame(height: 110)
            .clipped()
            Rectangle().fill(car.rarity.color).frame(height: 3)
            VStack(alignment: .leading, spacing: 2) {
                Text(car.make.uppercased()).font(Theme.label(.caption2)).foregroundStyle(.secondary).lineLimit(1)
                Text([car.model, car.trim].filter { !$0.isEmpty }.joined(separator: " ")).font(.subheadline.weight(.semibold)).lineLimit(1)
                HStack {
                    Text(car.rarity.title).font(.caption2.weight(.semibold)).foregroundStyle(car.rarity.color)
                    Spacer()
                    Text(car.date.formatted(.dateTime.month(.abbreviated).day())).font(.caption2).foregroundStyle(.secondary)
                }
            }
            .padding(8)
        }
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 10))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Theme.panelStroke))
        .accessibilityElement(children: .combine)
    }
}

/// Look up a fresh photo, let the user fix it, save.
struct SpotIdentifySheet: View {
    let image: UIImage
    var store: SpotStore
    @Environment(\.dismiss) private var dismiss
    @State private var looking = true
    @State private var guess: SpotGuess?
    @State private var note: String?
    @State private var make = ""
    @State private var model = ""
    @State private var trim = ""
    @State private var years = ""
    @State private var rarity: SpotRarity = .common
    @State private var shareIt = false
    @State private var caption = ""
    @State private var saving = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 240).frame(maxWidth: .infinity)
                        .listRowInsets(EdgeInsets())
                }
                if looking {
                    Section { HStack { ProgressView(); Text("Looking it up…").foregroundStyle(.secondary) } }
                } else {
                    if let g = guess, g.fromAI, !g.make.isEmpty {
                        Section {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(g.rarity.title.uppercased()).font(Theme.label(.caption)).foregroundStyle(g.rarity.color)
                                    Spacer()
                                    Text("\(Int((g.confidence * 100).rounded()))% sure").font(.caption).foregroundStyle(.secondary)
                                }
                                Text([g.make, g.model, g.trim].filter { !$0.isEmpty }.joined(separator: " ")).font(.title3.weight(.bold))
                                if !g.years.isEmpty { Text(g.years).font(.subheadline).foregroundStyle(.secondary) }
                                if !g.why_rare.isEmpty { Text(g.why_rare).font(.subheadline) }
                                if !g.tells.isEmpty { Text("Tells: \(g.tells)").font(.caption).foregroundStyle(.secondary) }
                                if store.isNew(g.make, g.model) {
                                    Text("New to your collection: +\(g.rarity.points) pts").font(.caption.weight(.semibold)).foregroundStyle(Theme.accent)
                                }
                            }
                        }
                    }
                    if let note { Section { Text(note).font(.footnote).foregroundStyle(.secondary) } }
                    Section {
                        TextField("Make", text: $make)
                        TextField("Model", text: $model)
                        TextField("Trim (optional)", text: $trim)
                        TextField("Years (optional)", text: $years)
                        Picker("Rarity", selection: $rarity) { ForEach(SpotRarity.allCases) { Text($0.title).tag($0) } }
                    } header: {
                        Text(guess?.fromAI == true ? "Wrong? Fix it" : "What is it?")
                    }
                    Section {
                        Toggle("Share to the Spotted feed", isOn: $shareIt)
                        if shareIt { TextField("Caption (optional)", text: $caption) }
                    } footer: {
                        Text("Shared photos have plates the phone can read blurred and location removed. Don't post people's faces.")
                    }
                    if let error { Text(error).foregroundStyle(.orange) }
                }
            }
            .navigationTitle("Spotted")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if saving { ProgressView() } else {
                        Button("Save") { Task { await save() } }
                            .disabled(looking || make.trimmingCharacters(in: .whitespaces).isEmpty || model.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
            .task {
                let r = await store.identify(image)
                guess = r.guess; note = r.note
                if let g = r.guess, g.fromAI {
                    make = g.make; model = g.model; trim = g.trim; years = g.years; rarity = g.rarity
                } else if let g = r.guess, !g.body.isEmpty, note == nil {
                    note = "Looks like: \(g.body)"
                }
                looking = false
            }
        }
    }

    private func save() async {
        saving = true
        defer { saving = false }
        var car = SpottedCar(make: make.trimmingCharacters(in: .whitespaces), model: model.trimmingCharacters(in: .whitespaces),
                             trim: trim, years: years, rarity: rarity, tells: guess?.tells ?? "",
                             fromAI: guess?.fromAI == true && guess?.make == make && guess?.model == model)
        car.note = guess?.why_rare ?? ""
        let keep = await PhotoPrep.blurPlates(SpotStore.resized(image, maxSide: 2048)) ?? image
        store.add(car, photo: keep)
        if shareIt {
            do {
                try await store.community.ensureSignedIn()
                if store.community.profile == nil { error = "Saved. Pick a handle in You > Account to share."; return }
                try await store.share(car, caption: caption)
            } catch {
                self.error = "Saved to your collection, but sharing failed: \(error.localizedDescription)"
                return
            }
        }
        dismiss()
    }
}

struct SpotDetailView: View {
    @State var car: SpottedCar
    var store: SpotStore
    @Environment(\.dismiss) private var dismiss
    @State private var busy = false
    @State private var error: String?
    @State private var needsProfile = false
    @State private var confirmDelete = false

    var body: some View {
        List {
            if let img = store.photo(car) {
                Section {
                    Image(uiImage: img).resizable().scaledToFit().listRowInsets(EdgeInsets())
                }
            }
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(car.rarity.title.uppercased() + " · \(car.rarity.points) PTS").font(Theme.label(.caption)).foregroundStyle(car.rarity.color)
                    Text(car.name).font(.title3.weight(.bold))
                    if !car.years.isEmpty { Text(car.years).foregroundStyle(.secondary) }
                    if !car.note.isEmpty { Text(car.note).font(.subheadline) }
                    if !car.tells.isEmpty { Text("Tells: \(car.tells)").font(.caption).foregroundStyle(.secondary) }
                    Text("Spotted \(car.date.formatted(date: .abbreviated, time: .shortened))" + (car.fromAI ? "" : " · named by you"))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Section {
                if car.sharedID == nil {
                    Button { Task { await share() } } label: { Label("Share to the Spotted feed", systemImage: "globe") }.disabled(busy)
                } else {
                    Button { Task { busy = true; try? await store.unshare(car); car.sharedID = nil; busy = false } } label: {
                        Label("Remove from the feed", systemImage: "globe.badge.chevron.backward")
                    }.disabled(busy)
                }
                if let img = store.photo(car) {
                    ShareLink(item: Image(uiImage: img), preview: SharePreview(car.name, image: Image(uiImage: img))) {
                        Label("Send the photo", systemImage: "square.and.arrow.up")
                    }
                }
                Button("Delete from collection", role: .destructive) { confirmDelete = true }
                if let error { Text(error).font(.footnote).foregroundStyle(.orange) }
            }
        }
        .appBackground()
        .navigationTitle(car.make)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $needsProfile) { ProfileSetupSheet(community: store.community) { Task { await share() } } }
        .confirmationDialog("Delete \(car.name)?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { Task { await store.remove(car); dismiss() } }
        }
    }

    private func share() async {
        busy = true
        defer { busy = false }
        do {
            try await store.community.ensureSignedIn()
            guard store.community.profile != nil else { needsProfile = true; return }
            try await store.share(car, caption: "")
            car = store.cars.first { $0.id == car.id } ?? car
        } catch SupabaseError.http(let code, _) where code == 404 {
            error = "The Spotted feed switches on once the server update is in."
        } catch { self.error = error.localizedDescription }
    }
}

struct SpotFeedCard: View {
    let post: SpotPost
    var store: SpotStore
    @State private var image: UIImage?
    @State private var reporting = false

    private var mine: Bool { post.author.uuidString.lowercased() == store.community.api.session?.userID.lowercased() }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                HandleMenu(handle: post.profiles?.handle ?? "driver", user: post.author) { Text("@\(post.profiles?.handle ?? "driver")").font(.subheadline.weight(.semibold)) }
                Spacer()
                Text(post.created_at, style: .relative).font(.caption2).foregroundStyle(.secondary)
                Menu {
                    if mine {
                        Button("Delete", role: .destructive) { Task { await store.delete(post) } }
                    } else {
                        Button("Report", systemImage: "flag") { reporting = true }
                        Button("Block @\(post.profiles?.handle ?? "user")", systemImage: "hand.raised", role: .destructive) {
                            Task { try? await store.community.block(post.author); await store.loadFeed() }
                        }
                    }
                } label: { Image(systemName: "ellipsis").padding(6) }
                .accessibilityLabel("Options")
            }
            ZStack {
                Rectangle().fill(.gray.opacity(0.15))
                if let image { Image(uiImage: image).resizable().scaledToFill() } else { ProgressView() }
            }
            .frame(height: 220)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(post.make) \(post.model)").font(.headline)
                    if let y = post.years, !y.isEmpty { Text(y).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer()
                Text(post.rarity.title.uppercased()).font(Theme.label(.caption)).foregroundStyle(post.rarity.color)
            }
            if let c = post.caption, !c.isEmpty { Text(c).font(.subheadline) }
            if post.status != "visible" {
                Label("Waiting for review: only you can see this", systemImage: "hourglass").font(.caption).foregroundStyle(.orange)
            }
        }
        .padding(.vertical, 4)
        .task(id: post.photo_key) { image = await store.community.image(post.photo_key) }
        .confirmationDialog("Why are you reporting this?", isPresented: $reporting, titleVisibility: .visible) {
            ForEach(Community.reportReasons, id: \.self) { r in
                Button(r.capitalized) { Task { try? await store.community.report(type: "spot", id: post.id, reason: r) } }
            }
        }
    }
}

/// The system camera.
struct CameraPicker: UIViewControllerRepresentable {
    var picked: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let p = UIImagePickerController()
        p.sourceType = .camera
        p.delegate = context.coordinator
        return p
    }

    func updateUIViewController(_ vc: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(picked: picked, done: { dismiss() }) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let picked: (UIImage) -> Void
        let done: () -> Void
        init(picked: @escaping (UIImage) -> Void, done: @escaping () -> Void) { self.picked = picked; self.done = done }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let img = info[.originalImage] as? UIImage { picked(img) }
            done()
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { done() }
    }
}
