import XCTest

/// Taps a real "Drive saved" notification and expects the Drive Summary popup.
/// `-SWSavedDriveIn seconds` saves a sample drive and schedules its notification.
final class DriveSummaryUITests: XCTestCase {
    private let app = XCUIApplication()
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    override func setUp() { continueAfterFailure = false }

    /// 45 seconds: a slow simulator can take 20+ to launch, and the banner only stays up for about five.
    private func launch(_ args: [String] = [], hook: String = "-SWSavedDriveIn") {
        app.launchArguments = [hook, "45"] + args
        app.launch()
        for _ in 0..<2 {      // notifications, then maybe location
            let allow = springboard.buttons.matching(NSPredicate(format: "label IN {'Allow', 'Allow While Using App'}")).firstMatch
            if allow.waitForExistence(timeout: 4) { allow.tap() }
        }
    }

    private func tapNotification() {
        let banner = springboard.descendants(matching: .any).matching(identifier: "NotificationShortLookView").firstMatch
        XCTAssertTrue(banner.waitForExistence(timeout: 90), "the notification never appeared")
        banner.tap()
    }

    private func expectSummary(_ shot: String) {
        XCTAssertTrue(app.navigationBars["Drive Summary"].waitForExistence(timeout: 30), "Drive Summary did not open")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '12.3 mi'")).firstMatch
            .waitForExistence(timeout: 5), "the drive's stats are missing")
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        if let dir = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"] {
            try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir + "/\(shot).png"))
        }
        app.navigationBars["Drive Summary"].buttons["Done"].tap()
        XCTAssertTrue(app.navigationBars["Drive Summary"].waitForNonExistence(timeout: 10), "Done did not close it")
    }

    func test1_AppInBackground() {
        launch()
        XCUIDevice.shared.press(.home)
        tapNotification()
        expectSummary("summary-background")
        XCTAssertTrue(app.buttons["whereTo"].isHittable, "the app underneath doesn't take taps after closing")
    }

    func test2_AppClosed() {
        launch()
        app.terminate()
        tapNotification()      // starts the app with no arguments, load-in animation included
        expectSummary("summary-cold")
    }

    func test4_WeeklyRecapNotification() {
        launch(hook: "-SWRecapIn")
        XCUIDevice.shared.press(.home)
        tapNotification()
        XCTAssertTrue(app.navigationBars["Weekly recap"].waitForExistence(timeout: 30), "the recap did not open")
        XCTAssertTrue(app.staticTexts["This week so far"].waitForExistence(timeout: 5)
            || app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'This week so far'")).firstMatch.exists, "wrong week")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '12.3'")).firstMatch
            .waitForExistence(timeout: 5), "the week's numbers are missing")
        app.navigationBars["Weekly recap"].buttons["Done"].tap()
        XCTAssertTrue(app.navigationBars["Weekly recap"].waitForNonExistence(timeout: 10), "Done did not close it")
        XCTAssertTrue(app.buttons["whereTo"].isHittable, "the app underneath doesn't take taps after closing")
    }

    func test3_AppOpenWithAnotherSheetUp() {
        launch(["-SWShowHistory", "YES"])
        XCTAssertTrue(app.navigationBars["Drive history"].waitForExistence(timeout: 30))
        tapNotification()
        expectSummary("summary-open")
        XCTAssertTrue(app.navigationBars["Drive history"].exists, "the sheet underneath should still be there")
    }
}
