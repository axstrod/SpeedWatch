import SwiftUI
import UniformTypeIdentifiers

/// The real places a car can stand in. Each is one 360 degree photo that also lights the car.
enum CarModelPlace: String, CaseIterable, Identifiable {
    case mountain, rooftop, track, shop
    var id: String { rawValue }
    var title: String {
        switch self { case .mountain: "Mountain"; case .rooftop: "Rooftop"; case .track: "Track"; case .shop: "Workshop" }
    }
}

/// A car's 3D model: add one, look around it, paint it, take its picture.
struct CarModelScreen: View {
    let vehicleID: UUID
    let title: String
    /// Words for the model search, like "Honda Civic".
    let search: String
    var onPhoto: () -> Void = {}

    @State private var stage = CarModelStage()
    @State private var info: CarModels.Info?
    @State private var hasModel = false
    @State private var place: CarModelPlace = .mountain
    @State private var picking = false
    @State private var finding = false
    @State private var working = false
    @State private var problem: String?
    @State private var paintIndex: Int?
    @State private var color = Color.red
    @State private var painted: (index: Int, hex: String)?
    @State private var save: Task<Void, Never>?
    @State private var adjust = CarModels.Adjust()
    @State private var picture: UIImage?
    @State private var usedPhoto = false
    @State private var askRemove = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        List {
            Section {
                ZStack {
                    CarModelView(stage: stage).id(stage.generation)
                    if stage.phase == .loading || stage.phase == .starting || working {
                        ProgressView().tint(.white).padding(14).background(.black.opacity(0.45), in: Circle())
                    }
                    if !hasModel, stage.phase == .ready {
                        Text("Sample car").font(.caption.weight(.semibold)).foregroundStyle(.white)
                            .padding(.horizontal, 10).padding(.vertical, 5).background(.black.opacity(0.5), in: Capsule())
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).padding(10)
                            .allowsHitTesting(false)
                    }
                    if case .failed(let why) = stage.phase {
                        Text(why).font(.subheadline).multilineTextAlignment(.center).foregroundStyle(.white).padding(24)
                    }
                }
                .frame(height: 300)
                .background(.black)
                .listRowInsets(EdgeInsets())
                Picker("Place", selection: $place) {
                    ForEach(CarModelPlace.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("carModelPlace")
            } footer: {
                Text("Drag to look around, pinch to get closer.")
            }
            if hasModel { ownModel } else { addModel }
        }
        .appBackground()
        .navigationTitle(title.isEmpty ? "3D model" : title)
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $picking, allowedContentTypes: [UTType(filenameExtension: "glb") ?? .data, .data]) { r in
            if case .success(let url) = r { Task { await bring(url) } }
        }
        .sheet(isPresented: $finding) {
            CarModelFindScreen(words: search.trimmingCharacters(in: .whitespaces)) { file, model in
                // Let the search close first, so a message about the file can show.
                Task { try? await Task.sleep(for: .milliseconds(700)); await bring(file, from: model); try? FileManager.default.removeItem(at: file) }
            }
        }
        .alert("Can't use that file", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(problem ?? "") }
        .task {
            #if DEBUG
            if Sketchfab.testPage != nil { CarModels.delete(vehicleID); return }   // the login test doesn't need the 3D view
            switch UserDefaults.standard.string(forKey: "SWModelDemo") {
            case "own": if let u = Bundle.main.url(forResource: "car3d.sample", withExtension: "glb") { await bring(u); return }
            case "bad": if let u = Bundle.main.url(forResource: "car3d.scenes", withExtension: "json") { await bring(u) }
            case "none", "find": CarModels.delete(vehicleID)
            default: break
            }
            #endif
            await open()
        }
        .onChange(of: place) { _, p in
            picture = nil; usedPhoto = false
            if hasModel, var i = info { i.place = p.rawValue; info = i; CarModels.save(i, for: vehicleID) }
            Task { await stage.setPlace(p.rawValue) }
        }
        .onChange(of: stage.tapped?.index) { _, _ in
            guard hasModel, let t = stage.tapped else { return }
            flush(); paintIndex = t.index; color = Color(hex: t.color) ?? color
        }
        .onChange(of: stage.reopen) { _, _ in Task { await open(keepPicture: true) } }
        .onDisappear { flush(); stage.close() }
    }

    @ViewBuilder private var addModel: some View {
        Section {
            Button { picking = true } label: { Label("Pick a 3D file (.glb)", systemImage: "square.and.arrow.down") }
                .accessibilityIdentifier("carModelImport")
            findButton
        } header: {
            Text("Add your car")
        } footer: {
            if Sketchfab.isOn {
                Text("Search Sketchfab's free cars and add one with a tap. Your search words go to Sketchfab. Only use files you're allowed to use, and skip ones copied from video games. The file stays on this phone.")
            } else {
                Text("On Sketchfab, sign in, tap Download 3D Model and choose GLB. Then come back and pick the file from Downloads. Only use models you're allowed to use, and skip ones copied from video games. The file stays on this phone.")
            }
        }
    }
    private var findButton: some View {
        Button { if Sketchfab.isOn { finding = true } else if let u = Self.searchURL(search) { openURL(u) } } label: {
            Label("Find a free model on Sketchfab", systemImage: "magnifyingglass")
        }
        .accessibilityIdentifier("carModelFind")
    }

    @ViewBuilder private var ownModel: some View {
        Section {
            ColorPicker("Paint", selection: Binding(get: { color }, set: { color = $0; repaint($0) }), supportsOpacity: false)
                .disabled(paintIndex == nil)
                .accessibilityIdentifier("carModelPaint")
            Button("Original colors") { resetPaint() }
        } footer: {
            Text("Tap a part of the car to paint that part instead.")
        }
        Section {
            LabeledContent("Length") {
                Stepper(String(format: "%.1f ft", adjust.length * 3.28084), value: Binding(get: { adjust.length }, set: { change(\.length, $0) }), in: 1.8...7, step: 0.0762)
            }
            Button { change(\.turns, (adjust.turns + 1) % 4) } label: { Label("Turn a quarter", systemImage: "rotate.right") }
            Button { change(\.up, (adjust.up + 1) % 3) } label: { Label("Tip onto another side", systemImage: "cube") }
            Button { change(\.flip, !adjust.flip) } label: { Label("Flip upside down", systemImage: "arrow.up.arrow.down") }
        } header: {
            Text("If it stands wrong")
        }
        Section {
            if let picture {
                Image(uiImage: picture).resizable().scaledToFit()
                    .listRowInsets(EdgeInsets())
                    .accessibilityLabel("The picture you took")
                ShareLink(item: Image(uiImage: picture), preview: SharePreview("My car", image: Image(uiImage: picture))) {
                    Label("Share or save this picture", systemImage: "square.and.arrow.up")
                }
                Button { VehiclePhotos.save(picture, for: vehicleID); usedPhoto = true; onPhoto() } label: {
                    Label(usedPhoto ? "Now your car's photo" : "Use as this car's photo", systemImage: usedPhoto ? "checkmark" : "photo")
                }
                .disabled(usedPhoto)
            }
            Button { Task { working = true; usedPhoto = false; picture = await stage.photo().map { Self.signed($0, info) }; working = false } } label: {
                Label(picture == nil ? "Take a picture" : "Take another picture", systemImage: "camera")
            }
            .disabled(working || stage.phase != .ready)
            .accessibilityIdentifier("carModelPicture")
            if let page = Self.sketchfabPage(info) {
                Link(destination: page) { Label("See this model on Sketchfab", systemImage: "arrow.up.right.square") }
                    .accessibilityIdentifier("carModelSource")
            }
        } footer: {
            if let c = Self.credit(info) { Text(c) }
        }
        Section {
            Button { picking = true } label: { Label("Pick a different file", systemImage: "arrow.triangle.2.circlepath") }
            findButton
            Button("Remove 3D model", role: .destructive) { askRemove = true }
                .confirmationDialog("Remove this car's 3D model from this phone?", isPresented: $askRemove, titleVisibility: .visible) {
                    Button("Remove", role: .destructive) { save?.cancel(); painted = nil; CarModels.delete(vehicleID); Task { await open() } }
                }
        } footer: {
            Text("The file stays on this phone.")
        }
    }

    // MARK: Actions

    /// Opens the saved model, or the sample car when there is none.
    /// When the view only closed by itself, a picture taken before that is still good.
    private func open(keepPicture: Bool = false) async {
        if !keepPicture { picture = nil; usedPhoto = false }
        hasModel = CarModels.has(vehicleID)
        info = hasModel ? CarModels.info(vehicleID) : nil
        place = info?.place.flatMap(CarModelPlace.init) ?? place
        guard let file = hasModel ? CarModels.file(vehicleID) : Bundle.main.url(forResource: "car3d.sample", withExtension: "glb") else { return }
        if let r = await stage.show(file, place: place.rawValue, adjust: info?.adjust) { took(r) }
    }

    private func took(_ r: CarModelStage.Report) {
        adjust = r.info.adjust ?? adjust
        paintIndex = r.info.paint
        if let c = r.paintColor.flatMap({ Color(hex: $0) }) { color = c }
    }

    private func bring(_ url: URL, from model: Sketchfab.Model? = nil) async {
        flush(); working = true
        defer { working = false }
        let id = vehicleID
        do { try await Task.detached { try CarModels.bringIn(url, for: id) }.value }
        catch { problem = (error as? GLBFile.Problem ?? .unreadable).message; return }
        guard let spot = CarModels.waiting(id) else { return }
        guard let r = await stage.show(spot, place: place.rawValue, adjust: nil) else {
            if case .failed(let why) = stage.phase { problem = why }
            try? FileManager.default.removeItem(at: spot)
            await open()
            return
        }
        var i = r.info; i.place = place.rawValue
        if let model {
            i.title = model.name; i.author = model.author; i.license = "CC BY 4.0"; i.source = model.viewerUrl
        }
        let kept = i, m = r.matrix
        do { try await Task.detached { try CarModels.accept(id, matrix: m, info: kept) }.value }
        catch { problem = GLBFile.Problem.unreadable.message; await open(); return }
        info = kept; hasModel = true; picture = nil; took(r)
    }

    private func repaint(_ c: Color) {
        guard let i = paintIndex else { return }
        let hex = c.hexString
        stage.paint(i, hex); painted = (i, hex); picture = nil
        save?.cancel()
        save = Task { try? await Task.sleep(for: .seconds(1)); if !Task.isCancelled { flush() } }
    }
    /// Writes the last color into the file.
    private func flush() {
        save?.cancel()
        guard let p = painted else { return }
        painted = nil
        CarModels.change(vehicleID) { $0.paint(p.index, hex: p.hex) }
    }
    private func resetPaint() {
        flush()
        CarModels.change(vehicleID) { glb in for i in (glb.json["materials"] as? [Any] ?? []).indices { glb.paint(i, hex: nil) } }
        Task { await open() }
    }
    private func change<V>(_ key: WritableKeyPath<CarModels.Adjust, V>, _ value: V) {
        adjust[keyPath: key] = value; picture = nil
        let a = adjust
        Task {
            guard let r = await stage.adjust(a), a == adjust, var i = info else { return }
            i.length = r.info.length; i.width = r.info.width; i.height = r.info.height; i.adjust = a
            info = i
            CarModels.save(i, for: vehicleID)
            CarModels.change(vehicleID) { $0.stand(r.matrix) }
        }
    }

    static func searchURL(_ words: String) -> URL? {
        var c = URLComponents(string: "https://sketchfab.com/search")
        let w = words.trimmingCharacters(in: .whitespaces)
        c?.queryItems = [.init(name: "features", value: "downloadable"), .init(name: "q", value: w.isEmpty ? "car" : w), .init(name: "type", value: "models")]
        return c?.url
    }
    static func credit(_ i: CarModels.Info?) -> String? {
        guard let i, i.title != nil || i.author != nil else { return nil }
        let name = [i.title.map { "\u{201C}\($0)\u{201D}" }, i.author.map { "by \($0)" }].compactMap { $0 }.joined(separator: " ")
        return "3D model: " + name + (i.license.map { ". License: \($0)" } ?? "") + (sketchfabPage(i) != nil ? ". From Sketchfab. CurveCrew may have resized or repainted it." : i.source.map { ". \($0)" } ?? "")
    }
    static func sketchfabPage(_ i: CarModels.Info?) -> URL? {
        i?.source.flatMap { URL(string: $0) }.flatMap { Sketchfab.isPage($0) ? $0 : nil }
    }
    /// The line that goes on a picture, so the creator is named wherever it's shared.
    static func signature(_ i: CarModels.Info?) -> String? {
        guard let i, sketchfabPage(i) != nil, let author = i.author else { return nil }
        let title = i.title.map { $0.count > 60 ? $0.prefix(59) + "\u{2026}" : $0 }
        return "3D model: " + (title.map { "\u{201C}\($0)\u{201D} " } ?? "") + "by \(author)" + (i.license.map { ", \($0)" } ?? "") + ", Sketchfab"
    }
    /// The picture with the creator's credit in the corner, when the model came from Sketchfab.
    static func signed(_ p: UIImage, _ i: CarModels.Info?) -> UIImage {
        guard let words = signature(i) else { return p }
        let f = UIGraphicsImageRendererFormat(); f.scale = p.scale; f.opaque = true
        return UIGraphicsImageRenderer(size: p.size, format: f).image { _ in
            p.draw(at: .zero)
            let size = p.size.width / 62, pad = size * 0.9
            let shadow = NSShadow(); shadow.shadowColor = UIColor.black.withAlphaComponent(0.8); shadow.shadowBlurRadius = size / 4
            let style = NSMutableParagraphStyle(); style.alignment = .right; style.lineBreakMode = .byTruncatingTail
            NSAttributedString(string: words, attributes: [.font: UIFont.systemFont(ofSize: size, weight: .medium), .foregroundColor: UIColor.white.withAlphaComponent(0.9),
                                                           .shadow: shadow, .paragraphStyle: style])
                .draw(in: CGRect(x: pad, y: p.size.height - size * 1.3 - pad, width: p.size.width - pad * 2, height: size * 1.4))
        }
    }
}

/// The row in a car's editor that opens its 3D model.
struct CarModelSection: View {
    let vehicle: Vehicle
    var onPhoto: () -> Void = {}
    var body: some View {
        Section {
            NavigationLink {
                CarModelScreen(vehicleID: vehicle.id, title: vehicle.title, search: "\(vehicle.make) \(vehicle.model)", onPhoto: onPhoto)
            } label: {
                Label(CarModels.has(vehicle.id) ? "See it in 3D" : "Add a 3D model", systemImage: "rotate.3d")
            }
            .accessibilityIdentifier("vehicle3D")
        } footer: {
            Text("Your car in 3D, standing in real places. Use your own file or find a free one.")
        }
    }
}

extension Color {
    fileprivate init?(hex: String) {
        guard hex.count == 7, let v = Int(hex.dropFirst(), radix: 16) else { return nil }
        self.init(.sRGB, red: Double((v >> 16) & 255) / 255, green: Double((v >> 8) & 255) / 255, blue: Double(v & 255) / 255)
    }
    fileprivate var hexString: String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a)
        func c(_ x: CGFloat) -> Int { Int((min(1, max(0, x)) * 255).rounded()) }
        return String(format: "#%02x%02x%02x", c(r), c(g), c(b))
    }
}
