import XCTest

/// Handle menu, profile, roads, messages and meets with made-up people (no server).
final class PeopleUITests: XCTestCase {
    private let app = XCUIApplication()
    override func setUp() { continueAfterFailure = false }

    private func save(_ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"] else { return }
        sleep(2)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
    }

    private func open(_ tab: String, _ more: [String] = []) {
        app.launchArguments = ["-SWTab", tab, "-SWFeedDemo", "YES", "-myScenes", "jdm", "-SWAge", "30"] + more
        app.launchEnvironment["SWFeedPhotos"] = Bundle(for: PeopleUITests.self).resourcePath ?? ""
        app.launch()
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow While Using App"]
        if allow.waitForExistence(timeout: 8) { allow.tap() }
    }

    private func any(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    func testHandleMenuAndProfile() {
        open("feed")
        XCTAssertTrue(any("handle-e30_andre").waitForExistence(timeout: 60))
        any("handle-e30_andre").tap()
        XCTAssertTrue(app.buttons["View profile"].waitForExistence(timeout: 10))
        for b in ["Message", "Start a convoy together", "Report e30_andre", "Block e30_andre"] { XCTAssertTrue(app.buttons[b].exists, b) }
        save("people-menu")
        app.buttons["View profile"].tap()
        XCTAssertTrue(app.staticTexts["Two E30s, one that runs. South Bay, up early on Sundays."].waitForExistence(timeout: 15))
        save("people-profile")
        app.buttons["Roads"].firstMatch.tap()
        save("people-profile-roads")
    }

    func testAddFriendOfAStranger() {
        open("feed")
        XCTAssertTrue(any("handle-e30_andre").waitForExistence(timeout: 60))
        app.swipeUp()
        let z = any("handle-z06_dana")
        XCTAssertTrue(z.waitForExistence(timeout: 10))
        for _ in 0..<3 where !z.isHittable { app.swipeUp(velocity: .slow) }
        z.tap()
        XCTAssertTrue(app.buttons["Add friend"].waitForExistence(timeout: 10))
        app.buttons["Message"].tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 10), "strangers can't message")
        save("people-stranger")
    }

    func testRoads() {
        open("roadfeed")
        let card = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'drive-'")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 60))
        save("roads-feed")
        card.tap()
        XCTAssertTrue(any("Map of the road").waitForExistence(timeout: 20) || app.staticTexts["top mph"].exists)
        sleep(4)
        save("road-detail")
        app.swipeUp()
        save("road-detail-2")
    }

    func testMessages() {
        open("feed")
        XCTAssertTrue(app.buttons["peopleButton"].waitForExistence(timeout: 60))
        app.buttons["peopleButton"].tap()
        XCTAssertTrue(app.buttons["accept-miata_mel"].waitForExistence(timeout: 15))
        save("messages-list")
        any("chat-e30_andre").tap()
        XCTAssertTrue(app.buttons["Join the convoy"].waitForExistence(timeout: 15))
        XCTAssertTrue(any("messageField").exists)
        save("messages-chat")
    }

    func testConvoyChat() {
        open("drive", ["-SWConvoyDemo", "YES"])
        XCTAssertTrue(app.buttons["convoyChat"].waitForExistence(timeout: 60))
        save("convoy-map")
        app.buttons["convoyChat"].tap()
        XCTAssertTrue(app.staticTexts["Copy, grabbing coffee."].waitForExistence(timeout: 15))
        save("convoy-chat")
    }

    /// The notice comes up before posting, with and without speed.
    func testPostADriveShowsTheNotice() {
        open("roadfeed", ["-SWPostDemo", "YES"])
        XCTAssertTrue(app.buttons["driveSend"].waitForExistence(timeout: 60))
        XCTAssertTrue(any("driveSpeed").waitForExistence(timeout: 15))
        save("post-drive")
        app.buttons["driveSend"].tap()
        XCTAssertTrue(app.buttons["Post with speed"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Post without speed"].exists)
        save("post-drive-notice")
        app.buttons["Cancel"].firstMatch.tap()
        let s = app.switches["driveSpeed"].firstMatch
        s.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        app.buttons["driveSend"].tap()
        XCTAssertTrue(app.alerts.buttons["Post"].waitForExistence(timeout: 10), "the notice shows without speed too")
        XCTAssertFalse(app.buttons["Post with speed"].exists)
        save("post-drive-notice-off")
    }

    func testMeetPageHasLikesCommentsAndPhotos() {
        open("meets", ["-SWMeet", "santana-row"])
        if !app.buttons["meetLike"].waitForExistence(timeout: 20) {
            let row = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'meet-'")).firstMatch
            for _ in 0..<8 where !(row.exists && row.isHittable) { app.swipeUp() }
            row.tap()
        }
        for _ in 0..<6 where !(app.buttons["meetLike"].exists && app.buttons["meetLike"].isHittable) { app.swipeUp() }
        XCTAssertTrue(app.buttons["meetLike"].exists)
        save("meet-talk")
        app.descendants(matching: .any)["meetComments"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Any gravel after the reservoir?"].waitForExistence(timeout: 15))
    }
}
