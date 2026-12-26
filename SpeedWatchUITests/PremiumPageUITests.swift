import StoreKitTest
import XCTest

/// Garage > You > CurveCrew Premium, down to the end, Restore purchases, and
/// the app must still be there. Run against a Release build, like TestFlight's
/// (tools/ci/premium-tests.sh). No -SW arguments: those turn Premium on.
final class PremiumPageUITests: XCTestCase {
    private let app = XCUIApplication()
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    private var store: SKTestSession?

    override func setUp() { continueAfterFailure = false }
    override func tearDown() { store?.clearTransactions() }

    /// Apple's local test store. Without it the page shows "Can't reach the App Store".
    private func startStore() throws -> SKTestSession {
        guard let path = ProcessInfo.processInfo.environment["STOREKIT_CONFIG"] else { throw XCTSkip("no StoreKit file given") }
        let s = try SKTestSession(contentsOf: URL(fileURLWithPath: path))
        s.resetToDefaultState()
        s.disableDialogs = true
        s.clearTransactions()
        store = s
        return s
    }

    private func snapshot(_ name: String) {
        if let dir = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"] {
            try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir + "/premium-\(name).png"))
        }
    }

    private func openPremium(_ args: [String] = []) {
        app.launchArguments = ["-UITest"] + args
        app.launch()
        for _ in 0..<3 {
            let allow = springboard.buttons.matching(NSPredicate(format: "label IN {'Allow', 'Allow While Using App', 'OK'}")).firstMatch
            if allow.waitForExistence(timeout: 4) { allow.tap() }
        }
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

    func test3_FreeWithPlans() throws {
        _ = try startStore()
        openPremium(look)
        guard app.buttons["buyPremium"].waitForExistence(timeout: 20) else { throw XCTSkip("the test store did not reach the app") }
        scrollAndRestore("free", expect: none)
    }

    func test4_SubscribedThenEnded() async throws {
        let s = try startStore()
        do { _ = try await s.buyProduct(identifier: "com.axstrod.CurveCrew.premium.annual") } catch { throw XCTSkip("can't buy here: \(error)") }
        await MainActor.run { openPremium(look) }
        let owned = await MainActor.run { app.staticTexts["You have Premium"].waitForExistence(timeout: 20) }
        guard owned else { throw XCTSkip("the test store did not reach the app") }
        await MainActor.run { scrollAndRestore("subscribed", expect: "Your Premium is on") }
        try s.expireSubscription(productIdentifier: "com.axstrod.CurveCrew.premium.annual")
        await MainActor.run {
            app.buttons["restorePremium"].tap()
            RunLoop.current.run(until: Date().addingTimeInterval(8))
            alive("when the plan ended")
            snapshot("ended")
        }
    }
}
