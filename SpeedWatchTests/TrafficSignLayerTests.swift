import MapKit
import XCTest
@testable import SpeedWatch

/// The traffic signs layer on the Drive map.
@MainActor
final class TrafficSignLayerTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite = ""

    override func setUp() async throws {
        suite = "signs-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }
    override func tearDown() async throws { UserDefaults().removePersistentDomain(forName: suite) }

    private func list(_ signs: [StopSign]) -> TrafficSignLayer.Lookup {
        let m = StopSignMap(signs, defaults: defaults)
        return { m.signs(lat: $0, lng: $1, limit: $2) }
    }
    private func grid(_ n: Int, heading: Double = 0) -> [StopSign] {
        (0..<n).map { StopSign(lat: 37.33 + Double($0 / 20) * 0.0004, lng: -121.89 + Double($0 % 20) * 0.0004, heading: heading) }
    }
    private func region(_ span: Double) -> MKCoordinateRegion {
        MKCoordinateRegion(center: .init(latitude: 37.333, longitude: -121.886), span: .init(latitudeDelta: span, longitudeDelta: span))
    }

    func testOffUntilSwitchedOnAndRemembered() {
        let l = TrafficSignLayer(lookups: [.stop: [list(grid(5))]], defaults: defaults)
        l.update(region: region(0.02))
        XCTAssertEqual(l.status, .off)
        XCTAssertTrue(l.pins.isEmpty)
        l.isOn = true
        l.set(.stop, shown: false)
        let again = TrafficSignLayer(lookups: [.stop: [list(grid(5))]], defaults: defaults)
        XCTAssertTrue(again.isOn)
        XCTAssertFalse(again.isShown(.stop))
    }

    func testOnlyTypesWithRecordsGetASwitchAndOnlyChosenOnesShow() {
        let l = TrafficSignLayer(lookups: [.stop: [list(grid(5))], .light: [list(grid(3))], .yield: []], defaults: defaults)
        XCTAssertEqual(l.types, [.stop, .light])
        l.isOn = true
        l.update(region: region(0.02))
        XCTAssertEqual(l.pins.count, 8)
        l.set(.stop, shown: false)
        l.update(region: region(0.02))
        XCTAssertEqual(l.pins.map(\.type), [.light, .light, .light])
        l.showNone()
        l.update(region: region(0.02))
        XCTAssertTrue(l.pins.isEmpty)
        XCTAssertEqual(l.status, .showing, "nothing chosen isn't missing data")
        l.showAll()
        XCTAssertEqual(l.shown, [.stop, .light])
    }

    func testNeverMorePinsThanTheLimit() {
        let l = TrafficSignLayer(lookups: [.stop: [list(grid(400))]], defaults: defaults)
        l.isOn = true
        l.update(region: region(0.03))
        XCTAssertEqual(l.status, .zoomIn)
        XCTAssertTrue(l.pins.isEmpty)
        l.update(lat: 37.333, lng: -121.886)
        XCTAssertEqual(l.pins.count, TrafficSignLayer.mostGuiding, "navigation keeps the nearest")
        l.update(region: region(0.2))
        XCTAssertEqual(l.status, .zoomIn)
        XCTAssertTrue(l.pins.isEmpty)
    }

    func testSameSignInTwoListsShowsOnceButOppositeSidesBothShow() {
        let a = StopSign(lat: 37.333, lng: -121.886, heading: 5)
        let copy = StopSign(lat: 37.33305, lng: -121.886, heading: 10)
        let opposite = StopSign(lat: 37.33308, lng: -121.88605, heading: 180)
        let l = TrafficSignLayer(lookups: [.stop: [list([a]), list([copy, opposite])]], defaults: defaults)
        l.isOn = true
        l.update(region: region(0.02))
        XCTAssertEqual(l.pins.count, 2)
    }

    func testRecordsStackedOnOneSpotAreOnePin() {
        let stack = [0.0, 90, 180, 270].map { StopSign(lat: 37.333, lng: -121.886, heading: $0) }
        let post = StopSign(lat: 37.33315, lng: -121.886, heading: 175)       // 17 m from the middle
        let l = TrafficSignLayer(lookups: [.stop: [list(stack), list([post])]], defaults: defaults)
        l.isOn = true
        l.update(region: region(0.02))
        XCTAssertEqual(l.pins.count, 1)
    }

    func testEmptyAreaSaysSo() {
        let l = TrafficSignLayer(lookups: [.stop: [list(grid(5))]], defaults: defaults)
        l.isOn = true
        l.update(region: MKCoordinateRegion(center: .init(latitude: 36, longitude: -120), span: .init(latitudeDelta: 0.02, longitudeDelta: 0.02)))
        XCTAssertEqual(l.status, .noneHere)
    }

    /// The real files: downtown San José has both, quickly enough to do on every pan.
    func testBundledSignsDowntown() {
        let l = TrafficSignLayer()
        XCTAssertEqual(l.types, [.stop, .allway, .partstop, .yield, .light, .pedsignal, .hawk, .beacon, .warning, .radar, .calming])
        let wasOn = l.isOn, was = l.shown
        defer { l.isOn = wasOn; l.showNone(); was.forEach { l.set($0, shown: true) } }
        l.isOn = true; l.showAll()
        l.update(region: region(0.006))
        XCTAssertEqual(l.status, .showing)
        XCTAssertTrue(l.pins.contains { $0.type == .light })
        let start = Date()
        for i in 0..<20 { l.update(region: MKCoordinateRegion(center: .init(latitude: 37.33 + Double(i) * 0.002, longitude: -121.88), span: .init(latitudeDelta: 0.02, longitudeDelta: 0.01))) }
        XCTAssertLessThan(Date().timeIntervalSince(start) / 20, 0.25)
    }
}
