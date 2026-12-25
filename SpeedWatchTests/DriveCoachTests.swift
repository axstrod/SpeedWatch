import CoreLocation
import XCTest
@testable import SpeedWatch

/// The cornering coach on ordinary drives: any winding road, no route needed.
@MainActor
final class DriveCoachTests: XCTestCase {
    /// Drives a list of (metres, heading change in degrees) pieces at one fix
    /// every 12 m. `speed` gets the distance to the nearest corner's middle.
    private func drive(_ pieces: [(Double, Double)], speed: (Double) -> Double) -> [BackroadFinder.Fix] {
        var middles: [Double] = [], at = 0.0
        for (len, turn) in pieces { if turn != 0 { middles.append(at + len / 2) }; at += len }
        var out: [BackroadFinder.Fix] = []
        var lat = 37.2, lng = -121.9, heading = 0.0, along = 0.0, t = 0.0
        for (len, turn) in pieces {
            let n = Int(len / 12)
            for _ in 0..<n {
                heading += turn / Double(n)
                lat += 12 * cos(heading * .pi / 180) / 111_195
                lng += 12 * sin(heading * .pi / 180) / (111_195 * cos(lat * .pi / 180))
                along += 12
                let v = speed(middles.map { along - $0 }.min { abs($0) < abs($1) } ?? 1000)
                t += 12 / max(v, 0.5)
                let course = heading.truncatingRemainder(dividingBy: 360)
                out.append(.init(lat: lat, lng: lng, speed: v, course: course < 0 ? course + 360 : course, time: t))
            }
        }
        return out
    }

    /// Left and right 60° bends with 240 m straights between them.
    private let winding: [(Double, Double)] = [(240, 0)] + (0..<8).flatMap { i in [(72.0, i % 2 == 0 ? 60.0 : -60.0), (240.0, 0.0)] }

    /// Slows before the bend, holds to the apex, then accelerates.
    private func tidy(_ d: Double) -> Double {
        d < -50 ? min(20, 11 + (-50 - d) * 0.12) : d < 5 ? 11 : min(20, 11 + (d - 5) * 0.06)
    }

    func testFindsEveryCornerOfAnUnknownRoad() {
        let s = BackroadFinder.stretches(in: drive(winding, speed: tidy))
        XCTAssertEqual(s.count, 1)
        XCTAssertEqual(s.first?.cues.count, 8)
        XCTAssertTrue(s.first?.cues.first?.label.contains("right") ?? false)   // heading increases: right
        XCTAssertTrue(s.first?.cues.last?.label.contains("left") ?? false)
    }

    func testGradesCleanAndLateBraking() {
        let trip = UUID()
        let clean = DriveCoach.grade(drive(winding, speed: tidy), tripID: trip)
        XCTAssertEqual(clean.first?.tripID, trip)
        XCTAssertEqual(clean.first.map { CornerCoach.cleanPercent($0.notes) } ?? 0, 100)
        // Still braking through the middle of the bend.
        let late = DriveCoach.grade(drive(winding) { d in
            d < -30 ? 20 : d < 12 ? 20 - (d + 30) * 0.22 : min(20, 10.8 + (d - 12) * 0.06)
        }, tripID: trip)
        XCTAssertGreaterThan(late.first?.notes.filter { $0.verdict == .lateBrake }.count ?? 0, 6)
    }

    func testIgnoresCityBlocksAndStraights() {
        let blocks: [(Double, Double)] = (0..<14).flatMap { i in [(300.0, 0.0), (24.0, (i / 2) % 2 == 0 ? 90.0 : -90.0)] }
        XCTAssertTrue(BackroadFinder.stretches(in: drive(blocks) { abs($0) < 30 ? 4 : 13 }).isEmpty)
        // Rolling through without slowing much.
        XCTAssertTrue(BackroadFinder.stretches(in: drive(blocks) { abs($0) < 30 ? 9 : 13 }).isEmpty)
        XCTAssertTrue(BackroadFinder.stretches(in: drive([(6000, 0)]) { _ in 28 }).isEmpty)
        XCTAssertTrue(BackroadFinder.stretches(in: []).isEmpty)
    }

    func testLostGPSSplitsTheDrive() {
        var f = drive(winding + winding, speed: tidy)
        f.removeSubrange((f.count / 2 - 12)..<(f.count / 2 + 12))
        XCTAssertEqual(BackroadFinder.stretches(in: f).count, 2)
    }

    func testBadFixesAreLeftOut() {
        var c = DriveCoach()
        func fix(accuracy: Double, speed: Double) -> CLLocation {
            CLLocation(coordinate: .init(latitude: 37, longitude: -122), altitude: 0, horizontalAccuracy: accuracy,
                       verticalAccuracy: 5, course: 90, speed: speed, timestamp: Date())
        }
        c.add(fix(accuracy: 45, speed: 10)); c.add(fix(accuracy: 5, speed: -1)); c.add(fix(accuracy: 5, speed: 10))
        XCTAssertEqual(c.fixes.count, 1)
    }

    func testNamesTheAppsOwnRoadsOffline() {
        let a = (0..<20).map { CLLocationCoordinate2D(latitude: 37.2 + Double($0) * 0.001, longitude: -121.9) }
        let b = a.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: -121.95) }
        let roads = [(name: "Other Rd", line: b), (name: "Hicks Rd", line: a)]
        let near = a.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude + 0.0001) }
        XCTAssertEqual(RoadNamer.known(near, in: roads), "Hicks Rd")
        XCTAssertNil(RoadNamer.known(a.map { .init(latitude: $0.latitude, longitude: -121.92) }, in: roads))
        XCTAssertEqual(RoadNamer.joined(["Page Mill Rd", "Page Mill Rd", "Skyline Blvd"]), "Page Mill Rd → Skyline Blvd")
        XCTAssertNil(RoadNamer.joined([]))
    }

    func testStoreFollowsTheDrive() {
        let store = CoachedRoadStore(filename: nil)
        let trip = UUID(), t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let note = CornerCoachNote(index: 1, label: "left 3", lat: 37, lng: -122, verdict: .good, minMph: 25)
        store.upsert(CoachedRoad(tripID: trip, road: nil, start: t0 + 900, miles: 2, notes: [note]))
        store.upsert(CoachedRoad(tripID: trip, road: "Hicks Rd", start: t0, miles: 3, notes: [note]))
        XCTAssertEqual(store.roads(trip: trip).map(\.title), ["Hicks Rd", "Backroad"])
        XCTAssertEqual(CoachSession.all(runs: [], roads: store.records).map(\.name), ["Backroad", "Hicks Rd"])
        store.delete(trips: [UUID()])
        XCTAssertEqual(store.records.count, 2)
        store.delete(trips: [trip])
        XCTAssertTrue(store.records.isEmpty)
    }
}
