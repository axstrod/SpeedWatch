import XCTest

/// Tapping things on the Drive map: named places offer a drive, and camera pins
/// still open their sheet. `-SWMapAt lat,lng` opens the map zoomed in there.
final class PlaceTapUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    private func launch(at spot: String, _ args: [String]) {
        app.launchArguments = ["-SWMapAt", spot, "-showSchools", "NO", "-layerRedLights", "NO"] + args
        app.launch()
        XCTAssertTrue(app.buttons["whereTo"].waitForExistence(timeout: 60), "Drive map never appeared")
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow While Using App"]
        if allow.waitForExistence(timeout: 3) { allow.tap() }
        RunLoop.current.run(until: Date().addingTimeInterval(12))      // map tiles and labels
    }

    private func snapshot(_ name: String) {
        let shot = XCUIScreen.main.screenshot()
        if let dir = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"] {
            try? shot.pngRepresentation.write(to: URL(fileURLWithPath: dir + "/\(name).png"))
        }
    }

    /// Downtown San José is dense with places. Which labels Apple draws varies,
    /// so tap across the middle of the map until one answers.
    func test1_TapPlaceThenDrive() {
        launch(at: "37.3337,-121.8907", ["-layerCameras", "NO"])
        snapshot("place-map")
        let drive = app.buttons["driveToPlace"]
        let window = app.windows.firstMatch
        search: for dy in [0.42, 0.46, 0.38, 0.50, 0.34, 0.54] {
            for dx in [0.5, 0.4, 0.6, 0.3, 0.7, 0.2, 0.8] {
                window.coordinate(withNormalizedOffset: CGVector(dx: dx, dy: dy)).tap()
                if drive.waitForExistence(timeout: 1.5) { break search }
            }
        }
        snapshot("place-card")
        XCTAssertTrue(drive.exists, "no place on the map answered a tap")
        XCTAssertTrue(app.staticTexts["placeName"].exists)
        drive.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["Cancel route"].waitForExistence(timeout: 60), "Drive did not plan a route")
        snapshot("place-route")
    }

    func test2_CameraPinStillOpensSheet() {
        launch(at: "37.25739,-121.89437", ["-layerCameras", "YES"])
        let pin = app.descendants(matching: .any).matching(identifier: "cameraPin")
            .matching(NSPredicate(format: "label == 'Speed camera, Branham Ln'")).firstMatch
        XCTAssertTrue(pin.waitForExistence(timeout: 10))
        pin.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let limit = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Posted limit'")).firstMatch
        XCTAssertTrue(limit.waitForExistence(timeout: 10), "camera sheet did not open")
    }
}
