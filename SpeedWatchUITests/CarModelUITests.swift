import XCTest

/// The 3D car screen: the sample car, a car of your own, and a file that isn't a model.
final class CarModelUITests: XCTestCase {
    private static var answered = false

    /// Answers the location question once, so it doesn't cover the 3D view.
    private func launch(_ demo: String) -> XCUIApplication {
        let app = XCUIApplication()
        if !Self.answered {
            app.launchArguments = ["-SWTab", "drive"]
            app.launch()
            let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow While Using App"]
            if allow.waitForExistence(timeout: 120) { allow.tap(); sleep(3) }
            app.terminate()
            Self.answered = true
        }
        app.launchArguments = ["-SWTab", "garage", "-SWGarage", "model3d", "-SWModelDemo", demo]
        app.launch()
        return app
    }
    private func save(_ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
    }

    func testSampleCarShows() {
        let app = launch("none")
        XCTAssertTrue(app.staticTexts["Sample car"].waitForExistence(timeout: 120), "the 3D view opened the sample car")
        XCTAssertTrue(app.descendants(matching: .any)["carModelImport"].firstMatch.exists)
        XCTAssertTrue(app.descendants(matching: .any)["carModelFind"].firstMatch.exists)
        sleep(60)   // shadows, on a slow Mac
        save("model3d-sample")
        app.segmentedControls["carModelPlace"].buttons["Workshop"].tap()
        sleep(60)
        save("model3d-workshop")
    }

    func testOwnCarCanBePhotographed() {
        let app = launch("own")
        let shoot = app.descendants(matching: .any)["carModelPicture"].firstMatch
        for _ in 0..<40 where !shoot.exists { app.swipeUp(velocity: .slow); sleep(3) }
        XCTAssertTrue(shoot.exists, "the file was accepted")
        sleep(45)
        save("model3d-own-options")
        shoot.tap()
        let use = app.buttons["Use as this car's photo"]
        XCTAssertTrue(use.waitForExistence(timeout: 90))
        app.swipeDown(); app.swipeDown()
        sleep(5)
        save("model3d-own")
    }

    func testOtherFilesAreExplained() {
        let app = launch("bad")
        XCTAssertTrue(app.alerts["Can't use that file"].waitForExistence(timeout: 90))
        save("model3d-bad")
        app.alerts.buttons["OK"].tap()
        XCTAssertTrue(app.staticTexts["Sample car"].waitForExistence(timeout: 120))
    }
}
