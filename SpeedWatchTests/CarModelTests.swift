import XCTest
@testable import SpeedWatch

final class CarModelTests: XCTestCase {
    private var sample: URL { Bundle.main.url(forResource: "car3d.sample", withExtension: "glb")! }

    private func glb(_ json: [String: Any], bin: Data = Data(count: 64)) throws -> Data {
        var t = try JSONSerialization.data(withJSONObject: json)
        while t.count % 4 != 0 { t.append(0x20) }
        var d = Data("glTF".utf8)
        for n in [2, 28 + t.count + bin.count, t.count, 0x4E4F_534A] { withUnsafeBytes(of: UInt32(n).littleEndian) { d.append(contentsOf: $0) } }
        d.append(t)
        for n in [bin.count, 0x004E_4942] { withUnsafeBytes(of: UInt32(n).littleEndian) { d.append(contentsOf: $0) } }
        return d + bin
    }
    private func shape(count: Int, nodes: Int = 1) -> [String: Any] {
        ["scene": 0, "scenes": [["nodes": Array(0..<nodes)]], "nodes": Array(repeating: ["mesh": 0], count: nodes),
         "meshes": [["primitives": [["attributes": ["POSITION": 0]]]]], "accessors": [["count": count]], "buffers": [["byteLength": 64]]]
    }
    private func problem(_ json: [String: Any], bin: Data = Data(count: 64)) throws -> GLBFile.Problem? {
        do { try GLBFile(data: glb(json, bin: bin)).check(); return nil } catch { return error as? GLBFile.Problem }
    }

    func testSampleCarPasses() throws {
        let g = try GLBFile(url: sample)
        try g.check()
        XCTAssertGreaterThan(g.triangles, 200_000)
        XCTAssertLessThan(g.triangles, 230_000)
    }

    func testRefusesWhatAPhoneCannotShow() throws {
        XCTAssertNil(try problem(shape(count: 3000)))
        XCTAssertEqual(try problem(shape(count: 0)), .empty)
        XCTAssertEqual(try problem(shape(count: 9_000_000)), .tooDetailed(3_000_000))
        XCTAssertEqual(try problem(shape(count: 300_000, nodes: 20)), .tooDetailed(2_000_000), "one shape placed many times counts each time")
        var j = shape(count: 3000); j["extensionsRequired"] = ["KHR_draco_mesh_compression"]
        XCTAssertEqual(try problem(j), .compressed)
        j = shape(count: 3000); j["buffers"] = [["byteLength": 64, "uri": "https://example.com/car.bin"]]
        XCTAssertEqual(try problem(j), .separateFiles)
        j = shape(count: 3000); j["images"] = [["uri": "https://example.com/paint.png"]]
        XCTAssertEqual(try problem(j), .separateFiles)
    }

    func testRefusesHugeOrBrokenPictures() throws {
        func png(_ w: UInt32, _ h: UInt32) -> Data {
            var d = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 13]) + Data("IHDR".utf8)
            for n in [w, h] { withUnsafeBytes(of: n.bigEndian) { d.append(contentsOf: $0) } }
            return d + Data(count: 40)
        }
        func with(_ p: Data, offset: Int = 0) throws -> GLBFile.Problem? {
            var j = shape(count: 3000)
            j["images"] = [["bufferView": 0]]; j["bufferViews"] = [["buffer": 0, "byteOffset": offset, "byteLength": p.count]]
            return try problem(j, bin: p)
        }
        XCTAssertNil(try with(png(2048, 2048)))
        XCTAssertEqual(try with(png(60_000, 60_000)), .picturesTooBig)
        XCTAssertEqual(try with(png(16_000, 16_000)), .picturesTooBig)
        XCTAssertEqual(try with(Data(count: 64)), .unreadable)
        XCTAssertEqual(try with(png(64, 64), offset: 5000), .unreadable, "points past the end of the file")
        XCTAssertEqual(try with(png(64, 64), offset: -8), .unreadable)
    }

    func testRefusesOtherFiles() {
        XCTAssertThrowsError(try GLBFile(data: Data("hello, this is not a model".utf8))) { XCTAssertEqual($0 as? GLBFile.Problem, .notGLB) }
        XCTAssertThrowsError(try GLBFile(data: Data()))
        let whole = try! Data(contentsOf: sample)
        XCTAssertThrowsError(try GLBFile(data: whole.prefix(whole.count / 2))) { XCTAssertEqual($0 as? GLBFile.Problem, .unreadable) }
    }

    func testStandingAndPaintingSurviveSaving() throws {
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).glb")
        defer { try? FileManager.default.removeItem(at: out) }
        var g = try GLBFile(url: sample)
        let nodes = (g.json["nodes"] as! [Any]).count, first = (g.json["materials"] as! [[String: Any]])[0]["pbrMetallicRoughness"] as! [String: Any]
        let m: [Double] = [2, 0, 0, 0, 0, 2, 0, 0, 0, 0, 2, 0, 1, 0, 3, 1]
        g.stand([1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1])
        g.stand(m)
        g.paint(0, hex: "#ff0000"); g.paint(0, hex: "#0000ff")
        try g.write(to: out)
        var back = try GLBFile(url: out)
        try back.check()
        let all = back.json["nodes"] as! [[String: Any]]
        XCTAssertEqual(all.count, nodes + 1, "one holder, however often it's turned")
        XCTAssertEqual((all.last!["matrix"] as! [NSNumber]).map(\.doubleValue), m)
        func factor(_ f: GLBFile) -> [Double]? { (((f.json["materials"] as! [[String: Any]])[0]["pbrMetallicRoughness"] as! [String: Any])["baseColorFactor"] as? [NSNumber])?.map(\.doubleValue) }
        XCTAssertEqual(factor(back), [0, 0, 1, 1])
        back.paint(0, hex: nil)
        XCTAssertEqual(factor(back), (first["baseColorFactor"] as? [NSNumber])?.map(\.doubleValue))
        back.paint(9999, hex: "#ffffff"); back.paint(0, hex: "red")   // ignored
        XCTAssertEqual(back.triangles, g.triangles)
    }

    func testOlderMaterialsGetTheirColorBack() throws {
        let old = "KHR_materials_pbrSpecularGlossiness"
        var j = shape(count: 3000)
        j["extensionsUsed"] = [old]; j["extensionsRequired"] = [old]
        j["materials"] = [["extensions": [old: ["diffuseFactor": [0.5, 0.1, 0.1, 1], "glossinessFactor": 1.0]]]]
        var g = try GLBFile(data: glb(j))
        try g.check(); g.modernizeMaterials()
        let m = (g.json["materials"] as! [[String: Any]])[0]
        XCTAssertNil(m["extensions"]); XCTAssertNil(g.json["extensionsRequired"])
        XCTAssertEqual(((m["pbrMetallicRoughness"] as! [String: Any])["baseColorFactor"] as! [NSNumber]).map(\.doubleValue), [0.5, 0.1, 0.1, 1])
    }

    @MainActor func testViewCanOnlyReadItsOwnFiles() {
        let f = StageFiles()
        XCTAssertNotNil(f.file(for: StageFiles.url("car3d.html")))
        for p in CarModelPlace.allCases { for k in ["all", "band", "light", "sun"] { XCTAssertNotNil(f.file(for: StageFiles.url("car3d.\(p.rawValue).\(k).jpg"))) } }
        XCTAssertNil(f.file(for: StageFiles.url("cameras.json")))
        XCTAssertNil(f.file(for: StageFiles.url("Info.plist")))
        XCTAssertNil(f.file(for: StageFiles.url("model")), "no model picked yet")
        XCTAssertNil(f.file(for: URL(string: "curvecrew3d://other/car3d.html")!))
    }

    func testRemovingACarRemovesItsModel() throws {
        let id = UUID()
        try CarModels.bringIn(sample, for: id)
        XCTAssertFalse(CarModels.has(id), "not used until the 3D view has opened it")
        let info = CarModels.Info(length: 4.4, width: 1.9, height: 1.2, triangles: 5)
        try CarModels.accept(id, matrix: [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1], info: info)
        XCTAssertTrue(CarModels.has(id)); XCTAssertEqual(CarModels.info(id), info)
        CarModels.delete(id)
        XCTAssertFalse(CarModels.has(id)); XCTAssertNil(CarModels.info(id))
    }

    @MainActor func testModelSearchLink() {
        XCTAssertEqual(CarModelScreen.searchURL(" Honda Civic ")?.absoluteString, "https://sketchfab.com/search?features=downloadable&q=Honda%20Civic&type=models")
        XCTAssertTrue(CarModelScreen.searchURL(" ")!.absoluteString.contains("q=car"))
    }

    // MARK: Sketchfab

    private func found(_ change: (inout [String: Any]) -> Void = { _ in }) -> [String: Any] {
        var m: [String: Any] = [
            "uid": "abc123", "name": "Honda Civic", "viewerUrl": "https://sketchfab.com/3d-models/none-abc123",
            "user": ["username": "maker", "displayName": "The Maker"], "license": ["uid": "x", "label": "CC Attribution"],
            "thumbnails": ["images": [["url": "https://media.sketchfab.com/a.jpeg", "width": 64], ["url": "https://media.sketchfab.com/b.jpeg", "width": 720], ["url": "https://media.sketchfab.com/c.jpeg", "width": 1920]]],
            "archives": ["glb": ["size": 18_473_368, "faceCount": 663_667], "source": ["size": NSNull()]],
            "tags": [["name": "honda"]], "isAgeRestricted": false]
        change(&m); return m
    }
    private func page(_ results: [Any], next: Any = "24") throws -> Sketchfab.Page {
        try Sketchfab.page(from: JSONSerialization.data(withJSONObject: ["results": results, "cursors": ["next": next, "previous": NSNull()]]))
    }

    func testSketchfabListKeepsOnlyUsableCars() throws {
        let p = try page([
            found(), ["uid": "broken"],
            found { $0["license"] = ["label": "CC Attribution-NonCommercial"] }, found { $0["license"] = NSNull() },
            found { $0["archives"] = ["glb": ["size": 130_000_000, "faceCount": 5]] }, found { $0["archives"] = [String: Any]() },
            found { $0["archives"] = ["glb": ["size": 5000, "faceCount": 2_000_000]] },
            found { $0["isAgeRestricted"] = true }, found { $0["viewerUrl"] = "https://example.com/x" },
            found { $0["name"] = "BMW M3 GTR - NFS MW" }, found { $0["tags"] = [["name": "forza-horizon"], ["name": "ripped"]] },
        ])
        XCTAssertEqual(p.models.count, 1); XCTAssertEqual(p.next, "24")
        let m = try XCTUnwrap(p.models.first)
        XCTAssertEqual(m.author, "The Maker"); XCTAssertEqual(m.megabytes, 18)
        XCTAssertEqual(m.picture?.lastPathComponent, "b.jpeg")
        XCTAssertNil(try page([], next: NSNull()).next)
        XCTAssertThrowsError(try Sketchfab.page(from: Data("<html>".utf8)))
    }

    func testSketchfabSearchAddress() {
        let u = Sketchfab.searchURL(" Mazda MX-5 & friends ", cursor: "24")
        let q = Dictionary(uniqueKeysWithValues: URLComponents(url: u, resolvingAgainstBaseURL: false)!.queryItems!.map { ($0.name, $0.value) })
        XCTAssertEqual(q["q"], "Mazda MX-5 & friends"); XCTAssertEqual(q["license"], "by"); XCTAssertEqual(q["cursor"], "24"); XCTAssertEqual(q["downloadable"], "true")
    }

    func testSketchfabLoginOnlyTakesItsOwnAnswer() throws {
        let now = Date(timeIntervalSince1970: 1_000_000)
        func read(_ s: String) throws -> Sketchfab.Login { try Sketchfab.login(from: URL(string: s)!, state: "S1", now: now) }
        XCTAssertEqual(try read("curvecrew-sketchfab://login#access_token=a%2Bb&token_type=Bearer&state=S1&expires_in=2592000"),
                       .init(token: "a+b", ends: now.addingTimeInterval(2_592_000)))
        XCTAssertThrowsError(try read("curvecrew-sketchfab://login#access_token=abc&state=S2"), "an answer to someone else's request")
        XCTAssertThrowsError(try read("curvecrew-sketchfab://login#access_token=abc"))
        XCTAssertThrowsError(try read("curvecrew-sketchfab://login#error=access_denied&state=S1"))
        XCTAssertThrowsError(try read("https://curvecrew.com/sketchfab#access_token=abc&state=S1"))
        let u = Sketchfab.loginURL(state: "S1").absoluteString
        XCTAssertTrue(u.hasPrefix("https://sketchfab.com/oauth2/authorize/?response_type=token"))
        XCTAssertTrue(u.contains("state=S1"))
    }

    func testSketchfabDownloadAddress() throws {
        let r = Sketchfab.downloadRequest("abc123", token: "T")
        XCTAssertEqual(r.url?.absoluteString, "https://api.sketchfab.com/v3/models/abc123/download")
        XCTAssertEqual(r.value(forHTTPHeaderField: "Authorization"), "Bearer T")
        func file(_ s: String) -> Result<URL, Error> { Result { try Sketchfab.fileURL(from: Data(s.utf8)) } }
        XCTAssertEqual(try file(#"{"gltf":{"url":"https://a.b/c.zip"},"glb":{"url":"https://a.b/c.glb?x=1","size":5,"expires":300}}"#).get().absoluteString, "https://a.b/c.glb?x=1")
        for (text, want) in [(#"{"gltf":{"url":"https://a.b/c.zip"}}"#, Sketchfab.Problem.gone), (#"{"glb":{"url":"http://a.b/c.glb"}}"#, .gone),
                             (#"{"glb":{"url":"https://a.b/c.glb","size":130000000}}"#, .tooBig), ("no", .other)] {
            XCTAssertThrowsError(try file(text).get()) { XCTAssertEqual($0 as? Sketchfab.Problem, want) }
        }
        XCTAssertThrowsError(try Sketchfab.check(401)) { XCTAssertEqual($0 as? Sketchfab.Problem, .loggedOut) }
        XCTAssertNoThrow(try Sketchfab.check(200))
    }

    @MainActor func testSketchfabCreatorIsNamedOnPictures() {
        var i = CarModels.Info(length: 4, width: 2, height: 1, triangles: 3)
        i.title = "Honda Civic"; i.author = "The Maker"; i.license = "CC BY 4.0"; i.source = "https://sketchfab.com/3d-models/none-abc123"
        XCTAssertEqual(CarModelScreen.signature(i), "3D model: \u{201C}Honda Civic\u{201D} by The Maker, CC BY 4.0, Sketchfab")
        let blank = UIGraphicsImageRenderer(size: .init(width: 1024, height: 768)).image { UIColor.gray.setFill(); $0.fill(.init(x: 0, y: 0, width: 1024, height: 768)) }
        let signed = CarModelScreen.signed(blank, i)
        XCTAssertEqual(signed.size, blank.size); XCTAssertNotEqual(signed.pngData(), blank.pngData())
        i.source = nil
        XCTAssertNil(CarModelScreen.signature(i), "the person's own file")
    }
}
