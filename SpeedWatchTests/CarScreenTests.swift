import CoreLocation
import SwiftUI
import XCTest
@testable import SpeedWatch

@MainActor
final class CarScreenTests: XCTestCase {
    private typealias S = DriveActivityAttributes.ContentState

    // MARK: Drive card

    func testTurnDistanceUpdatesAreThrottled() {
        let t = Date()
        let a = S(speedMph: 40, limitMph: nil, over: false, alert: nil, next: "Turn left", nextIn: "0.5 mi")
        var b = a; b.nextIn = "0.4 mi"
        XCTAssertFalse(DriveLiveActivity.shouldSend(b, after: a, lastSent: t, now: t.addingTimeInterval(1)))
        XCTAssertTrue(DriveLiveActivity.shouldSend(b, after: a, lastSent: t, now: t.addingTimeInterval(3)))
    }

    func testCardFromAnOlderVersionStillReads() throws {
        let old = #"{"speedMph":30,"over":false,"next":"Turn left"}"#
        XCTAssertNil(try JSONDecoder().decode(S.self, from: Data(old.utf8)).nextIn)
    }

    func testTurnArrows() {
        XCTAssertEqual(TurnSymbol.name(for: "Turn left onto Hicks Rd"), "arrow.turn.up.left")
        XCTAssertEqual(TurnSymbol.name(for: "Keep right"), "arrow.up.right")
        XCTAssertEqual(TurnSymbol.name(for: "Arrive at the destination on the left"), "flag.checkered")
        XCTAssertEqual(TurnSymbol.name(for: "Continue"), "arrow.up")
    }

    // MARK: Widget

    func testNearestRoad() throws {
        let roads = [
            WidgetRoad(id: "far", name: "Far", kind: "Calm", miles: 5, free: true, ends: [[37.60, -122.0], [37.70, -122.0]]),
            WidgetRoad(id: "paid", name: "Paid", kind: "Twisty", miles: 5, free: false, ends: [[37.31, -122.0], [37.40, -122.0]]),
        ]
        let paid = try XCTUnwrap(NearestRoad.pick(roads, lat: 37.30, lng: -122.0, premium: true))
        XCTAssertEqual(paid.road.id, "paid")
        XCTAssertEqual(paid.away, 0.69, accuracy: 0.02)
        XCTAssertEqual(paid.direction, "N")
        XCTAssertEqual(NearestRoad.pick(roads, lat: 37.30, lng: -122.0, premium: false)?.road.id, "far")
        XCTAssertNil(NearestRoad.pick(roads, lat: 34.05, lng: -118.24, premium: true), "Los Angeles is too far")
        XCTAssertEqual(NearestRoad.compass(-1), "N")
        XCTAssertEqual(NearestRoad.compass(-135), "SW")
        XCTAssertEqual(NearestRoad.compass(100), "E")
    }

    /// Fails when the roads changed and tools/build_widget_roads.py wasn't run.
    func testWidgetRoadsMatchTheApp() throws {
        let all = BayAreaRoads.shared
        let widget = NearestRoad.load()
        XCTAssertEqual(Set(widget.map(\.id)), Set(all.roads.filter { all.line($0).count > 1 }.map(\.id)))
        for w in widget {
            let r = try XCTUnwrap(all.road(w.id))
            XCTAssertEqual(w.name, r.name)
            XCTAssertEqual(w.free, all.isPreview(w.id), w.id)
            let start = try XCTUnwrap(all.start(r))
            XCTAssertEqual(w.ends[0][0], start.latitude, accuracy: 0.001, w.id)
            XCTAssertEqual(w.ends[0][1], start.longitude, accuracy: 0.001, w.id)
        }
    }

    func testWidgetRefreshIsRare() {
        let t = Date()
        XCTAssertTrue(WidgetRefresh.isDue(miles: 0, now: t, last: nil))
        XCTAssertFalse(WidgetRefresh.isDue(miles: 3, now: t.addingTimeInterval(60), last: (0, t)))
        XCTAssertFalse(WidgetRefresh.isDue(miles: 1, now: t.addingTimeInterval(900), last: (0, t)))
        XCTAssertTrue(WidgetRefresh.isDue(miles: 3, now: t.addingTimeInterval(400), last: (0, t)))
        XCTAssertTrue(WidgetRefresh.isDue(miles: 0, now: t.addingTimeInterval(5), last: (40, t)), "a new drive")
    }

    // MARK: Connected screen

    func testConnectedScreenZoom() {
        XCTAssertEqual(CarScreenContainer.zoom(height: 1080), 2)
        XCTAssertEqual(CarScreenContainer.zoom(height: 480), 1)
    }

    /// The first version crashed the app the moment a screen was connected.
    func testConnectedScreenLaysOut() {
        let content = UIHostingController(rootView: CarScreenView())
        let c = CarScreenContainer(content: content)
        let w = UIWindow(frame: CGRect(x: 0, y: 0, width: 1920, height: 1080))
        w.rootViewController = c
        w.isHidden = false
        for _ in 0..<3 { c.view.setNeedsLayout(); c.view.layoutIfNeeded() }
        XCTAssertEqual(content.view.bounds.size, CGSize(width: 960, height: 540))
        XCTAssertEqual(content.view.frame.width, 1920, accuracy: 0.5)
        w.isHidden = true
    }

    func testFullSizeAfterTheScreenChangesMode() {
        let small = CGSize(width: 720, height: 480), full = CGSize(width: 1920, height: 1080)
        XCTAssertEqual(CarScreen.fullSize(scene: small, screen: full), full)
        XCTAssertEqual(CarScreen.fullSize(scene: small, screen: .zero), small)
    }

    func testPassedCameraIsDropped() {
        func at(course: Double, speed: Double = 15) -> CLLocation {
            CLLocation(coordinate: .init(latitude: 37.3, longitude: -121.9), altitude: 0, horizontalAccuracy: 5,
                       verticalAccuracy: 5, course: course, speed: speed, timestamp: Date())
        }
        func passed(_ l: CLLocation, meters: Double = 330) -> Bool {     // camera is due north
            CameraStore.isPassed(l, lat: 37.303, lng: -121.9, meters: meters)
        }
        XCTAssertFalse(passed(at(course: 350)), "ahead")
        XCTAssertTrue(passed(at(course: 180)), "behind")
        XCTAssertFalse(passed(at(course: 180, speed: 0)), "stopped")
        XCTAssertFalse(passed(at(course: 180), meters: 30), "right here")
        XCTAssertFalse(passed(at(course: -1)), "no direction")
    }

    func testMapJumpsOnlyWhenFarBehind() {
        let here = CLLocationCoordinate2D(latitude: 37.3, longitude: -121.9)
        let near = CLLocationCoordinate2D(latitude: 37.3003, longitude: -121.9)     // 33 m
        let far = CLLocationCoordinate2D(latitude: 37.302, longitude: -121.9)       // 222 m
        XCTAssertTrue(CarScreenView.isBehind(nil, here, speed: 15))
        XCTAssertFalse(CarScreenView.isBehind(here, near, speed: 15))
        XCTAssertTrue(CarScreenView.isBehind(here, far, speed: 15))
        XCTAssertFalse(CarScreenView.isBehind(here, CLLocationCoordinate2D(latitude: 37.3009, longitude: -121.9), speed: 40), "highway")
    }

    // MARK: Pictures (Apple's CarPlay sizes)

    func testDrawCards() throws {
        let states: [(String, S)] = [
            ("turn", S(speedMph: 38, limitMph: 35, over: false, alert: nil, next: "Turn right onto Alamitos Rd", nextIn: "0.4 mi")),
            ("camera", S(speedMph: 52, limitMph: 35, over: true, alert: "Camera 35 mph · 800 ft", next: "Turn right", nextIn: "0.4 mi")),
            ("plain", S(speedMph: 104, limitMph: nil, over: false, alert: nil, next: nil)),
        ]
        for (name, s) in states {
            for (w, h) in [(240.0, 78.0), (240, 100), (170, 78)] {
                try draw(CarDriveCard(title: "Driving", s: s).frame(width: w, height: h).background(.black), "card-\(name)-\(Int(w))x\(Int(h))")
            }
        }
        let near = NearestRoad.pick(NearestRoad.load(), lat: 37.2358, lng: -121.9624, premium: true)
        let contents: [(String, NearbyRoadCard.Content)] = [("road", .road(try XCTUnwrap(near))), ("nolocation", .noLocation), ("none", .noneNear)]
        for (name, c) in contents {
            try draw(NearbyRoadCard(content: c).padding(14).frame(width: 158, height: 158)
                .background(Color(red: 0.07, green: 0.08, blue: 0.10)), "widget-\(name)")
        }
    }

    private func draw(_ v: some View, _ name: String) throws {
        let r = ImageRenderer(content: v)
        r.scale = 3
        let png = try XCTUnwrap(r.uiImage?.pngData())
        guard let dir = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"] else { return }
        try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
    }
}
