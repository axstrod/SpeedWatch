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
}
