import XCTest

/// What makes Garage's memory grow: how often each row redraws and what the
/// memory is used for, sitting still and scrolling, with full-size photos in the
/// rows (as in build 20261226.2235) and with small ones.
final class GarageMemoryUITests: XCTestCase {
    private let app = XCUIApplication()

    private func measure(_ name: String, _ args: [String]) {
        app.launchArguments = ["-UITest", "-testPurchase", "YES", "-crashTest", "none"] + args
        app.launch()
        let garage = app.tabBars.buttons["Garage"]
        XCTAssertTrue(garage.waitForExistence(timeout: 90))
        garage.tap()
        let done = app.navigationBars["Auto-record"].buttons["Done"]
        if done.waitForExistence(timeout: 6) { done.tap() }
        report(name + ", just opened")
        sleep(15)
        report(name + ", after sitting still")
        for _ in 0..<6 { app.swipeUp(velocity: .fast); app.swipeDown(velocity: .fast) }
        report(name + ", after scrolling")
        XCTAssertEqual(app.state, .runningForeground)
    }

    private func report(_ when: String) {
        sleep(1)
        let t = (try? String(contentsOfFile: "/tmp/curvecrew-state.txt", encoding: .utf8)) ?? "no state file"
        print("REPORT \(when)\n\(t)\nREPORT END")
    }

    func test1_FullSizePhotos() { measure("full-size", ["-fullSizeThumbs", "YES"]) }
    func test2_SmallPhotos() { measure("small", []) }
}
