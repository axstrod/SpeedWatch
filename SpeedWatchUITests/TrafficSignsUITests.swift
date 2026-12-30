import XCTest

/// Turning on the traffic signs layer, choosing types, and moving the map with it on.
final class TrafficSignsUITests: XCTestCase {
    private let app = XCUIApplication()

    private func launch(_ args: [String]) {
        continueAfterFailure = false
        app.launchArguments = (args.contains("-SWMapAt") ? [] : ["-SWMapAt", "37.3440,-121.8760"]) + ["-layerCameras", "NO", "-layerRedLights", "NO", "-showSchools", "NO"] + args
        app.launch()
        XCTAssertTrue(app.buttons["whereTo"].waitForExistence(timeout: 90))
        sleep(10)
    }

    /// Every common type on, whatever an earlier test switched off (the app remembers).
    private let manySigns = ["-layerSigns", "YES", "-signTypesShown", "(stop, allway, partstop, yield, light, pedsignal)", "-baseMap", "hybrid"]

    private func save(_ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir + "/\(name).png"))
    }

    private func pins(_ type: String) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(identifier: "signPin-\(type)")
    }

    private func flip(_ id: String) {
        let s = app.switches[id].firstMatch
        XCTAssertTrue(s.waitForExistence(timeout: 15), id)
        s.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        sleep(1)
    }

    func test1_ChooseWhatShows() {
        launch([])
        XCTAssertFalse(pins("stop").firstMatch.exists, "off until switched on")
        app.buttons["mapStyleMenu"].tap()
        flip("signLayerToggle")
        app.descendants(matching: .any)["chooseSigns"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Traffic signs"].waitForExistence(timeout: 10))
        app.buttons["signsAll"].tap()
        sleep(1)
        save("signs-picker")
        app.navigationBars["Traffic signs"].buttons.firstMatch.tap()
        app.navigationBars["Layers"].buttons["Done"].tap()
        XCTAssertTrue(pins("stop").firstMatch.waitForExistence(timeout: 15), "no stop signs")
        XCTAssertTrue(pins("light").firstMatch.waitForExistence(timeout: 5), "no traffic lights")
        sleep(4)
        save("signs-map")

        app.buttons["mapStyleMenu"].tap()
        app.descendants(matching: .any)["chooseSigns"].firstMatch.tap()
        flip("signType-stop")
        app.navigationBars["Traffic signs"].buttons.firstMatch.tap()
        app.navigationBars["Layers"].buttons["Done"].tap()
        sleep(3)
        XCTAssertFalse(pins("stop").firstMatch.exists, "stop signs stay after switching them off")
        XCTAssertTrue(pins("light").firstMatch.exists)
        save("signs-lights-only")

        app.buttons["mapStyleMenu"].tap()
        let credits = app.descendants(matching: .any)["creditBar"].firstMatch
        for _ in 0..<4 where !(credits.exists && credits.isHittable) { app.swipeUp() }
        credits.tap()
        XCTAssertTrue(app.navigationBars["Credits"].waitForExistence(timeout: 10))
        sleep(1)
        save("credits")
    }

    /// Signs over satellite pictures with street names, on both maps that show them.
    func test1b_Hybrid() {
        launch(manySigns)
        XCTAssertTrue(pins("stop").firstMatch.waitForExistence(timeout: 15))
        save("signs-hybrid")
        app.terminate()
        app.launchArguments = ["-SWTab", "garage", "-SWGarage", "stopsigns"]
        app.launch()
        let hybrid = app.segmentedControls.buttons["Hybrid"].firstMatch
        XCTAssertTrue(hybrid.waitForExistence(timeout: 60))
        hybrid.tap()
        sleep(12)
        XCTAssertTrue(hybrid.isSelected)
        save("stats-map-hybrid")
    }

    /// About a mile of San José from top to bottom, with 80 to 200 signs in view. Much wider
    /// and there are more than the layer's limit, so it shows none.
    private let wideMap = ["-SWMapAt", "37.3480,-121.8680", "-SWMapTall", "1200", "-SWSignLog", "YES"]

    /// The script logs the app's memory while this pans; once with the layer on, once
    /// without, both over satellite pictures (the heaviest map). Every pan is undone,
    /// so the map stays put, and each one changes which signs are in view.
    private func move(_ name: String) {
        let map = app.windows.firstMatch
        func at(_ x: Double, _ y: Double) -> XCUICoordinate { map.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)) }
        func drag(_ a: XCUICoordinate, _ b: XCUICoordinate) {
            a.press(forDuration: 0.05, thenDragTo: b, withVelocity: .default, thenHoldForDuration: 0.5)
        }
        let log = "/tmp/curvecrew-signs.txt"
        print("MEMORY START \(name) \(Int(Date().timeIntervalSince1970))")
        for _ in 0..<20 {
            drag(at(0.75, 0.45), at(0.25, 0.45)); drag(at(0.25, 0.45), at(0.75, 0.45))
            drag(at(0.5, 0.6), at(0.5, 0.35)); drag(at(0.5, 0.35), at(0.5, 0.6))
        }
        print("MEMORY END \(name) \(Int(Date().timeIntervalSince1970))")
        XCTAssertEqual(app.state, .runningForeground)
        save("signs-moved-\(name)")
        // The app's own list of how many pins it gave the map after each move.
        let counts = ((try? String(contentsOfFile: log, encoding: .utf8)) ?? "").split(separator: "\n")
            .compactMap { $0.split(separator: " ").last.flatMap { Int($0) } }
        print("MEMORY PINS \(name) \(counts)")
        if name == "off" {
            XCTAssertEqual(counts.max() ?? 0, 0)
        } else {
            XCTAssertGreaterThan(counts.filter { $0 > 60 }.count, 10, "\(counts) signs on the map")
        }
    }
    func test2_MoveWithoutSigns() { launch(["-layerSigns", "NO", "-baseMap", "hybrid"] + wideMap); move("off") }
    func test3_MoveWithSigns() { launch(manySigns + wideMap); move("on") }
}
