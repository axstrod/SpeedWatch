import Foundation

/// The 3D model of each garage car: one .glb file per car, kept on this phone and never uploaded.
/// Saved files are in meters, +Y up, nose toward +Z, standing on the ground at the origin, so other
/// parts of the app can place them on a road as they are.
enum CarModels {
    struct Info: Codable, Equatable {
        var length, width, height: Double
        var triangles: Int
        var title, author, license, source: String?
        /// Which material in the file is the body paint.
        var paint: Int?
        /// The place picked for the 3D view.
        var place: String?
        var adjust: Adjust?
    }
    /// How the file was turned and scaled to stand like a car.
    struct Adjust: Codable, Equatable {
        var up = 1, turns = 0
        var flip = false
        var length = 4.5
    }

    static var folder: URL? {
        guard let base = try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                      appropriateFor: nil, create: true) else { return nil }
        let dir = base.appendingPathComponent("car-models", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
    static func file(_ id: UUID) -> URL? { folder?.appendingPathComponent("\(id.uuidString).glb") }
    private static func infoFile(_ id: UUID) -> URL? { folder?.appendingPathComponent("\(id.uuidString).json") }
    /// A new file waits here until the 3D view has opened it once.
    static func waiting(_ id: UUID) -> URL? { folder?.appendingPathComponent("\(id.uuidString).new.glb") }

    static func has(_ id: UUID) -> Bool { file(id).map { FileManager.default.fileExists(atPath: $0.path) } ?? false }

    static func info(_ id: UUID) -> Info? {
        guard let u = infoFile(id), let d = try? Data(contentsOf: u) else { return nil }
        return try? JSONDecoder().decode(Info.self, from: d)
    }
    static func save(_ info: Info, for id: UUID) {
        guard let u = infoFile(id), let d = try? JSONEncoder().encode(info) else { return }
        try? d.write(to: u, options: .atomic)
    }
    static func delete(_ id: UUID) {
        for u in [file(id), infoFile(id), waiting(id)].compactMap({ $0 }) { try? FileManager.default.removeItem(at: u) }
    }

    /// Checks a picked file and puts a cleaned copy in the waiting spot. The original isn't touched.
    static func bringIn(_ picked: URL, for id: UUID) throws {
        let open = picked.startAccessingSecurityScopedResource()
        defer { if open { picked.stopAccessingSecurityScopedResource() } }
        guard let spot = waiting(id) else { throw GLBFile.Problem.unreadable }
        var glb = try GLBFile(url: picked)
        try glb.check()
        glb.modernizeMaterials()
        try glb.write(to: spot)
    }

    /// Moves the waiting file into place, standing the way the 3D view worked out.
    static func accept(_ id: UUID, matrix: [Double], info: Info) throws {
        guard let spot = waiting(id), let home = file(id) else { throw GLBFile.Problem.unreadable }
        var glb = try GLBFile(url: spot)
        glb.stand(matrix)
        try glb.write(to: home)
        try? FileManager.default.removeItem(at: spot)
        save(info, for: id)
    }

    /// Rewrites a saved file with a new stance or a new paint color.
    static func change(_ id: UUID, _ edit: (inout GLBFile) -> Void) {
        guard let home = file(id), var glb = try? GLBFile(url: home) else { return }
        edit(&glb)
        try? glb.write(to: home)
    }
}

/// Reads and edits the description part of a binary glTF file. The shapes and pictures are copied as
/// they are. Files come from anywhere, so nothing in them is trusted.
struct GLBFile {
    enum Problem: Error, Equatable {
        case notGLB, tooBig, unreadable, separateFiles, compressed, tooDetailed(Int), picturesTooBig, empty

        /// What to tell the person, and what to do about it.
        var message: String {
            switch self {
            case .notGLB: "That isn't a .glb file. Pick a file that ends in .glb. On Sketchfab, choose GLB in the download list."
            case .tooBig: "That file is over 120 MB, which is too big for a phone. Pick a smaller version of the model."
            case .unreadable: "That file is damaged or cut off. Try downloading it again."
            case .separateFiles: "That model is split into several files. Download the .glb version, which is one file."
            case .compressed: "That file is packed in a way CurveCrew can't open. Download the plain .glb version."
            case .tooDetailed(let n): "That model has \(n.formatted()) triangles. The limit is \(GLBFile.maxTriangles.formatted()), so the app stays fast. Pick a simpler one."
            case .picturesTooBig: "The pictures inside that model are too big for a phone. Download the version with 1K textures if there is one."
            case .empty: "There's no 3D shape in that file."
            }
        }
    }

    static let maxBytes = 120_000_000, maxTriangles = 1_500_000, maxPixels = 110_000_000
    private static let known: Set<String> = [
        "KHR_mesh_quantization", "KHR_texture_transform", "EXT_texture_webp", "EXT_meshopt_compression", "KHR_materials_unlit",
        "KHR_materials_clearcoat", "KHR_materials_transmission", "KHR_materials_volume", "KHR_materials_ior", "KHR_materials_specular",
        "KHR_materials_sheen", "KHR_materials_iridescence", "KHR_materials_anisotropy", "KHR_materials_emissive_strength",
        "KHR_materials_dispersion", "KHR_materials_variants", "KHR_materials_pbrSpecularGlossiness", "KHR_lights_punctual",
    ]

    private(set) var json: [String: Any]
    private let data: Data
    /// Everything after the description: the shapes and pictures.
    private let rest: Range<Int>

    init(url: URL) throws {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        guard size <= Self.maxBytes else { throw Problem.tooBig }
        guard let d = try? Data(contentsOf: url, options: .mappedIfSafe) else { throw Problem.unreadable }
        try self.init(data: d)
    }

    init(data d: Data) throws {
        guard d.count <= Self.maxBytes else { throw Problem.tooBig }
        guard d.count >= 20, d.prefix(4) == Data("glTF".utf8), Self.u32(d, 4) == 2 else { throw Problem.notGLB }
        let total = Self.u32(d, 8), n = Self.u32(d, 12)
        guard total <= d.count, n <= 24_000_000, 20 + n <= total, Self.u32(d, 16) == 0x4E4F_534A else { throw Problem.unreadable }
        let text = d.subdata(in: d.startIndex + 20 ..< d.startIndex + 20 + n)
        guard let j = (try? JSONSerialization.jsonObject(with: text)) as? [String: Any] else { throw Problem.unreadable }
        json = j; data = d; rest = 20 + n ..< total
    }

    private static func u32(_ d: Data, _ at: Int) -> Int {
        let i = d.startIndex + at
        return Int(d[i]) | Int(d[i + 1]) << 8 | Int(d[i + 2]) << 16 | Int(d[i + 3]) << 24
    }
    private func list(_ key: String) -> [[String: Any]] { json[key] as? [[String: Any]] ?? [] }
    private static func int(_ v: Any?) -> Int? { (v as? NSNumber).flatMap { Int(exactly: $0.doubleValue) } }

    // MARK: Checks before anything is drawn

    func check() throws {
        let needed = Set(json["extensionsRequired"] as? [String] ?? [])
        guard needed.isSubset(of: Self.known) else { throw Problem.compressed }
        guard !(json["extensionsUsed"] as? [String] ?? []).contains("EXT_mesh_gpu_instancing") else { throw Problem.compressed }
        let buffers = list("buffers"), nodes = list("nodes"), accessors = list("accessors"), meshes = list("meshes")
        guard buffers.count <= 2 else { throw Problem.unreadable }
        for b in buffers where b["uri"] != nil { throw Problem.separateFiles }
        guard nodes.count <= 20_000, meshes.count <= 20_000, accessors.count <= 200_000 else { throw Problem.tooDetailed(triangles) }
        guard accessors.allSatisfy({ (Self.int($0["count"]) ?? 0) <= 12_000_000 }) else { throw Problem.tooDetailed(triangles) }
        let t = triangles
        guard t > 0 else { throw Problem.empty }
        guard t <= Self.maxTriangles else { throw Problem.tooDetailed(t) }
        try checkPictures()
    }

    /// Counted once for every time a shape is placed in the scene.
    var triangles: Int {
        let accessors = list("accessors")
        let per = list("meshes").map { m in
            (m["primitives"] as? [[String: Any]] ?? []).reduce(0) { sum, p in
                let mode = Self.int(p["mode"]) ?? 4
                guard (4...6).contains(mode) else { return sum }
                guard let a = Self.int(p["indices"]) ?? Self.int((p["attributes"] as? [String: Any])?["POSITION"]),
                      accessors.indices.contains(a), let n = Self.int(accessors[a]["count"]), n > 0, n < 1 << 32 else { return sum }
                return sum + (mode == 4 ? n / 3 : n)
            }
        }
        return list("nodes").reduce(0) { s, n in
            guard let m = Self.int(n["mesh"]), per.indices.contains(m) else { return s }
            return min(s + per[m], 1 << 40)
        }
    }

    private func checkPictures() throws {
        let views = list("bufferViews")
        var bin = rest.lowerBound
        if rest.count >= 8 { bin += 8 }
        var pixels = 0
        for i in list("images") {
            guard i["uri"] == nil else { throw Problem.separateFiles }
            guard let v = Self.int(i["bufferView"]), views.indices.contains(v),
                  let length = Self.int(views[v]["byteLength"]), length > 0 else { throw Problem.unreadable }
            let from = Self.int(views[v]["byteOffset"]) ?? 0
            guard from >= 0, length <= rest.count, from <= rest.count, bin + from + length <= rest.upperBound else { throw Problem.unreadable }
            let start = data.startIndex + bin + from
            guard let size = PictureSize.read(data[start ..< start + length]) else { throw Problem.unreadable }
            guard size.width <= 16_384, size.height <= 16_384 else { throw Problem.picturesTooBig }
            pixels += size.width * size.height
            guard pixels <= Self.maxPixels else { throw Problem.picturesTooBig }
        }
    }

    // MARK: Edits

    /// Older models describe their surfaces another way, which today's viewers show as plain white.
    mutating func modernizeMaterials() {
        let old = "KHR_materials_pbrSpecularGlossiness"
        guard var materials = json["materials"] as? [[String: Any]] else { return }
        for i in materials.indices {
            guard var ext = materials[i]["extensions"] as? [String: Any], let s = ext[old] as? [String: Any] else { continue }
            var p: [String: Any] = ["metallicFactor": 0.0, "roughnessFactor": 1 - ((s["glossinessFactor"] as? NSNumber)?.doubleValue ?? 1) * 0.85]
            if let c = s["diffuseFactor"] { p["baseColorFactor"] = c }
            if let t = s["diffuseTexture"] { p["baseColorTexture"] = t }
            ext[old] = nil
            materials[i]["extensions"] = ext.isEmpty ? nil : ext
            materials[i]["pbrMetallicRoughness"] = p
        }
        json["materials"] = materials
        for key in ["extensionsUsed", "extensionsRequired"] {
            if let l = json[key] as? [String] { let left = l.filter { $0 != old }; json[key] = left.isEmpty ? nil : left }
        }
    }

    /// Puts the whole model inside one holder that carries `matrix` (16 numbers, column by column).
    mutating func stand(_ matrix: [Double]) {
        guard matrix.count == 16, matrix.allSatisfy(\.isFinite) else { return }
        var nodes = list("nodes"), scenes = list("scenes")
        let which = Self.int(json["scene"]) ?? 0
        guard scenes.indices.contains(which) else { return }
        let roots = (scenes[which]["nodes"] as? [Any] ?? []).compactMap(Self.int)
        if roots.count == 1, nodes.indices.contains(roots[0]), (nodes[roots[0]]["extras"] as? [String: Any])?["curvecrew"] != nil {
            nodes[roots[0]]["matrix"] = matrix
        } else {
            nodes.append(["name": "CurveCrew", "children": roots, "matrix": matrix, "extras": ["curvecrew": true]])
            scenes[which]["nodes"] = [nodes.count - 1]
        }
        json["nodes"] = nodes; json["scenes"] = scenes; json["scene"] = which
    }

    /// `hex` like "#1a2b3c"; nil goes back to the color the file came with.
    mutating func paint(_ index: Int, hex: String?) {
        var materials = list("materials")
        guard materials.indices.contains(index) else { return }
        var p = materials[index]["pbrMetallicRoughness"] as? [String: Any] ?? [:]
        var extras = materials[index]["extras"] as? [String: Any] ?? [:]
        let mark = "curvecrewFirst"
        if let hex, let rgb = Self.linear(hex) {
            if extras[mark] == nil {
                var first: [String: Any] = [:]
                first["baseColorFactor"] = p["baseColorFactor"]; first["baseColorTexture"] = p["baseColorTexture"]
                extras[mark] = first
            }
            let alpha = ((p["baseColorFactor"] as? [Any])?.last as? NSNumber)?.doubleValue ?? 1
            p["baseColorFactor"] = rgb + [alpha]; p["baseColorTexture"] = nil
        } else if hex == nil, let first = extras[mark] as? [String: Any] {
            p["baseColorFactor"] = first["baseColorFactor"]; p["baseColorTexture"] = first["baseColorTexture"]
            extras[mark] = nil
        } else { return }
        materials[index]["pbrMetallicRoughness"] = p
        materials[index]["extras"] = extras.isEmpty ? nil : extras
        json["materials"] = materials
    }

    static func linear(_ hex: String) -> [Double]? {
        guard hex.count == 7, hex.first == "#", let v = Int(hex.dropFirst(), radix: 16) else { return nil }
        return [(v >> 16) & 255, (v >> 8) & 255, v & 255].map {
            let c = Double($0) / 255
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
    }

    func write(to url: URL) throws {
        var text = try JSONSerialization.data(withJSONObject: json)
        while text.count % 4 != 0 { text.append(0x20) }
        var out = Data(capacity: 20 + text.count + rest.count)
        func put(_ n: Int) { withUnsafeBytes(of: UInt32(n).littleEndian) { out.append(contentsOf: $0) } }
        out.append(contentsOf: "glTF".utf8); put(2); put(20 + text.count + rest.count)
        put(text.count); put(0x4E4F_534A); out.append(text)
        out.append(data[data.startIndex + rest.lowerBound ..< data.startIndex + rest.upperBound])
        try out.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
}

/// Width and height from the first bytes of a PNG, JPEG or WebP, without decoding the picture.
enum PictureSize {
    static func read(_ data: Data) -> (width: Int, height: Int)? {
        let b = [UInt8](data.prefix(400_000))
        func be(_ i: Int) -> Int { Int(b[i]) << 8 | Int(b[i + 1]) }
        func le(_ i: Int) -> Int { Int(b[i]) | Int(b[i + 1]) << 8 }
        guard b.count > 30 else { return nil }
        if b.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return (be(16) << 16 | be(18), be(20) << 16 | be(22)) }
        if b[0] == 0xFF, b[1] == 0xD8 {
            var i = 2
            while i + 9 < b.count {
                guard b[i] == 0xFF else { return nil }
                let m = b[i + 1]
                if m == 0xFF { i += 1; continue }
                if (0xC0...0xCF).contains(m), ![0xC4, 0xC8, 0xCC].contains(m) { return (be(i + 7), be(i + 5)) }
                i += 2 + max(2, be(i + 2))
            }
            return nil
        }
        if b.starts(with: Array("RIFF".utf8)), Array(b[8..<12]) == Array("WEBP".utf8) {
            switch b[15] {
            case 0x20: return (le(26) & 0x3FFF, le(28) & 0x3FFF)                                   // "VP8 "
            case 0x4C: let v = le(21) | le(23) << 16; return ((v & 0x3FFF) + 1, ((v >> 14) & 0x3FFF) + 1)   // "VP8L"
            case 0x58: return ((le(24) | Int(b[26]) << 16) + 1, (le(27) | Int(b[29]) << 16) + 1)   // "VP8X"
            default: return nil
            }
        }
        return nil
    }
}
