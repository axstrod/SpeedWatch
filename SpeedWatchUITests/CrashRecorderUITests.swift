import XCTest

/// Test builds (CRASH_REPORT) must notice each way of closing by themselves and
/// offer the report at the next launch, and stay quiet after a normal one.
final class CrashRecorderUITests: XCTestCase {
    private let app = XCUIApplication()

    private func crash(_ kind: String, after seconds: Int = 40, expect words: [String], before: () -> Void = {}) {
        let file = "/tmp/curvecrew-report.txt"
        try? FileManager.default.removeItem(atPath: file)
        app.launchArguments = ["-UITest", "-crashTest", kind, "-crashAfter", "\(seconds)"]
        app.launch()
        before()
        XCTAssertTrue(app.wait(for: .notRunning, timeout: 200), "\(kind): did not close")
        app.launchArguments = ["-UITest"]
        app.launch()
        let alert = app.alerts["CurveCrew closed by itself last time"]
        XCTAssertTrue(alert.waitForExistence(timeout: 40), "\(kind): no report offered")
        alert.buttons["Copy report"].tap()
        sleep(1)
        let text = (try? String(contentsOfFile: file, encoding: .utf8)) ?? ""
        print("REPORT \(kind): \(text.prefix(2500))\nREPORT END")
        for w in words { XCTAssertTrue(text.contains(w), "\(kind): \(w) is missing") }
    }

    func test1_ExceptionWhileOnYou() {
        crash("exception", after: 150, expect: ["CRASH", "TestException: on purpose", "tab garage", "You row youPremium", "You row credits"]) {
            let garage = app.tabBars.buttons["Garage"]
            XCTAssertTrue(garage.waitForExistence(timeout: 30))
            garage.tap()
            let done = app.navigationBars["Auto-record"].buttons["Done"]
            if done.waitForExistence(timeout: 5) { done.tap() }
            app.buttons["garageYou"].tap()
            XCTAssertTrue(app.navigationBars["You"].waitForExistence(timeout: 10))
            for _ in 0..<4 { app.swipeUp(velocity: .fast) }
        }
    }
    func test2_Trap() { crash("trap", expect: ["CRASH", "signal 0", "trap on purpose"]) }
    func test3_Stack() { crash("stack", expect: ["CRASH", "signal 1"]) }
    func test4_Killed() { crash("kill", expect: ["ENDED WITHOUT A CRASH", "ACTIVE", "MB used/left", "tab garage"]) {
        app.tabBars.buttons["Garage"].tap()
    } }

    func test6_MemoryShowsWho() {
        crash("memory", expect: ["ENDED WITHOUT A CRASH", "(main)", "SpeedWatch+0x", "memory by kind"])
    }

    func test5_NormalUseIsQuiet() {
        app.launchArguments = ["-UITest", "-crashTest", "none"]
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Garage"].waitForExistence(timeout: 60))
        XCUIDevice.shared.press(.home)
        sleep(3)
        app.terminate()
        app.launchArguments = ["-UITest"]
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Garage"].waitForExistence(timeout: 60))
        XCTAssertFalse(app.alerts["CurveCrew closed by itself last time"].waitForExistence(timeout: 10))
    }
}
