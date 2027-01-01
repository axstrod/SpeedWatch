import XCTest

/// The feed is hidden in the app; -SWFeed YES shows it here. Feed, comments, posting and review with made-up photos (no server).
final class FeedUITests: XCTestCase {
    private let app = XCUIApplication()
    override func setUp() { continueAfterFailure = false }

    private func save(_ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"] else { return }
        sleep(2)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
    }

    private func open(_ age: Int?) {
        app.launchArguments = ["-SWTab", "feed", "-SWFeed", "YES", "-SWFeedDemo", "YES", "-myScenes", "jdm"] + (age.map { ["-SWAge", String($0)] } ?? [])
        // The simulator can read the test bundle, so the app shows real photos without carrying them.
        app.launchEnvironment["SWFeedPhotos"] = Bundle(for: FeedUITests.self).resourcePath ?? ""
        app.launch()
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow While Using App"]
        if allow.waitForExistence(timeout: 8) { allow.tap() }
    }

    func testFeedCommentsReportAndReview() {
        open(30)
        let name = app.descendants(matching: .any)["handle-e30_andre"].firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 60))
        XCTAssertTrue(app.tabBars.buttons["Social"].isSelected)
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '1991 BMW 318is'")).firstMatch.exists)
        save("feed")
        app.swipeUp()
        save("feed-2")
        app.swipeUp()
        save("feed-3")
        app.swipeDown(); app.swipeDown(); app.swipeDown()
        let like = app.buttons["feedLike"].firstMatch
        XCTAssertTrue(like.label.contains("48"), like.label)
        like.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier == 'feedLike' AND label CONTAINS '47'")).firstMatch.waitForExistence(timeout: 5))
        app.buttons["feedOptions"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Report photo"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Block e30_andre"].exists)
        app.buttons["Report photo"].tap()
        XCTAssertTrue(app.buttons["Nudity or an intimate photo"].waitForExistence(timeout: 5))
        save("feed-report")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap()
        app.buttons["feedComments"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Was the gravel cleaned up near the top?"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.textFields["commentField"].exists || app.textViews["commentField"].exists)
        save("feed-comments")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.buttons["feedReview"].tap()
        XCTAssertTrue(app.staticTexts["throwaway_88"].waitForExistence(timeout: 10))
        save("feed-review")
        app.buttons["reviewKeep"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["throwaway_88"].waitForNonExistence(timeout: 10))
    }

    func testPostSheetAndMeetsPage() {
        open(30)
        XCTAssertTrue(app.buttons["feedPost"].waitForExistence(timeout: 60))
        app.buttons["feedPost"].tap()
        XCTAssertTrue(app.buttons["Choose a photo"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["feedSend"].isEnabled, "nothing to post yet")
        save("feed-post")
        app.buttons["Cancel"].tap()
        app.buttons["Meets"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Post a meet"].firstMatch.waitForExistence(timeout: 15))
        save("feed-meets")
    }

    func testAgeIsAskedFirst() {
        open(nil)
        XCTAssertTrue(app.buttons["feedAge"].waitForExistence(timeout: 60))
        XCTAssertFalse(app.descendants(matching: .any)["handle-e30_andre"].exists)
        XCTAssertFalse(app.buttons["feedPost"].exists)
        app.buttons["feedAge"].tap()
        XCTAssertTrue(app.buttons["birthYearContinue"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["birthYearContinue"].isEnabled)
        save("feed-age")
    }
}
