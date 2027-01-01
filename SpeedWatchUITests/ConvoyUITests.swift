import XCTest

/// The convoy map and the line on the Drive map, with made-up friends.
final class ConvoyUITests: XCTestCase {
    private static var answered = false

    /// The location prompt can take a minute to show on a slow Mac, and a drive
    /// can't start before it's answered: answer it once, then start fresh.
    private func launch(_ args: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        if !Self.answered {
            app.launchArguments = ["-SWTab", "drive"]
            app.launch()
            let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow While Using App"]
            if allow.waitForExistence(timeout: 120) { allow.tap(); sleep(3) }
            app.terminate()
            Self.answered = true
        }
        app.launchArguments = ["-SWConvoyDemo", "YES"] + args
        app.launch()
        return app
    }

    private func save(_ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"] else { return }
        sleep(5)   // map tiles
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
    }

    func testConvoyMapListsFriendsWithDistances() {
        let app = launch([])
        for text in ["@maya_gr86", "0.4 mi ahead", "@k20_dan", "With you", "Stopped · 0.8 mi behind", "No signal for 45 sec"] {
            let row = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 20), text)
        }
        save("convoy-map")
    }

    func testLeaderSharesTheLinkAndPicksWhoJoins() {
        let app = launch([])
        XCTAssertTrue(app.buttons["Let in"].waitForExistence(timeout: 20))
        app.buttons["convoyInvite"].tap()
        let share = app.descendants(matching: .any)["shareConvoyLink"]
        XCTAssertTrue(share.waitForExistence(timeout: 20))
        save("convoy-invite")
        for _ in 0..<4 where !app.segmentedControls["convoyVisibility"].isHittable { app.swipeUp() }
        XCTAssertTrue(app.segmentedControls["convoyVisibility"].isHittable)
        XCTAssertTrue(app.descendants(matching: .any)["convoyLinkLife"].firstMatch.exists)
        save("convoy-controls")
    }

    func testLinkOpensTheInvite() {
        let app = launch(["-SWConvoyDemo", "NO", "-SWInviteDemo", "YES"])
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 30))
        app.open(URL(string: "speedwatch://join#ABCDEFGHJK")!)
        let title = app.staticTexts["Sunday Skyline run"]
        if !title.waitForExistence(timeout: 20) {   // iOS may ask "Open in CurveCrew?"
            let ask = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Open"]
            if ask.exists { ask.tap() }
        }
        let shown = title.waitForExistence(timeout: 20)
        if !shown {   // what's on screen instead
            save("convoy-join-missing")
            print("ON SCREEN\n\(app.debugDescription.prefix(6000))\nON SCREEN END")
        }
        XCTAssertTrue(shown)
        XCTAssertTrue(app.buttons["joinConvoy"].exists)
        save("convoy-join")
    }

    func testDriveMapShowsTheNearestFriends() {
        let app = launch(["-SWConvoyMap", "NO"])
        let line = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "alex 0.8 mi behind")).firstMatch
        XCTAssertTrue(line.waitForExistence(timeout: 20))
        save("convoy-drive")
    }
}
