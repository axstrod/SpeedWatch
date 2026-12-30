import Foundation

/// Traffic lights: OpenStreetMap for the whole US, plus San José's own list.
/// Kept as two separate files. Positions only; nobody publishes what color a
/// light was, so running a red can't be detected.
struct SignalMap {
    static let shared = SignalMap([.bundled("signals.us"), .bundled("signals.sanjose")])
    private let maps: [StopSignMap]

    init(_ maps: [StopSignMap]) { self.maps = maps }

    /// Lights in a box, one per intersection. nil when there are more than `limit`.
    func lights(lat: ClosedRange<Double>, lng: ClosedRange<Double>, limit: Int = .max) -> [StopSign]? {
        var out: [StopSign] = []
        for m in maps {
            guard let some = m.signs(lat: lat, lng: lng, limit: limit) else { return nil }
            for s in some where !out.contains(where: { TripRecorder.metres($0.lat, $0.lng, s.lat, s.lng) < LightWatcher.sameLight }) {
                out.append(s)
            }
        }
        return out
    }

    func near(lat: Double, lng: Double, metres: Double) -> [StopSign] {
        maps.flatMap { $0.near(lat: lat, lng: lng, metres: metres) }
            .filter { TripRecorder.metres($0.lat, $0.lng, lat, lng) <= metres }
    }
}

/// Counts lights gone through, which ones the car waited at, and for how long.
struct LightWatcher {
    struct Pass: Equatable { var lat, lng: Double; var wait: Double; var time: Date }

    static let reach = 30.0                 // metres from the middle of the intersection
    static let sameLight = 60.0
    static let queue = 150.0                // waiting this far back is waiting for the light
    static let minWait = 3.0                // seconds
    static let freewayMph = 60.0            // a light on a bridge over or under the freeway

    private let map: SignalMap
    private var last: (lat: Double, lng: Double, time: Date)?
    private var travelled = 0.0
    private var waits: [(at: Double, seconds: Double)] = []
    /// The light being passed: closest so far.
    private var current: (light: StopSign, distance: Double, at: Double, time: Date, mph: Double)?
    private var counted: (lat: Double, lng: Double)?

    init(map: SignalMap) { self.map = map }

    mutating func add(lat: Double, lng: Double, mps: Double, at time: Date, accuracy: Double) -> Pass? {
        guard accuracy >= 0, accuracy <= StopWatcher.maxAccuracy else { return nil }
        defer { last = (lat, lng, time) }
        if let l = last {
            let dt = time.timeIntervalSince(l.time)
            guard dt > 0 else { return nil }
            if dt > 60 { waits = []; current = nil }          // lost GPS: don't guess
            else if mps >= 0, mps < TripRecorder.movingMps { waits.append((travelled, dt)) }
            else { travelled += TripRecorder.metres(l.lat, l.lng, lat, lng) }
            waits.removeAll { travelled - $0.at > Self.queue + 100 }
        }
        if let c = counted, TripRecorder.metres(c.lat, c.lng, lat, lng) > 2 * Self.sameLight { counted = nil }

        let close = map.near(lat: lat, lng: lng, metres: Self.reach)
            .map { ($0, TripRecorder.metres($0.lat, $0.lng, lat, lng)) }
            .filter { l in counted.map { TripRecorder.metres($0.lat, $0.lng, l.0.lat, l.0.lng) > Self.sameLight } ?? true }
            .min { $0.1 < $1.1 }
        if let close, current.map({ close.1 < $0.distance }) ?? true {
            current = (close.0, close.1, travelled, time, mps * 2.236936)
            return nil
        }
        // Moving away again: it's behind the car now.
        guard let c = current, travelled - c.at > 15 || close == nil, travelled > c.at else { return nil }
        current = nil
        counted = (c.light.lat, c.light.lng)
        guard c.mph <= Self.freewayMph else { return nil }
        let wait = waits.filter { $0.at <= c.at + 1 && c.at - $0.at <= Self.queue }.reduce(0) { $0 + $1.seconds }
        waits = []
        return Pass(lat: c.light.lat, lng: c.light.lng, wait: wait >= Self.minWait ? wait : 0, time: c.time)
    }
}
