import XCTest

/// Adds a preview video to a road, watches it and removes it, once from Photos
/// (CI puts a 1080p clip in the simulator's library) and once from a file.
final class RoadVideoUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    private func snapshot(_ name: String) {
        let shot = XCUIScreen.main.screenshot()
        if let dir = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"] {
            try? shot.pngRepresentation.write(to: URL(fileURLWithPath: dir + "/\(name).png"))
        }
    }

    private func find(_ id: String, scrolls: Int = 12) -> XCUIElement {
        let e = app.descendants(matching: .any).matching(identifier: id).firstMatch
        for _ in 0..<scrolls where !(e.exists && e.isHittable) {
            app.swipeUp(velocity: .slow)
            RunLoop.current.run(until: Date().addingTimeInterval(1))
        }
        return e
    }

    private func saveWatchRemove(_ shots: String) {
        let save = app.buttons["saveRoadVideo"]
        XCTAssertTrue(save.waitForExistence(timeout: 90), "the cutting screen never opened")
        RunLoop.current.run(until: Date().addingTimeInterval(3))
        snapshot(shots + "-cut")
        save.tap()
        // Shrinking takes over a minute here: the simulator has no video chip.
        let saving = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Saving your video'")).firstMatch
        if saving.waitForExistence(timeout: 5) { snapshot(shots + "-saving") }
        XCTAssertTrue(saving.waitForNonExistence(timeout: 400), "saving never finished")
        if save.exists { snapshot(shots + "-notsaved"); XCTFail("saving failed"); return }
        let watch = find("watchRoadVideo")
        if !watch.exists { snapshot(shots + "-missing"); print(app.debugDescription); XCTFail("the saved video isn't on the road page"); return }
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        snapshot(shots + "-saved")
        watch.tap()
        let close = app.buttons["closeRoadVideo"]
        XCTAssertTrue(close.waitForExistence(timeout: 20))
        snapshot(shots + "-controls")
        XCTAssertTrue(close.waitForNonExistence(timeout: 60), "the buttons never hid")
        snapshot(shots + "-watch")
        // The buttons hide while it plays; a tap brings them back.
        let middle = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45))
        for _ in 0..<3 where !close.exists { middle.tap(); _ = close.waitForExistence(timeout: 3) }
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 30), "the video didn't close")
        RunLoop.current.run(until: Date().addingTimeInterval(2))
        let change = find("changeRoadVideo", scrolls: 3)
        change.tap()
        app.buttons["Remove video"].tap()
        let remove = app.buttons["Remove"].firstMatch
        if !remove.waitForExistence(timeout: 30) { snapshot(shots + "-noremove"); print(app.debugDescription); XCTFail("no Remove button"); return }
        // A slow Mac can miss a tap while the alert is still sliding in. Tap again only if it's still open.
        let alert = app.alerts["Remove this video?"]
        var taps = 0
        repeat {
            RunLoop.current.run(until: Date().addingTimeInterval(1))
            guard remove.exists else { break }
            remove.tap()
            taps += 1
        } while !alert.waitForNonExistence(timeout: 15) && taps < 3
        print("ROADVIDEO \(shots): Remove tapped \(taps) time(s), alert open: \(alert.exists)")
        // The alert closed, so the video must be gone: this part gets no second try.
        let gone = app.descendants(matching: .any).matching(identifier: "watchRoadVideo").firstMatch.waitForNonExistence(timeout: 60)
        let back = app.descendants(matching: .any).matching(identifier: "addRoadVideo").firstMatch.waitForExistence(timeout: 60)
        snapshot(shots + "-removed")
        if !gone || !back { print(app.debugDescription) }
        XCTAssertTrue(gone, "the video is still on the road page after Remove (\(taps) taps, alert open: \(alert.exists))")
        XCTAssertTrue(back, "the add button didn't come back after Remove")
    }

    /// 2560x1440, so it gets shrunk. Only 2 seconds, since these Macs can need a minute per second of video.
    func test1_FromAFile() throws {
        let clip = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("SpeedWatchTests/road-clip-short.mp4").path
        app.launchArguments = ["-SWTab", "roads", "-SWRoad", "rd-h9", "-SWSlowControls", "YES", "-SWRoadVideoFile", clip]
        app.launch()
        if !app.buttons["saveRoadVideo"].waitForExistence(timeout: 60) { _ = find("addRoadVideo") }
        saveWatchRemove("file")
    }

    /// Another road than test 1, so one can't spoil the other.
    func test2_FromPhotos() throws {
        app.launchArguments = ["-SWTab", "roads", "-SWRoad", "rd-35", "-SWSlowControls", "YES"]
        app.launch()
        XCTAssertTrue(app.navigationBars.firstMatch.waitForExistence(timeout: 60))
        let add = find("addRoadVideo")
        XCTAssertTrue(add.exists, "no way to add a video on the road page")
        snapshot("photos-add")
        add.tap()
        app.buttons["From Photos"].tap()
        let tile = app.images.matching(NSPredicate(format: "identifier == 'PXGGridLayout-Info' OR label BEGINSWITH 'Video'")).firstMatch
        if !tile.waitForExistence(timeout: 60) { snapshot("photos-picker"); print(app.debugDescription); XCTFail("no video in the picker"); return }
        snapshot("photos-picker")
        tile.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        saveWatchRemove("photos")
    }
}
