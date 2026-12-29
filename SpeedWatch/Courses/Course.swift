import CoreLocation
import Foundation
import MapKit
import Observation
import SwiftUI

/// One pin of a custom drive. The name stays on the phone.
struct CoursePin: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var lat: Double
    var lng: Double
    var coordinate: CLLocationCoordinate2D { .init(latitude: lat, longitude: lng) }
}

/// A drive someone made by dropping two or more pins. The road between the
/// pins comes from Apple Maps and is kept with it.
struct Course: SyncedRecord, Hashable {
    var id = UUID()
    var name: String
    var pins: [CoursePin]
    /// [[lat, lng]] along the road, simplified to within about 10 feet.
    var line: [[Double]]
    var miles: Double
    var corners: Int
    var expectedSeconds: Double
    /// Set while it's published.
    var serverID: UUID?
    var createdAt = Date()
    var updatedAt = Date()
    var syncState: SyncState = .localOnly

    var coordinates: [CLLocationCoordinate2D] { line.map { .init(latitude: $0[0], longitude: $0[1]) } }
}

/// Your saved drives. On the phone until you publish one.
@MainActor
@Observable
final class CourseStore: RecordStore {
    static let shared = CourseStore()
    private(set) var records: [Course]
    @ObservationIgnored private let file: LocalRecordFile<Course>

    init(filename: String? = "courses.json") {
        file = LocalRecordFile(filename: filename)
        records = file.load()
    }

    func upsert(_ r: Course) { records = LocalRecordFile.upserting(r, into: records); file.save(records) }
    func delete(id: UUID) { records.removeAll { $0.id == id }; file.save(records) }
    func course(_ id: UUID) -> Course? { records.first { $0.id == id } }

    func setServerID(_ server: UUID?, for id: UUID) {
        guard let i = records.firstIndex(where: { $0.id == id }), records[i].serverID != server else { return }
        records[i].serverID = server
        file.save(records)
    }

    /// Matches saved drives with what's really published (a lost answer, or
    /// one that was taken down).
    func match(published: [PublishedCourse]) {
        for r in records { setServerID(published.first { $0.localID == r.id }?.id, for: r.id) }
    }
}

// MARK: - Pure geometry and rules (tested)

enum CourseMath {
    static let metresPerMile = 1609.344
    static let maxPins = 12
    /// Free accounts: this many saved drives at a time, and as many published ever.
    static let freeDrives = 3
    static let publishMiles = 1.0...150.0
    static let publishCorners = 3
    /// A pin this close to where drives keep starting or ending may be a home.
    static let homeRadiusM = 400.0
    static let homeVisits = 3

    static func length(_ line: [[Double]]) -> Double {
        zip(line, line.dropFirst()).reduce(0) { $0 + RouteProgress.metres($1.0, $1.1) }
    }

    /// Evenly spaced points along a line, about `spacing` metres apart, both ends included.
    static func checkpoints(_ line: [[Double]], spacing: Double) -> [[Double]] {
        guard line.count > 1 else { return line }
        let p = RouteProgress(points: line, maneuvers: [])
        let n = max(1, Int((p.total / spacing).rounded()))
        return (0...n).map { p.coordinate(atAlong: p.total * Double($0) / Double(n)) }
    }

    /// Share of `points` within `reach` metres of a line, 0 to 1.
    static func share(of points: [[Double]], near line: [[Double]], reach: Double = 60) -> Double {
        guard !points.isEmpty, line.count > 1 else { return 0 }
        let hits = points.filter { p in
            let f = RouteProgress.Fix(lat: p[0], lng: p[1])
            return zip(line, line.dropFirst()).contains { RouteProgress.distanceToSegment(f, $0, $1).0 <= reach }
        }
        return Double(hits.count) / Double(points.count)
    }

    /// Pins (as positions, 0 = first) near a place where drives often start or end.
    static func pinsNearHome(_ pins: [CoursePin], trips: [TripRecord]) -> [Int] {
        pins.indices.filter { i in
            var n = 0
            for t in trips {
                if TripRecorder.metres(pins[i].lat, pins[i].lng, t.startLat, t.startLng) <= homeRadiusM { n += 1 }
                if TripRecorder.metres(pins[i].lat, pins[i].lng, t.endLat, t.endLng) <= homeRadiusM { n += 1 }
                if n >= homeVisits { return true }
            }
            return false
        }
    }

    static func pinTitle(_ i: Int, of n: Int) -> String {
        i == 0 ? "Start" : i == n - 1 ? "Finish" : "Pin \(i + 1)"
    }

    enum PublishProblem: Equatable {
        case tooShort, tooLong, tooSimple
        var text: String {
            switch self {
            case .tooShort: "A published drive needs to be at least 1 mile."
            case .tooLong: "A published drive can be up to 150 miles."
            case .tooSimple: "A published drive needs at least 3 corners, or there's nothing to score."
            }
        }
    }

    static func publishProblem(_ c: Course) -> PublishProblem? {
        if c.miles < publishMiles.lowerBound { return .tooShort }
        if c.miles > publishMiles.upperBound { return .tooLong }
        return c.corners < publishCorners ? .tooSimple : nil
    }
}

// MARK: - Routing between pins

@MainActor
enum CourseRouter {
    /// Apple's routes from one pin to the next, fastest first. Retries, because
    /// Apple refuses bursts of requests.
    static func routes(from a: CLLocationCoordinate2D, to b: CLLocationCoordinate2D) async -> [MKRoute] {
        let req = MKDirections.Request()
        req.source = MKMapItem(placemark: MKPlacemark(coordinate: a))
        req.destination = MKMapItem(placemark: MKPlacemark(coordinate: b))
        req.transportType = .automobile
        req.requestsAlternateRoutes = true
        for attempt in 0..<3 {
            if let r = try? await MKDirections(request: req).calculate().routes, !r.isEmpty { return r }
            if Task.isCancelled { return [] }
            try? await Task.sleep(for: .seconds(1.5 * Double(attempt + 1)))
        }
        return []
    }

    static func points(_ r: MKRoute) -> [[Double]] {
        NavigationModel.coordinates(r.polyline).map { [$0.latitude, $0.longitude] }
    }

    struct Plan {
        var legs: [NavigationModel.CourseLeg]
        /// How much of the drive's own road these legs cover, 0 to 1. Low when
        /// Apple is routing around a closure.
        var covered: Double
    }

    /// Every leg of a drive, picking the alternative that follows its road.
    /// Starts with a leg to the first pin when you aren't there. nil when a leg
    /// has no route.
    static func plan(_ c: Course, from here: CLLocationCoordinate2D?) async -> Plan? {
        var legs: [NavigationModel.CourseLeg] = []
        guard let first = c.pins.first, c.pins.count > 1 else { return nil }
        if let here, TripMath.metres(here, first.coordinate) > 150 {
            guard let r = await routes(from: here, to: first.coordinate).first else { return nil }
            legs.append(.init(route: r, name: "the start of \(c.name)", coordinate: first.coordinate))
        }
        var driven: [[Double]] = []
        for i in 1..<c.pins.count {
            let options = await routes(from: c.pins[i - 1].coordinate, to: c.pins[i].coordinate)
            let scored = options.map { r in
                (r, CourseMath.share(of: CourseMath.checkpoints(points(r), spacing: 200), near: c.line))
            }
            guard let best = scored.max(by: { $0.1 < $1.1 })?.0 else { return nil }
            driven += points(best)
            let last = i == c.pins.count - 1
            legs.append(.init(route: best, name: last ? "the finish of \(c.name)" : "pin \(i + 1)", coordinate: c.pins[i].coordinate))
        }
        return Plan(legs: legs, covered: CourseMath.share(of: CourseMath.checkpoints(c.line, spacing: 200), near: driven))
    }
}

/// The drive being made: pins in order and the road between each pair.
@MainActor
@Observable
final class CourseBuilder {
    struct Leg: Equatable {
        var points: [[Double]]
        var metres: Double
        var seconds: Double
    }

    private(set) var pins: [CoursePin] = []
    private(set) var isRouting = false
    private(set) var problem: String?
    private var legs: [String: Leg] = [:]       // by pair of pins, so only new pairs ask Apple
    @ObservationIgnored private let geocoder = CLGeocoder()

    private static func key(_ a: CoursePin, _ b: CoursePin) -> String { "\(a.lat),\(a.lng)>\(b.lat),\(b.lng)" }

    var pairs: [(CoursePin, CoursePin)] { Array(zip(pins, pins.dropFirst())) }
    var routed: [Leg] { pairs.compactMap { legs[Self.key($0.0, $0.1)] } }
    var isComplete: Bool { pins.count >= 2 && routed.count == pairs.count }
    var miles: Double { routed.reduce(0) { $0 + $1.metres } / CourseMath.metresPerMile }
    var seconds: Double { routed.reduce(0) { $0 + $1.seconds } }
    var isLoop: Bool {
        guard pins.count > 2, let a = pins.first, let b = pins.last else { return false }
        return TripRecorder.metres(a.lat, a.lng, b.lat, b.lng) < 30
    }

    /// False when it's on top of the last pin, or there are too many.
    @discardableResult
    func add(_ c: CLLocationCoordinate2D, name: String? = nil) -> Bool {
        guard pins.count < CourseMath.maxPins else { problem = "A drive can have up to \(CourseMath.maxPins) pins."; return false }
        if let l = pins.last, TripRecorder.metres(l.lat, l.lng, c.latitude, c.longitude) < 30 { return false }
        let p = CoursePin(name: name ?? "Dropped pin", lat: c.latitude, lng: c.longitude)
        pins.append(p)
        if name == nil { Task { await fillName(p.id) } }
        return true
    }

    func closeLoop() {
        guard !isLoop, pins.count >= 2, let a = pins.first else { return }
        add(a.coordinate, name: a.name)
    }

    func removeLast() { _ = pins.popLast(); problem = nil }
    func remove(at i: IndexSet) { pins = pins.enumerated().filter { !i.contains($0.offset) }.map(\.element); problem = nil }
    func move(from: IndexSet, to: Int) { pins.move(fromOffsets: from, toOffset: to) }

    func route() async {
        problem = nil
        let missing = pairs.filter { legs[Self.key($0.0, $0.1)] == nil }
        guard !missing.isEmpty else { isRouting = false; return }
        isRouting = true
        for (a, b) in missing {
            let r = await CourseRouter.routes(from: a.coordinate, to: b.coordinate).first
            if Task.isCancelled { return }          // the pins changed; the next call goes on
            if let r {
                legs[Self.key(a, b)] = Leg(points: CourseRouter.points(r), metres: r.distance, seconds: r.expectedTravelTime)
            } else {
                problem = "Couldn't find a road between two of your pins. Move one closer to a road, or check your connection."
            }
        }
        isRouting = false
    }

    func course(named name: String) -> Course? {
        guard isComplete else { return nil }
        let all = routed.flatMap(\.points).map { CLLocationCoordinate2D(latitude: $0[0], longitude: $0[1]) }
        var tolerance = 3.0
        var line = LineSimplifier.simplify(all, toleranceM: tolerance)
        while line.count > 3500 { tolerance *= 2; line = LineSimplifier.simplify(all, toleranceM: tolerance) }
        return Course(name: name, pins: pins,
                      line: line.map { [($0.latitude * 1e5).rounded() / 1e5, ($0.longitude * 1e5).rounded() / 1e5] },
                      miles: miles, corners: CornerFinder.corners(in: all).count, expectedSeconds: seconds)
    }

    private func fillName(_ id: UUID) async {
        guard let p = pins.first(where: { $0.id == id }) else { return }
        let place = try? await geocoder.reverseGeocodeLocation(CLLocation(latitude: p.lat, longitude: p.lng)).first
        let name = [place?.thoroughfare ?? place?.name, place?.locality].compactMap { $0 }.joined(separator: ", ")
        guard !name.isEmpty, let i = pins.firstIndex(where: { $0.id == id }) else { return }
        pins[i].name = name
    }
}
