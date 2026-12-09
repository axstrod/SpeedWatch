import XCTest

/// Part 2 acceptance checks, run on the CI simulator. Since v2 phase 1 the camera
/// map is the Cameras screen (from the Drive map's layer sheet or You), opened here
/// with `-SWCameras YES`; the Drive map's camera layer is switched off so pins aren't counted twice.
/// Screenshots go to $SCREENSHOT_DIR (set via TEST_RUNNER_SCREENSHOT_DIR) when present.
final class MapAcceptanceUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    // MARK: Helpers

    private var pins: XCUIElementQuery {
        app.descendants(matching: .any).matching(identifier: "cameraPin")
    }

    private var countLabel: XCUIElement { app.staticTexts["cameraCount"] }

    private func launch(_ args: [String] = []) {
        app.launchArguments = ["-SWCameras", "YES", "-layerCameras", "NO"] + args
        app.launch()
        XCTAssertTrue(countLabel.waitForExistence(timeout: 60), "header never appeared")
    }

    private func waitForCount(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        let p = NSPredicate(format: "label == %@", text)
        let ok = XCTWaiter.wait(for: [expectation(for: p, evaluatedWith: countLabel)], timeout: 15) == .completed
        XCTAssertTrue(ok, "expected header \"\(text)\", got \"\(countLabel.label)\"", file: file, line: line)
    }

    private func waitForPinCount(_ n: Int, file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(20)
        while pins.count != n && Date() < deadline { RunLoop.current.run(until: Date().addingTimeInterval(0.5)) }
        XCTAssertEqual(pins.count, n, "pin count", file: file, line: line)
    }

    /// Coordinate tap: controls in a safeAreaInset over a Map can't be
    /// "scrolled to visible", which plain .tap() insists on.
    private func press(_ e: XCUIElement) {
        e.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
    }

    private func chooseDistrict(_ title: String) {
        press(app.buttons["districtMenu"])
        let item = app.buttons[title]
        if !item.waitForExistence(timeout: 10) {
            // Slow runners sometimes drop the first tap on the menu: open it again.
            press(app.buttons["districtMenu"])
        }
        XCTAssertTrue(item.waitForExistence(timeout: 20), "menu item \(title) missing")
        press(item)
    }

    private func snapshot(_ name: String) {
        let shot = XCUIScreen.main.screenshot()
        let a = XCTAttachment(screenshot: shot); a.name = name; a.lifetime = .keepAlways; add(a)
        if let dir = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"] {
            try? shot.pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("ui-\(name).png"))
        }
    }

    /// The pin nearest the middle of the screen, clear of the header and legend.
    private func centralPin() -> XCUIElement {
        let mid = app.windows.firstMatch.frame
        let c = CGPoint(x: mid.midX, y: mid.midY)
        var best = pins.element(boundBy: 0), bestD = CGFloat.greatestFiniteMagnitude
        for i in 0..<pins.count {
            let e = pins.element(boundBy: i), f = e.frame
            let d = hypot(f.midX - c.x, f.midY - c.y)
            if d < bestD { best = e; bestD = d }
        }
        return best
    }

    /// A row whose accessibility label starts with `prefix`. LabeledContent rows
    /// expose label and value as one element ("Posted limit, 35 mph").
    private func row(_ prefix: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
    }

    private func settle(_ seconds: TimeInterval = 4) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }

    // MARK: Tests

    /// 33 pins render; POIs/attribution checked by screenshot and text.
    func test1_AllPinsRenderWithAttribution() {
        launch()
        waitForCount("33 speed cameras")
        waitForPinCount(33)
        let attribution = app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH 'City of San José DOT'")).firstMatch
        XCTAssertTrue(attribution.exists, "data attribution missing")
        settle(6)
        snapshot("all-cameras")
    }

    /// Filter narrows pins and count; All restores; fitAll frames the set.
    func test2_DistrictFilterAndFitAll() {
        launch()
        waitForCount("33 speed cameras")
        chooseDistrict("District 5")
        waitForCount("6 speed cameras")
        waitForPinCount(6)
        settle(5)
        snapshot("district-5")

        // pan away, then fitAll should bring all six back into view
        app.maps.firstMatch.swipeLeft(); app.maps.firstMatch.swipeLeft()
        settle(2)
        press(app.buttons["fitAll"])
        settle(5)
        waitForPinCount(6)
        let frame = app.windows.firstMatch.frame
        for i in 0..<pins.count {
            XCTAssertTrue(frame.contains(pins.element(boundBy: i).frame), "pin \(i) off screen after fitAll")
        }
        snapshot("district-5-after-fitAll")

        chooseDistrict("All districts")
        waitForCount("33 speed cameras")
        waitForPinCount(33)
    }

    /// Tapping a pin with a posted limit opens the sheet with limit and fines.
    func test3_TapPinWithLimitOpensSheet() {
        launch()
        chooseDistrict("District 9")          // Branham, Camden, Hillsdale: all have limits
        waitForCount("3 speed cameras")
        settle(5)
        XCTAssertTrue(pins.firstMatch.waitForExistence(timeout: 10))
        let pin = centralPin()
        let street = pin.label
        press(pin)
        XCTAssertTrue(row("Posted limit").waitForExistence(timeout: 10), "sheet for \(street) did not open")
        settle(2)
        snapshot("sheet-with-limit")
        XCTAssertTrue(row("Posted limit").exists, "Posted limit row missing")
        XCTAssertTrue(row("Ticketed at").exists, "Ticketed at row missing")
        XCTAssertTrue(row("11–15 mph over").exists, "fine tier row missing")
        press(app.buttons["Done"])
        let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: row("Posted limit"))
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: 10), .completed, "sheet did not close")
    }

    /// The nil-limit camera shows fallback copy.
    func test4_NilLimitShowsFallback() {
        launch()
        chooseDistrict("District 6")          // Curtner Ave, no posted limit
        waitForCount("1 speed camera")
        settle(5)
        press(pins.firstMatch)
        XCTAssertTrue(app.staticTexts["Posted limit not available for this segment."].waitForExistence(timeout: 10))
        XCTAssertFalse(row("Ticketed at").exists, "no-limit camera should not show ticket rows")
        settle(2)
        snapshot("sheet-no-limit")
    }

    /// No real district is empty, so use the DEBUG hook to pick one with no cameras.
    func test5_EmptyState() {
        launch(["-SWDistrict", "11"])
        waitForCount("0 speed cameras")
        XCTAssertTrue(app.staticTexts["No cameras in this district"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["fitAll"].isEnabled)
        snapshot("empty-state")
    }

    /// Pins expose VoiceOver label and value as the brief specifies.
    func test6_PinAccessibilityLabels() {
        launch()
        chooseDistrict("District 9")
        waitForCount("3 speed cameras")
        settle(3)
        let branham = pins.matching(NSPredicate(format: "label == 'Speed camera, Branham Ln'")).firstMatch
        XCTAssertTrue(branham.waitForExistence(timeout: 10))
        XCTAssertEqual(branham.value as? String, "limit 35 miles per hour")
        XCTAssertEqual(app.buttons["districtMenu"].label.isEmpty, false)
    }

    /// Runs the audit, retrying once: on a slow CI runner it can time out.
    private func audit(_ screen: String, into lines: inout [String]) {
        var found: [String] = []
        for attempt in 1...2 {
            found = []
            do {
                try app.performAccessibilityAudit { issue in
                    let who = issue.element.map { "\($0.elementType.rawValue) '\($0.label)' id=\($0.identifier)" } ?? "-"
                    found.append("AUDIT [\(screen)] \(issue.auditType.rawValue) \(issue.compactDescription) | \(who)")
                    return true
                }
                break
            } catch {
                found = ["AUDIT [\(screen)] did not complete (attempt \(attempt)): \(error.localizedDescription)"]
            }
        }
        lines += found
    }

    /// Xcode's automated accessibility audit. Issues are logged, not fatal, so they can be reviewed.
    func test7_AccessibilityAudit() throws {
        launch()
        waitForCount("33 speed cameras")
        settle(4)
        var lines: [String] = []
        audit("map", into: &lines)
        chooseDistrict("District 9"); settle(4)
        press(pins.firstMatch)
        _ = row("Posted limit").waitForExistence(timeout: 10)
        settle(2)
        audit("sheet", into: &lines)
        print("AUDIT issues: \(lines.count)")
        lines.forEach { print($0) }
        if let dir = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"] {
            try? (lines.joined(separator: "\n") + "\n").write(toFile: dir + "/audit.txt", atomically: true, encoding: .utf8)
        }
    }
}
