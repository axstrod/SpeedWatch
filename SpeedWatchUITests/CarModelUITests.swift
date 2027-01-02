import XCTest

/// The 3D car screen: the sample car, a car of your own, and a file that isn't a model.
final class CarModelUITests: XCTestCase {
    private static var answered = false

    /// Answers the location question once, so it doesn't cover the 3D view.
    private func launch(_ demo: String, _ more: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        if !Self.answered {
            app.launchArguments = ["-SWTab", "drive"]
            app.launch()
            let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow While Using App"]
            if allow.waitForExistence(timeout: 120) { allow.tap(); sleep(3) }
            app.terminate()
            Self.answered = true
        }
        app.launchArguments = ["-SWTab", "garage", "-SWGarage", "model3d", "-SWModelDemo", demo] + more
        app.launch()
        return app
    }
    private func save(_ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"] else { return }
        // A slow Mac sometimes can't deliver the picture in time. That says nothing about the app.
        let o = XCTExpectedFailure.Options(); o.isStrict = false
        o.issueMatcher = { $0.compactDescription.contains("Failed to get screenshot") }
        XCTExpectFailure("Screenshot timed out", options: o)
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
        sleep(20)
        app.swipeDown(); app.swipeDown()
        sleep(20)
        save("model3d-own")
    }

    func testOtherFilesAreExplained() {
        let app = launch("bad")
        XCTAssertTrue(app.alerts["Can't use that file"].waitForExistence(timeout: 90))
        save("model3d-bad")
        app.alerts.buttons["OK"].tap()
        XCTAssertTrue(app.staticTexts["Sample car"].waitForExistence(timeout: 120))
    }

    /// Real Sketchfab search. The login and the download are skipped, and the sample car stands in for the file.
    func testSketchfabCarGoesIntoTheGarage() {
        let app = launch("find")
        let find = app.descendants(matching: .any)["carModelFind"].firstMatch
        XCTAssertTrue(find.waitForExistence(timeout: 120)); find.tap()
        let first = app.buttons["sketchfabModel"].firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 90), "Sketchfab answered with cars")
        sleep(10)   // pictures
        save("sketchfab-search")
        first.tap()
        let add = app.buttons["sketchfabAdd"]
        XCTAssertTrue(add.waitForExistence(timeout: 30))
        sleep(5)
        save("sketchfab-model")
        add.tap()
        let source = app.descendants(matching: .any)["carModelSource"].firstMatch
        for _ in 0..<40 where !source.exists { app.swipeUp(velocity: .slow); sleep(3) }
        XCTAssertTrue(source.exists, "the car came in with its creator and link")
        sleep(60)   // shadows
        let shoot = app.descendants(matching: .any)["carModelPicture"].firstMatch
        shoot.tap()
        XCTAssertTrue(app.buttons["Use as this car's photo"].waitForExistence(timeout: 90))
        sleep(30)   // drawing a big picture keeps a slow Mac busy
        save("sketchfab-credit")
        app.buttons["Use as this car's photo"].tap()
    }

    /// Apple's sign-in window, our return page (served by the test Mac) and the way back into the app.
    /// The login is made up, so Sketchfab itself then turns it down, and the app has to say so.
    func testSketchfabLoginComesBackToTheApp() throws {
        guard let page = ProcessInfo.processInfo.environment["SKETCHFAB_PAGE"] else { throw XCTSkip("no page to log in on") }
        let app = launch("none", ["-SWSketchfabPage", page])
        let find = app.descendants(matching: .any)["carModelFind"].firstMatch
        XCTAssertTrue(find.waitForExistence(timeout: 120))
        sleep(75)   // the sample car's shadows keep a slow Mac too busy to answer
        find.tap()
        let first = app.buttons["sketchfabModel"].firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 90)); first.tap()
        let add = app.buttons["sketchfabAdd"]
        XCTAssertTrue(add.waitForExistence(timeout: 30))
        XCTAssertEqual(add.label, "Log in to Sketchfab and add")
        add.tap()
        let go = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Continue"]
        XCTAssertTrue(go.waitForExistence(timeout: 60), "Apple asks before the login window opens")
        go.tap()
        sleep(120)   // the login window opens slowly on a slow Mac, and asking about the screen meanwhile times out
        save("sketchfab-login-back")
        let alert = app.alerts["That didn't work"]
        XCTAssertTrue(alert.waitForExistence(timeout: 120), "the login came back and Sketchfab was asked for the file")
        XCTAssertTrue(alert.staticTexts["Your Sketchfab login ran out. Log in again to download."].exists)
        save("sketchfab-login-refused")
        alert.buttons["OK"].tap()
        XCTAssertEqual(add.label, "Log in to Sketchfab and add", "the refused login is forgotten")
    }
}
