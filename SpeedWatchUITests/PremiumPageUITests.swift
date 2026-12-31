import XCTest

/// Garage > You > CurveCrew Premium, down to the end, Restore purchases, and
/// the app must still be there. Run against a Release build, like TestFlight's
/// (tools/ci/premium-tests.sh). Apple's local test store isn't reachable from UI
/// tests, so PremiumPageTests covers the page with plans on it. No -SW arguments: those turn Premium on.
final class PremiumPageUITests: XCTestCase {
    private let app = XCUIApplication()
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    override func setUp() { continueAfterFailure = false }

    private func snapshot(_ name: String) {
        if let dir = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"] {
            try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir + "/premium-\(name).png"))
        }
    }

    private func launch(_ args: [String] = []) {
        app.launchArguments = ["-UITest"] + args
        app.launch()
        for _ in 0..<3 {
            let allow = springboard.buttons.matching(NSPredicate(format: "label IN {'Allow', 'Allow While Using App', 'OK'}")).firstMatch
            if allow.waitForExistence(timeout: 4) { allow.tap() }
        }
    }

    private func openPremium(_ args: [String] = []) {
        launch(args)
        let garage = app.tabBars.buttons["Garage"]
        XCTAssertTrue(garage.waitForExistence(timeout: 60), "no Garage tab")
        garage.tap()
        // "Drives won't record on their own yet" can cover the first screen.
        let done = app.navigationBars["Auto-record"].buttons["Done"]
        if done.waitForExistence(timeout: 6) { done.tap() }
        let you = app.buttons["garageYou"]
        XCTAssertTrue(you.waitForExistence(timeout: 15))
        you.tap()
        let premium = app.buttons["youPremium"]
        XCTAssertTrue(premium.waitForExistence(timeout: 15))
        premium.tap()
        XCTAssertTrue(app.navigationBars["Premium"].waitForExistence(timeout: 15), "the Premium page did not open")
    }

    private func alive(_ when: String) {
        XCTAssertEqual(app.state, .runningForeground, "the app crashed \(when)")
    }

    private func scrollAndRestore(_ shot: String, expect answer: String) {
        RunLoop.current.run(until: Date().addingTimeInterval(4))
        snapshot("\(shot)-top")
        let restore = app.buttons["restorePremium"]
        for _ in 0..<8 where !(restore.exists && restore.isHittable) { app.swipeUp(); alive("while scrolling") }
        app.swipeUp(velocity: .fast)
        app.swipeDown()
        app.swipeUp(velocity: .fast)
        RunLoop.current.run(until: Date().addingTimeInterval(3))
        alive("at the bottom of the page")
        snapshot("\(shot)-bottom")
        for i in 1...3 {
            restore.tap()
            let text = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", answer)).firstMatch
            XCTAssertTrue(text.waitForExistence(timeout: 30), "no answer after Restore, tap \(i); app state \(app.state.rawValue)")
            alive("after Restore, tap \(i)")
        }
        RunLoop.current.run(until: Date().addingTimeInterval(5))
        alive("after Restore")
        snapshot("\(shot)-restored")
    }

    /// The look on John's screenshots: serif on dark green.
    private let look = ["-appearanceFont", "serif", "-appearanceBackground", "#13211A", "-appearanceAccent", "#7CC47F"]
    private let none = "No active Premium"

    func test1_NoStore() {
        openPremium()
        scrollAndRestore("nostore", expect: none)
    }

    func test2_NoStoreCustomLook() {
        openPremium(look)
        scrollAndRestore("look", expect: none)
    }

    /// Without Premium, a mood shows its five free roads and a way to unlock the rest.
    func test3_FreeMoodPreview() {
        launch(["-bayMood", "twisty"])
        let roads = app.tabBars.buttons["Twisties"]
        XCTAssertTrue(roads.waitForExistence(timeout: 60), "no Twisties tab")
        roads.tap()
        let link = app.buttons["bayAreaLink"]
        for _ in 0..<4 where !link.waitForExistence(timeout: 5) { app.swipeUp() }
        link.tap()
        XCTAssertTrue(app.navigationBars.matching(NSPredicate(format: "identifier BEGINSWITH 'Roads near'")).firstMatch
            .waitForExistence(timeout: 20), "the mood page did not open")
        XCTAssertFalse(app.buttons["bayFilters"].exists, "sorting and areas are Premium")
        snapshot("mood-free")
        let unlock = app.buttons["moodUnlock"]
        for _ in 0..<8 where !(unlock.exists && unlock.isHittable) { app.swipeUp() }
        XCTAssertTrue(unlock.isHittable, "no way to unlock the rest")
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Show all'")).firstMatch.exists)
        snapshot("mood-free-bottom")
        unlock.tap()
        XCTAssertTrue(app.navigationBars["Premium"].waitForExistence(timeout: 15), "the Premium page did not open")
        XCTAssertTrue(app.staticTexts["All roads by mood"].firstMatch.exists)
        snapshot("mood-paywall")
    }
}
