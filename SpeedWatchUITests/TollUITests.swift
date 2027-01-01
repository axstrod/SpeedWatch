import XCTest

/// Turning on the FasTrak tolls layer and opening a bridge and an express lane.
final class TollUITests: XCTestCase {
    private let app = XCUIApplication()

    private func launch(_ args: [String]) {
        continueAfterFailure = false
        app.launchArguments = ["-layerCameras", "NO", "-layerRedLights", "NO", "-showSchools", "NO"] + args
        app.launch()
        XCTAssertTrue(app.buttons["whereTo"].waitForExistence(timeout: 90))
        sleep(8)
    }

    private func save(_ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir + "/\(name).png"))
    }

    private func badge(_ id: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "toll-\(id)").firstMatch
    }

    func test1_SwitchOnAndOpenTheBayBridge() {
        launch(["-SWMapAt", "37.8000,-122.3600", "-SWMapTall", "22000"])
        XCTAssertFalse(badge("bay").exists, "off until switched on")
        app.buttons["mapStyleMenu"].tap()
        let s = app.switches["tollLayerToggle"].firstMatch
        XCTAssertTrue(s.waitForExistence(timeout: 15))
        s.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        sleep(1)
        save("tolls-switch")
        app.navigationBars["Layers"].buttons["Done"].tap()
        XCTAssertTrue(badge("bay").waitForExistence(timeout: 15), "no Bay Bridge")
        sleep(4)
        save("tolls-map")
        badge("bay").tap()
        XCTAssertTrue(app.navigationBars["Bay Bridge"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Bill by mail"].exists)
        sleep(1)
        save("tolls-bridge")
    }

    func test2_ExpressLane() {
        launch(["-layerTolls", "YES", "-SWMapAt", "37.4300,-121.9400", "-SWMapTall", "26000"])
        XCTAssertTrue(badge("x880").waitForExistence(timeout: 15), "no I-880")
        save("tolls-south-bay")
        badge("x880").tap()
        XCTAssertTrue(app.navigationBars["I-880 Express Lanes"].waitForExistence(timeout: 10))
        app.swipeUp()
        sleep(1)
        save("tolls-express")
    }

    /// Zoomed out, only the lines stay.
    func test3_WideMap() {
        launch(["-layerTolls", "YES", "-SWMapAt", "36.0000,-119.8000", "-SWMapTall", "900000"])
        XCTAssertFalse(badge("bay").exists)
        save("tolls-california")
    }
}
