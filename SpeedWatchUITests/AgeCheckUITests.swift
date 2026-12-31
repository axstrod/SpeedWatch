import XCTest

/// The birth year question, and what under 13 and 13 to 17 see.
final class AgeCheckUITests: XCTestCase {
    private let app = XCUIApplication()
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    override func setUp() { continueAfterFailure = false }

    private func launch(_ args: [String]) {
        app.launchArguments = ["-UITest"] + args
        app.launch()
        for _ in 0..<2 {
            let allow = springboard.buttons.matching(NSPredicate(format: "label IN {'Allow', 'Allow While Using App', 'OK'}")).firstMatch
            if allow.waitForExistence(timeout: 3) { allow.tap() }
        }
    }

    private func shot(_ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir + "/age-\(name).png"))
    }

    func test1_Question() {
        launch(["-SWAgeQuestion", "YES"])
        let next = app.buttons["birthYearContinue"]
        XCTAssertTrue(next.waitForExistence(timeout: 60), "no question")
        XCTAssertFalse(next.isEnabled, "Continue works before a year is chosen")
        shot("question")
        // Choosing a year turns Continue on.
        app.buttons["birthYear"].firstMatch.tap()
        let year = app.buttons[String(Calendar.current.component(.year, from: Date()) - 5)].firstMatch
        XCTAssertTrue(year.waitForExistence(timeout: 10), "no list of years")
        year.tap()
        XCTAssertTrue(next.waitForExistence(timeout: 10) && next.isEnabled, "Continue stays off")
        next.tap()
        XCTAssertTrue(app.alerts.buttons["Yes"].waitForExistence(timeout: 10), "no check of the year")
        app.alerts.buttons["Go back"].tap()
        app.buttons["Not now"].tap()
        XCTAssertTrue(next.waitForNonExistence(timeout: 10), "the question did not close")
        XCTAssertEqual(app.state, .runningForeground)
    }

    func test2_Under13() {
        launch(["-SWAge", "10", "-SWTab", "meets"])
        XCTAssertTrue(app.staticTexts["For people 13 and older"].waitForExistence(timeout: 60), "Meets isn't closed under 13")
        shot("under13-meets")
        app.tabBars.buttons["Drive"].tap()
        XCTAssertEqual(app.state, .runningForeground)
    }

    func test3_Teen() {
        launch(["-SWAge", "15", "-SWTab", "meets"])
        let post = app.buttons["postMeet"]
        XCTAssertTrue(app.navigationBars["Meets"].waitForExistence(timeout: 60), "Meets is closed to a 15-year-old")
        for _ in 0..<8 where !post.exists { app.swipeUp() }
        XCTAssertTrue(post.exists && !post.isEnabled, "a 15-year-old can post a meet")
        shot("teen-meets")
    }
}
