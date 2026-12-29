import XCTest
@testable import SpeedWatch

/// How far ahead or behind convoy friends are, and the heads-ups.
final class ConvoyGapsTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private let alex = UUID()
    private let perDegree = 111_195.0

    /// A point `x` metres east and `y` metres north of a San Jose origin.
    private func point(_ x: Double, _ y: Double) -> (lat: Double, lng: Double) {
        let lat = 37.2 + y / perDegree
        return (lat, -121.8 + x / (perDegree * cos(37.2 * .pi / 180)))
    }

    /// Runs a convoy: each closure gives a place on `road` (metres driven) every 4 seconds.
    private func drive(seconds: Int, road: (Double) -> (Double, Double), me: (Double) -> Double, friend: (Double) -> Double,
                       monitor: inout ConvoyMonitor) -> (gap: ConvoyGap?, alerts: [(Double, ConvoyMonitor.Alert)]) {
        var last: ConvoyGap?
        var all: [(Double, ConvoyMonitor.Alert)] = []
        for s in stride(from: 0, through: seconds, by: 4) {
            let t = Double(s), now = t0.addingTimeInterval(t)
            func at(_ d: Double) -> (lat: Double, lng: Double, heading: Double) {
                let a = road(d), b = road(d + 1)
                let p = point(a.0, a.1)
                let h = atan2(b.0 - a.0, b.1 - a.1) * 180 / .pi
                return (p.lat, p.lng, h < 0 ? h + 360 : h)
            }
            let m = at(me(t)), f = at(friend(t))
            let r = monitor.update(me: .init(lat: m.lat, lng: m.lng, course: m.heading, at: now),
                                   friends: [.init(id: alex, name: "alex", lat: f.lat, lng: f.lng, heading: f.heading, at: now)], now: now)
            last = r.gaps.first
            all += r.alerts.map { (t, $0) }
        }
        return (last, all)
    }

    private let straight: (Double) -> (Double, Double) = { (0, $0) }
    /// Up 500 m, a hairpin 60 m across, back down 500 m, and so on.
    private let switchbacks: (Double) -> (Double, Double) = { d in
        let leg = 560.0, n = Int(d / leg), r = d - Double(n) * leg
        let x = Double(n) * 60, up = n % 2 == 0
        if r <= 500 { return (x, up ? r : 500 - r) }
        return (x + (r - 500), up ? 500 : 0)
    }

    func testFriendBehindOnAStraightRoad() {
        var m = ConvoyMonitor()
        let r = drive(seconds: 120, road: straight, me: { $0 * 20 + 300 }, friend: { $0 * 20 }, monitor: &m)
        guard case .behind(let d)? = r.gap?.place else { return XCTFail("\(String(describing: r.gap))") }
        XCTAssertEqual(d, 300, accuracy: 15)
        XCTAssertEqual(r.gap?.text, "0.2 mi behind")
        XCTAssertTrue(r.alerts.isEmpty)
    }

    func testFriendAheadOnAStraightRoad() {
        var m = ConvoyMonitor()
        let r = drive(seconds: 120, road: straight, me: { $0 * 20 }, friend: { $0 * 20 + 300 }, monitor: &m)
        guard case .ahead(let d)? = r.gap?.place else { return XCTFail("\(String(describing: r.gap))") }
        XCTAssertEqual(d, 300, accuracy: 15)
    }

    func testDirectionIsKnownBeforeAnyRoadIsShared() {
        var m = ConvoyMonitor()
        let r = drive(seconds: 4, road: straight, me: { $0 * 10 }, friend: { $0 * 10 + 200 }, monitor: &m)
        guard case .ahead? = r.gap?.place else { return XCTFail("\(String(describing: r.gap))") }
    }

    func testSwitchbacksUseRoadDistanceNotStraightLine() {
        // 1,120 m apart by road is only about 120 m apart across the hill.
        for ahead in [true, false] {
            var m = ConvoyMonitor()
            let r = drive(seconds: 240, road: switchbacks, me: { $0 * 12 + (ahead ? 0 : 1_120) },
                          friend: { $0 * 12 + (ahead ? 1_120 : 0) }, monitor: &m)
            switch r.gap?.place {
            case .ahead(let d)? where ahead: XCTAssertEqual(d, 1_120, accuracy: 120)
            case .behind(let d)? where !ahead: XCTAssertEqual(d, 1_120, accuracy: 120)
            default: XCTFail("ahead \(ahead): \(String(describing: r.gap))")
            }
        }
    }

    func testPassingTheOtherWayIsNotBehind() {
        // I turned around; Alex is still coming up the road I drove.
        var trail = ConvoyTrail()
        for i in 0...20 { let p = point(0, Double(i) * 50); trail.add(lat: p.lat, lng: p.lng, at: t0.addingTimeInterval(Double(i) * 4)) }
        let p = point(5, 400)
        XCTAssertEqual(trail.match(lat: p.lat, lng: p.lng, heading: 0)!, 400, accuracy: 2)
        XCTAssertNil(trail.match(lat: p.lat, lng: p.lng, heading: 180))
        let off = point(200, 400)
        XCTAssertNil(trail.match(lat: off.lat, lng: off.lng, heading: 0))
        let beyond = point(0, 1_040)
        XCTAssertNil(trail.match(lat: beyond.lat, lng: beyond.lng, heading: 0))
    }

    func testAnotherRoadIsAway() {
        var m = ConvoyMonitor()
        var gap: ConvoyGap?
        for i in 0...10 {
            let now = t0.addingTimeInterval(Double(i) * 4), a = point(0, Double(i) * 80), b = point(2_000, Double(i) * -80)
            gap = m.update(me: .init(lat: a.lat, lng: a.lng, course: 0, at: now),
                           friends: [.init(id: alex, name: "alex", lat: b.lat, lng: b.lng, heading: 180, at: now)], now: now).gaps.first
        }
        guard case .away? = gap?.place else { return XCTFail("\(String(describing: gap))") }
    }

    func testOldPositionIsComparedWithWhereIWasThen() {
        // Alex drives right with me, but the last report is 8 seconds old.
        var m = ConvoyMonitor()
        var gap: ConvoyGap?
        for i in 0...20 {
            let t = Double(i) * 4, now = t0.addingTimeInterval(t), a = point(0, t * 25), b = point(0, max(0, t - 8) * 25)
            gap = m.update(me: .init(lat: a.lat, lng: a.lng, course: 0, at: now),
                           friends: [.init(id: alex, name: "alex", lat: b.lat, lng: b.lng, heading: 0, at: now.addingTimeInterval(-8))], now: now).gaps.first
        }
        XCTAssertEqual(gap?.place, .together)
    }

    func testDroppedBackIsSaidOnceAndReArmsAfterRegrouping() {
        // Together, then Alex falls 1,200 m back, catches up, and falls back again.
        func lag(_ t: Double) -> Double {
            let c = t.truncatingRemainder(dividingBy: 600)
            return c < 60 ? 100 : c < 200 ? 100 + (c - 60) * 8 : c < 400 ? 1_220 : max(100, 1_220 - (c - 400) * 8)
        }
        var m = ConvoyMonitor()
        let r = drive(seconds: 1_100, road: straight, me: { $0 * 20 + 2_000 }, friend: { $0 * 20 + 2_000 - lag($0) }, monitor: &m)
        XCTAssertEqual(r.alerts.count, 2, "\(r.alerts)")
        guard case .droppedBack("alex", let d)? = r.alerts.first?.1 else { return XCTFail() }
        XCTAssertGreaterThanOrEqual(d, 800)
        XCTAssertEqual(ConvoyMonitor.spoken([r.alerts[0].1]), "alex dropped back, about half a mile behind you.")
    }

    func testStoppedIsSaidOnceAndOnlyWhenApart() {
        var m = ConvoyMonitor()
        // Alex stops after 100 s; I drive on.
        let r = drive(seconds: 400, road: straight, me: { $0 * 5 + 100 }, friend: { min($0, 100) * 5 }, monitor: &m)
        let stops = r.alerts.filter { if case .stopped = $0.1 { true } else { false } }
        XCTAssertEqual(stops.count, 1, "\(r.alerts)")
        XCTAssertEqual(r.gap?.stopped, true)
        XCTAssertTrue(r.gap?.text.hasPrefix("Stopped · ") ?? false)

        // Everyone at the same light or gas stop: nothing to say.
        var both = ConvoyMonitor()
        let s = drive(seconds: 400, road: straight, me: { min($0, 100) * 15 + 80 }, friend: { min($0, 100) * 15 }, monitor: &both)
        XCTAssertTrue(s.alerts.isEmpty, "\(s.alerts)")
    }

    func testNoAlertsForAFriendWhoHasNotJoinedUp() {
        var m = ConvoyMonitor()
        let r = drive(seconds: 400, road: straight, me: { $0 * 15 + 9_000 }, friend: { _ in 0 }, monitor: &m)
        XCTAssertTrue(r.alerts.isEmpty, "\(r.alerts)")
    }

    func testLostSignalIsNotStopped() {
        var m = ConvoyMonitor()
        _ = drive(seconds: 60, road: straight, me: { $0 * 20 + 100 }, friend: { $0 * 20 }, monitor: &m)
        let p = point(0, 3_000), f = point(0, 1_200), now = t0.addingTimeInterval(150)
        let r = m.update(me: .init(lat: p.lat, lng: p.lng, course: 0, at: now),
                         friends: [.init(id: alex, name: "alex", lat: f.lat, lng: f.lng, heading: 0, at: t0.addingTimeInterval(60))], now: now)
        XCTAssertTrue(r.alerts.isEmpty)
        XCTAssertEqual(r.gaps.first?.text, "No signal for 90 sec")
        XCTAssertEqual(r.gaps.first?.stopped, false)
    }

    func testParkedPhoneKeepsReportingButATunnelDoesNot() {
        let send = ConvoyMonitor.shouldSend
        XCTAssertTrue(send(nil, 0, 0, 20))
        XCTAssertTrue(send(30, 4, 1, 20))
        XCTAssertFalse(send(0, 8, 8, 0))
        XCTAssertTrue(send(0, 24, 300, 3))      // parked
        XCTAssertFalse(send(0, 24, 24, 28))     // GPS lost at road speed
    }

    func testSpokenAlertsJoinUpAndNeverMentionSpeed() {
        let text = ConvoyMonitor.spoken([.droppedBack(name: "k20_dan", metres: 900), .droppedBack(name: "alex", metres: 850),
                                         .stopped(name: "maya", place: .ahead(1_700))])
        XCTAssertEqual(text, "k20 dan and alex dropped back. maya stopped, about 1 mile ahead.")
        XCTAssertNil(ConvoyMonitor.spoken([]))
    }

    func testDriveMapLineShowsNearestAheadAndBehind() {
        func g(_ n: String, _ p: ConvoyGap.Place) -> ConvoyGap { ConvoyGap(id: UUID(), name: n, place: p) }
        XCTAssertEqual(ConvoyStrip.line([g("far", .ahead(900)), g("maya", .ahead(100)), g("alex", .behind(640)), g("sam", .behind(3_000))]),
                       "maya 350 ft ahead · alex 0.4 mi behind")
        XCTAssertEqual(ConvoyStrip.line([g("alex", .together)]), "Convoy together")
        XCTAssertNil(ConvoyStrip.line([g("sam", .away(3_000))]))
    }
}
