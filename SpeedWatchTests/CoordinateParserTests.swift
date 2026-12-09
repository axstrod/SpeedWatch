import XCTest
@testable import SpeedWatch

final class CoordinateParserTests: XCTestCase {
    func testDecimal() {
        let c = CoordinateParser.parse("37.195600, -121.876285")
        XCTAssertEqual(c?.latitude ?? 0, 37.1956, accuracy: 1e-6)
        XCTAssertEqual(c?.longitude ?? 0, -121.876285, accuracy: 1e-6)
        XCTAssertNotNil(CoordinateParser.parse("37.1956 -121.8763"))
        XCTAssertEqual(CoordinateParser.parse("37.1956N 121.8763W")?.longitude ?? 0, -121.8763, accuracy: 1e-6)
    }

    func testDMS() {
        let c = CoordinateParser.parse("37°11'44\"N 121°52'34\"W")
        XCTAssertEqual(c?.latitude ?? 0, 37.19556, accuracy: 1e-4)
        XCTAssertEqual(c?.longitude ?? 0, -121.87611, accuracy: 1e-4)
    }

    func testRejectsPlacesAndNonsense() {
        XCTAssertNil(CoordinateParser.parse("Hicks Rd"))
        XCTAssertNil(CoordinateParser.parse("123 Main St"))
        XCTAssertNil(CoordinateParser.parse("95.0, 10"))
        XCTAssertNil(CoordinateParser.parse("0, 0"))
    }
}
