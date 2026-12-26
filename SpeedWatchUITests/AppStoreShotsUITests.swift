import XCTest

/// Second way to take the App Store pictures, for when `simctl io screenshot`
/// writes nothing. tools/ci/appstore-shots.sh passes the list; without it the
/// test is skipped. Each line: name|seconds to wait|launch argument|…
final class AppStoreShotsUITests: XCTestCase {
    func testTakePictures() throws {
        let env = ProcessInfo.processInfo.environment
        guard let list = env["SHOT_LIST"], let dir = env["SCREENSHOT_DIR"] else { throw XCTSkip("No picture list") }
        let app = XCUIApplication()
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow While Using App"]
        for line in try String(contentsOfFile: list, encoding: .utf8).split(separator: "\n") {
            let parts = line.split(separator: "|").map(String.init)
            guard parts.count > 2, let wait = TimeInterval(parts[1]) else { continue }
            app.terminate()
            app.launchArguments = Array(parts[2...])
            app.launch()
            if allow.waitForExistence(timeout: 3) { allow.tap() }
            RunLoop.current.run(until: Date().addingTimeInterval(wait))
            let png = XCUIScreen.main.screenshot().pngRepresentation
            try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent(parts[0] + ".png"))
            print("SHOT \(parts[0]) \(png.count) bytes")
        }
    }
}
