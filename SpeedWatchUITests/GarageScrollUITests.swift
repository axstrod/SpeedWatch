import XCTest

/// Scrolls Garage up and down many times. The app must stay open.
/// tools/ci/garage-tests.sh fills the app with a heavy user's data first and
/// gives it a real iPhone's 1 MB main-thread stack (simulators allow 8 MB).
final class GarageScrollUITests: XCTestCase {
    private let app = XCUIApplication()
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    override func setUp() { continueAfterFailure = false }

    private func snapshot(_ name: String) {
        if let dir = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"] {
            try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir + "/garage-\(name).png"))
        }
    }

    private func openGarage(_ args: [String]) {
        app.launchArguments = ["-UITest"] + args
        app.launch()
        for _ in 0..<3 {
            let allow = springboard.buttons.matching(NSPredicate(format: "label IN {'Allow', 'Allow While Using App', 'OK'}")).firstMatch
            if allow.waitForExistence(timeout: 4) { allow.tap() }
        }
        let garage = app.tabBars.buttons["Garage"]
        XCTAssertTrue(garage.waitForExistence(timeout: 90), "no Garage tab")
        garage.tap()
        let done = app.navigationBars["Auto-record"].buttons["Done"]
        if done.waitForExistence(timeout: 6) { done.tap() }
        XCTAssertTrue(app.navigationBars["Garage"].waitForExistence(timeout: 20), "Garage did not open")
    }

    private func alive(_ when: String) {
        XCTAssertEqual(app.state, .runningForeground, "the app left the screen \(when)")
    }

    private func scroll(_ shot: String) {
        XCTAssertTrue(app.staticTexts["Test car 1"].firstMatch.waitForExistence(timeout: 20), "the test data was not read")
        snapshot("\(shot)-top")
        for round in 1...12 {
            for _ in 0..<4 { app.swipeUp(velocity: round % 2 == 0 ? .fast : .default); alive("scrolling down, round \(round)") }
            if round == 1 {
                XCTAssertTrue(app.descendants(matching: .any)["garageDirt"].firstMatch.exists, "did not reach the end of the list")
                snapshot("\(shot)-bottom")
            }
            for _ in 0..<4 { app.swipeDown(velocity: round % 2 == 0 ? .fast : .default); alive("scrolling up, round \(round)") }
        }
        RunLoop.current.run(until: Date().addingTimeInterval(4))
        alive("after scrolling")
    }

    /// The look on John's screenshots.
    private let look = ["-appearanceFont", "serif", "-appearanceBackground", "#13211A", "-appearanceAccent", "#7CC47F"]

    func test1_Premium() {
        openGarage(["-SWPremium", "YES"] + look)
        scroll("premium")
    }

    func test2_Free() {
        openGarage(look)
        scroll("free")
    }

    /// Not a check of our code: records how low a scroll can start before iOS takes it as "go home".
    func test3_WhereASwipeGoesHome() {
        openGarage(["-SWPremium", "YES"])
        for y in [0.90, 0.94, 0.96, 0.97, 0.98, 0.99, 0.998] {
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: y))
            let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: y - 0.45))
            from.press(forDuration: 0.02, thenDragTo: to, withVelocity: .fast, thenHoldForDuration: 0)
            RunLoop.current.run(until: Date().addingTimeInterval(3))
            let home = app.state != .runningForeground
            print("HOMESWIPE start \(y) of the screen height: \(home ? "WENT HOME" : "stayed in the app") state=\(app.state.rawValue)")
            if home {
                app.activate()
                XCTAssertTrue(app.wait(for: .runningForeground, timeout: 20))
                print("HOMESWIPE back in the app, still on Garage: \(app.navigationBars["Garage"].exists)")
            }
        }
    }
}
