import XCTest

/// The convoy map and the line on the Drive map, with made-up friends.
final class ConvoyUITests: XCTestCase {
    private func launch(_ args: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-SWConvoyDemo", "YES"] + args
        app.launch()
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow While Using App"]
        if allow.waitForExistence(timeout: 15) { allow.tap() }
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

    func testDriveMapShowsTheNearestFriends() {
        let app = launch(["-SWConvoyMap", "NO"])
        let line = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "alex 0.8 mi behind")).firstMatch
        XCTAssertTrue(line.waitForExistence(timeout: 20))
        save("convoy-drive")
    }
}
