import XCTest

/// Garage > person button: the You page must open, scroll and close, over and
/// over, with a heavy user's data (tools/ci/garage-tests.sh) and an iPhone's stack.
final class YouPageUITests: XCTestCase {
    private let app = XCUIApplication()
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    override func setUp() { continueAfterFailure = false }

    private func alive(_ when: String) {
        print("REPORT ok \(Date()) \(when)\nREPORT END")
        XCTAssertEqual(app.state, .runningForeground, "the app left the screen \(when)")
    }

    private func openGarage(_ args: [String]) {
        app.launchArguments = ["-UITest"] + args
        app.launch()
        for _ in 0..<2 {
            let allow = springboard.buttons.matching(NSPredicate(format: "label IN {'Allow', 'Allow While Using App', 'OK'}")).firstMatch
            if allow.waitForExistence(timeout: 3) { allow.tap() }
        }
        let garage = app.tabBars.buttons["Garage"]
        XCTAssertTrue(garage.waitForExistence(timeout: 90), "no Garage tab")
        garage.tap()
        let done = app.navigationBars["Auto-record"].buttons["Done"]
        if done.waitForExistence(timeout: 6) { done.tap() }
        XCTAssertTrue(app.buttons["garageYou"].waitForExistence(timeout: 20), "Garage did not open")
        XCTAssertTrue(app.staticTexts["Test car 1"].firstMatch.waitForExistence(timeout: 20), "the test data was not read")
    }

    private func openYou(_ shot: String, rounds: Int) {
        for round in 1...rounds {
            app.buttons["garageYou"].tap()
            let bar = app.navigationBars["You"]
            let opened = bar.waitForExistence(timeout: 20)
            alive("opening You, round \(round)")
            XCTAssertTrue(opened, "You did not open, round \(round)")
            if round == 1, let dir = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"] {
                try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir + "/you-\(shot).png"))
            }
            for _ in 0..<5 { app.swipeUp(velocity: .fast); alive("scrolling You down, round \(round)") }
            for _ in 0..<6 { app.swipeDown(velocity: .fast); alive("scrolling You up, round \(round)") }
            // At the top, one more pull closes the sheet.
            for _ in 0..<3 where bar.exists {
                bar.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2))
                    .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)))
                _ = bar.waitForNonExistence(timeout: 3)
            }
            alive("closing You, round \(round)")
            XCTAssertFalse(bar.exists, "You did not close, round \(round)")
        }
    }

    /// The look on John's screenshots.
    private let look = ["-appearanceFont", "serif", "-appearanceBackground", "#13211A", "-appearanceAccent", "#7CC47F"]
    private let scenes = ["-myScenes", "jdm,euro,trucks,bikes,canyon"]

    func test1_Premium() {
        openGarage(["-SWPremium", "YES"] + look + scenes)
        openYou("premium", rounds: 4)
    }

    func test2_FreeAfterScrollingGarage() {
        openGarage(look)
        for _ in 0..<4 { app.swipeUp() }
        openYou("free", rounds: 2)
    }

    private func scrollYou(_ when: String) {
        for _ in 0..<2 {
            for _ in 0..<5 { app.swipeUp(velocity: .fast); alive("scrolling You down \(when)") }
            for _ in 0..<4 { app.swipeDown(velocity: .fast); alive("scrolling You up \(when)") }
            // Stay on the sheet if a pull at the top closed it.
            if !app.navigationBars["You"].exists { app.buttons["garageYou"].tap() }
            XCTAssertTrue(app.navigationBars["You"].waitForExistence(timeout: 20), "You is gone \(when)")
        }
    }

    private func premiumPage(tap id: String) {
        let row = app.buttons["youPremium"]
        for _ in 0..<4 where !row.isHittable { app.swipeDown() }
        if !app.navigationBars["You"].exists { app.buttons["garageYou"].tap() }
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        row.tap()
        let b = app.buttons[id].firstMatch
        XCTAssertTrue(b.waitForExistence(timeout: 20), "no \(id)")
        for _ in 0..<8 where !b.isHittable { app.swipeUp() }
        b.tap()
        sleep(2)
        alive("after \(id)")
        app.navigationBars["Premium"].buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["You"].waitForExistence(timeout: 20))
    }

    /// One long session like John's: maps and moods first, then Premium off and on from You.
    func test3_SwitchingToFreeAndBack() {
        openGarage(["-testPurchase", "YES"] + look + scenes)
        for tab in ["Social", "Drive", "Bike", "Twisties"] {
            app.tabBars.buttons[tab].tap()
            sleep(5)
            alive("on \(tab)")
        }
        let moods = app.buttons["bayAreaLink"].firstMatch
        for _ in 0..<6 where !moods.isHittable { app.swipeUp() }
        if moods.isHittable {
            moods.tap()
            let road = app.buttons["areaRoadRow"].firstMatch
            if road.waitForExistence(timeout: 20) {
                for _ in 0..<4 where !road.isHittable { app.swipeUp() }
                if road.isHittable { road.tap(); sleep(5) }
            }
            alive("in roads by mood")
        } else { print("REPORT note: roads by mood was not reached\nREPORT END") }
        app.tabBars.buttons["Garage"].tap()
        app.buttons["garageYou"].tap()
        premiumPage(tap: "showFreeVersion")
        scrollYou("in the free version")
        premiumPage(tap: "restorePremium")
        scrollYou("after Restore")
    }
}
