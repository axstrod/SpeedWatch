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
}
