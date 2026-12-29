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

    /// With a watched road, opening the app reads the live Caltrans feeds.
    func test3_WatchedRoad() {
        let road = #"[{"id":"r1","name":"Skyline","line":[[37.36,-122.24],[37.31,-122.18],[37.25,-122.12]]}]"#
        let hex = Data(road.utf8).map { String(format: "%02x", $0) }.joined()
        app.launchArguments = ["-UITest", "-testPurchase", "YES", "-crashTest", "none", "-watchedRoads", "<\(hex)>"]
        app.launch()
        for n in 1...6 { sleep(9); report("watched road, \(n * 10) s") }
        XCTAssertEqual(app.state, .runningForeground)
    }

    /// The Drive map keeps living behind the other tabs: with the heatmap of a
    /// year of drives, and with satellite pictures.
    func test4_HeatmapBehind() { measure("heatmap", ["-showHeatmap", "YES", "-keepMapBehind", "YES"]) }
    func test5_SatelliteHeatmapBehind() { measure("satellite heatmap", ["-showHeatmap", "YES", "-baseMap", "hybrid", "-keepMapBehind", "YES"]) }

    /// The heatmap in view: memory while the map moves and zooms, and a picture of the colors.
    func test7_HeatmapInView() {
        app.launchArguments = ["-UITest", "-testPurchase", "YES", "-crashTest", "none", "-showHeatmap", "YES", "-baseMap", "hybrid"]
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Drive"].waitForExistence(timeout: 90))
        sleep(20)
        report("heatmap in view, just opened")
        if let dir = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"] {
            try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir + "/heatmap.png"))
        }
        let map = app.windows.firstMatch
        for n in 1...4 {
            for _ in 0..<3 { map.swipeLeft(velocity: .fast); map.swipeRight(velocity: .fast) }
            map.pinch(withScale: 0.5, velocity: -1)
            map.pinch(withScale: 2, velocity: 1)
            report("heatmap in view, round \(n)")
        }
        XCTAssertEqual(app.state, .runningForeground)
    }
    func test6_SatelliteHeatmapRemoved() { measure("map removed", ["-showHeatmap", "YES", "-baseMap", "hybrid"]) }
}
