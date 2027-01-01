import XCTest

/// Sim drives: a demo drive from start to replay, with pictures.
final class SimUITests: XCTestCase {
    private func save(_ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"] else { return }
        sleep(1)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
    }

    func testDemoDriveIsSavedAndReplays() {
        let app = XCUIApplication()
        app.launchArguments = ["-SWTab", "garage", "-SWGarage", "sim"]
        app.launch()
        let demo = app.buttons["simDemo"]
        XCTAssertTrue(demo.waitForExistence(timeout: 60))
        save("sim-start")
        demo.tap()
        let stop = app.buttons["simStop"]
        XCTAssertTrue(stop.waitForExistence(timeout: 20))
        sleep(12)
        save("sim-live")
        stop.tap()
        XCTAssertTrue(app.buttons["simPlay"].waitForExistence(timeout: 20))
        app.buttons["simPlay"].tap()
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.staticTexts["Demo Circuit"].waitForExistence(timeout: 20))
        save("sim-list")
    }

    func testOwnSessionTrackMap() {
        let app = XCUIApplication()
        app.launchArguments = ["-SWTab", "garage", "-SWGarage", "simreplay", "-SWSimOwn", "YES"]
        app.launch()
        XCTAssertTrue(app.buttons["simPlay"].waitForExistence(timeout: 60))
        XCTAssertFalse(app.buttons["Follow the car"].exists)
        save("sim-own")
    }

    func testReplayWithLaps() {
        let app = XCUIApplication()
        app.launchArguments = ["-SWTab", "garage", "-SWGarage", "simreplay"]
        app.launch()
        XCTAssertTrue(app.buttons["simPlay"].waitForExistence(timeout: 60))
        app.buttons["simPlay"].tap()
        sleep(8)
        save("sim-replay")
        // It must run in real time, not as fast as the phone can draw.
        let parts = app.staticTexts["simClock"].label.split(separator: ":").compactMap { Int($0) }
        XCTAssertGreaterThanOrEqual(parts.last ?? 0, 7, "Replay runs slow: \(parts)")
        app.buttons["Follow the car"].tap()
        sleep(20)   // satellite pictures
        save("sim-follow")
        app.swipeUp()
        save("sim-replay-laps")
    }
}
