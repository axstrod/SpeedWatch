import XCTest
@testable import SpeedWatch

final class AppearanceTests: XCTestCase {
    private func freshDefaults() -> UserDefaults {
        let name = "AppearanceTests.\(UUID().uuidString)"
        return UserDefaults(suiteName: name)!
    }

    func testHexRoundTrip() {
        let c = RGB(hex: "#2A1D15")!
        XCTAssertEqual(c.hex, "#2A1D15")
        XCTAssertNil(RGB(hex: "#12345"))
        XCTAssertNil(RGB(hex: "zzzzzz"))
        XCTAssertEqual(RGB(hex: "ff9e17")?.hex, "#FF9E17")
    }

    func testLuminanceDecidesScheme() {
        let a = Appearance(defaults: freshDefaults())
        XCTAssertEqual(a.scheme(for: .dark), .dark)
        XCTAssertNil(a.scheme(for: .system))
        a.backgroundHex = "#F4ECDD"
        XCTAssertEqual(a.scheme(for: .dark), .light)
        XCTAssertEqual(a.scheme(for: .system), .light)
        a.backgroundHex = "#13211A"
        XCTAssertEqual(a.scheme(for: .system), .dark)
    }

    func testPersistsAndResets() {
        let d = freshDefaults()
        let a = Appearance(defaults: d)
        XCTAssertTrue(a.isDefault)
        a.apply(Appearance.presets.first { $0.id == "cream" }!)
        a.sizeIndex = 4
        let b = Appearance(defaults: d)
        XCTAssertEqual(b.accentHex, "#8B5A2B")
        XCTAssertEqual(b.backgroundHex, "#F4ECDD")
        XCTAssertEqual(b.font, .serif)
        XCTAssertEqual(b.sizeIndex, 4)
        b.reset()
        XCTAssertTrue(Appearance(defaults: d).isDefault)
    }

    func testBadStoredValuesFallBack() {
        let d = freshDefaults()
        d.set("nope", forKey: "appearanceAccent")
        d.set(99, forKey: "appearanceSize")
        let a = Appearance(defaults: d)
        XCTAssertEqual(a.accentHex, Appearance.defaultAccent)
        XCTAssertEqual(a.sizeIndex, 2)
    }
}
