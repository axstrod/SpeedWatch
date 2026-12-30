import Foundation

/// One approach to a stop sign: where it stands and which way you drive toward it.
struct StopSign: Hashable, Identifiable {
    var lat, lng: Double
    /// Direction of travel it applies to, degrees clockwise from north.
    var heading: Double
    /// Stable name for "No sign here" (about 1 m and 1.4 degrees).
    var id: String { "\(Int((lat * 1e5).rounded())),\(Int((lng * 1e5).rounded())),\(Int(heading.rounded()))" }
}

/// Stop signs from OpenStreetMap and the City of San José, built into the app (tools/stops),
/// so looking one up never sends your position anywhere.
///
/// The map is missing many signs. Nothing here may claim that a driver
/// stopped at every sign, only that a known one looks missed.
final class StopSignMap: @unchecked Sendable {
    static let shared = StopSignMap.bundled("stops.us", more: .bundled("stops.sanjose"))

    static func bundled(_ name: String, more: StopSignMap? = nil) -> StopSignMap {
        StopSignMap(data: Bundle.main.url(forResource: name, withExtension: "bin")
            .flatMap { try? Data(contentsOf: $0, options: .mappedIfSafe) } ?? Data(), more: more)
    }

    let count: Int
    private let data: Data
    /// A second list, already without the signs this one has.
    private let more: StopSignMap?
    private let removedKey = "stopSignsNotThere"
    private let defaults: UserDefaults

    /// File: count, then latitudes (sorted) and longitudes in 1e-5 degrees as
    /// little-endian Int32, then headings as one byte per sign (256 = a full turn).
    init(data: Data, more: StopSignMap? = nil, defaults: UserDefaults = .standard) {
        self.data = data
        self.more = more
        self.defaults = defaults
        let n = data.count >= 4 ? Int(data.withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }) : 0
        count = n > 0 && data.count == 4 + n * 9 ? n : 0
    }

    convenience init(_ signs: [StopSign], defaults: UserDefaults = .standard) {
        self.init(data: Self.pack(signs), defaults: defaults)
    }

    static func pack(_ signs: [StopSign]) -> Data {
        let s = signs.sorted { $0.lat < $1.lat }
        var d = Data()
        func put(_ v: Int32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
        put(Int32(s.count))
        s.forEach { put(Int32(($0.lat * 1e5).rounded())) }
        s.forEach { put(Int32(($0.lng * 1e5).rounded())) }
        s.forEach { d.append(UInt8(Int(($0.heading / 360 * 256).rounded()) & 255)) }
        return d
    }

    /// Signs inside a box, leaving out ones the driver said aren't there. nil when there are more than `limit`.
    func signs(lat: ClosedRange<Double>, lng: ClosedRange<Double>, limit: Int = .max) -> [StopSign]? {
        guard count > 0 else { return more?.signs(lat: lat, lng: lng, limit: limit) ?? [] }
        let removed = Set(defaults.stringArray(forKey: removedKey) ?? [])
        let own = data.withUnsafeBytes { raw -> [StopSign]? in
            func int(_ i: Int) -> Int { Int(Int32(littleEndian: raw.loadUnaligned(fromByteOffset: 4 + i * 4, as: Int32.self))) }
            let from = Int((lat.lowerBound * 1e5).rounded(.down)), to = Int((lat.upperBound * 1e5).rounded(.up))
            let west = Int((lng.lowerBound * 1e5).rounded(.down)), east = Int((lng.upperBound * 1e5).rounded(.up))
            var lo = 0, hi = count
            while lo < hi { let m = (lo + hi) / 2; if int(m) < from { lo = m + 1 } else { hi = m } }
            var out: [StopSign] = []
            while lo < count {
                let a = int(lo)
                if a > to { break }
                let b = int(count + lo)
                if b >= west, b <= east {
                    let s = StopSign(lat: Double(a) / 1e5, lng: Double(b) / 1e5,
                                     heading: Double(raw[4 + count * 8 + lo]) / 256 * 360)
                    if removed.isEmpty || !removed.contains(s.id) {
                        if out.count == limit { return nil }
                        out.append(s)
                    }
                }
                lo += 1
            }
            return out
        }
        guard let own, let more else { return own }
        guard let extra = more.signs(lat: lat, lng: lng, limit: limit), own.count + extra.count <= limit else { return nil }
        return own + extra
    }

    /// Signs within about `metres` of a point.
    func near(lat: Double, lng: Double, metres: Double = 60) -> [StopSign] {
        let dLat = metres / 111_195, dLng = dLat / max(0.2, cos(lat * .pi / 180))
        return signs(lat: (lat - dLat)...(lat + dLat), lng: (lng - dLng)...(lng + dLng)) ?? []
    }

    /// The driver says there's no sign: never count it again on this phone.
    func markNotThere(_ s: StopSign) {
        var all = defaults.stringArray(forKey: removedKey) ?? []
        if !all.contains(s.id) { all.append(s.id); defaults.set(all, forKey: removedKey) }
    }
}

/// Watches a drive go past known stop signs. It only calls a stop missed when
/// GPS was good the whole way and never showed under 10 mph, well above what
/// phone GPS could blur a real stop into, so a slow roll is not counted.
struct StopWatcher {
    struct Pass: Equatable {
        var sign: StopSign
        var slowestMph: Double
        var missed: Bool
        var time: Date
    }

    static let missedMph = 10.0
    static let before = 45.0, after = 15.0      // metres of road that count as "at the sign"
    static let maxAside = 12.0, maxAngle = 35.0
    static let maxAccuracy = 15.0, maxSpeedAccuracy = 2.0, maxGap = 2.5
    /// Faster than this past a "sign" almost always means a road beside it.
    static let otherRoadMph = 45.0

    private struct Approach {
        var sign: StopSign
        var slowest: Double
        var good: Bool
        var fixesBefore = 1
        var along, aside: Double
        var crossed: Date?
        var crossMph = 0.0
    }

    private let map: StopSignMap
    private let lights: SignalMap?
    private var open: [String: Approach] = [:]
    private var lastTime: Date?

    /// Signs right at a working traffic light are skipped: the light decides there.
    init(map: StopSignMap, lights: SignalMap? = nil) { self.map = map; self.lights = lights }

    /// Returns the signs this reading finished passing.
    mutating func add(lat: Double, lng: Double, mps: Double, course: Double, at time: Date,
                      accuracy: Double, speedAccuracy: Double) -> [Pass] {
        let gap = lastTime.map { time.timeIntervalSince($0) } ?? 0
        guard gap >= 0 else { return [] }
        lastTime = time
        let good = mps >= 0 && accuracy >= 0 && accuracy <= Self.maxAccuracy
            && speedAccuracy >= 0 && speedAccuracy <= Self.maxSpeedAccuracy
        let mph = mps * 2.236936
        var done: [Pass] = []

        for (id, old) in open {
            var a = old
            let (along, aside) = Self.place(lat, lng, a.sign)
            if gap > Self.maxGap { a.good = false }
            if a.crossed == nil, along >= 0 {
                // How far to the side it was when it drew level with the sign.
                let t = along - a.along > 0.1 ? -a.along / (along - a.along) : 1
                guard abs(a.aside + (aside - a.aside) * t) <= Self.maxAside else { open[id] = nil; continue }
                a.crossed = time
                a.crossMph = mph
            }
            let gone = hypot(along, aside)
            if a.crossed != nil, along > Self.after || gone > Self.after + 5 {
                open[id] = nil
                guard a.good, good, a.fixesBefore >= 2, a.crossMph <= Self.otherRoadMph else { continue }
                done.append(Pass(sign: a.sign, slowestMph: a.slowest, missed: a.slowest >= Self.missedMph, time: a.crossed ?? time))
                continue
            }
            // Turned off or parked before the sign.
            if a.crossed == nil, gone > Self.before + 20 || abs(aside) > 25 { open[id] = nil; continue }
            if !good { a.good = false } else { a.slowest = min(a.slowest, mph) }
            if a.crossed == nil { a.fixesBefore += 1 }
            a.along = along; a.aside = aside
            open[id] = a
        }

        if good, course >= 0, mps >= 1 {
            for s in map.near(lat: lat, lng: lng) where open[s.id] == nil {
                let (along, aside) = Self.place(lat, lng, s)
                guard along < 0, along >= -Self.before, abs(aside) <= Self.maxAside,
                      Self.angle(course, s.heading) <= Self.maxAngle,
                      lights?.near(lat: s.lat, lng: s.lng, metres: 30).isEmpty ?? true else { continue }
                open[s.id] = Approach(sign: s, slowest: mph, good: true, along: along, aside: aside)
            }
        }
        // The same sign mapped twice counts once.
        var out: [Pass] = []
        for p in done.sorted(by: { $0.sign.id < $1.sign.id })
            where !out.contains(where: { Self.angle($0.sign.heading, p.sign.heading) <= Self.maxAngle }) { out.append(p) }
        return out
    }

    /// Metres past the sign along its road (negative: still ahead), and metres to the right of it.
    static func place(_ lat: Double, _ lng: Double, _ s: StopSign) -> (along: Double, aside: Double) {
        let x = (lng - s.lng) * 111_195 * cos(s.lat * .pi / 180), y = (lat - s.lat) * 111_195
        let h = s.heading * .pi / 180
        return (x * sin(h) + y * cos(h), x * cos(h) - y * sin(h))
    }

    static func angle(_ a: Double, _ b: Double) -> Double {
        let d = abs(a - b).truncatingRemainder(dividingBy: 360)
        return min(d, 360 - d)
    }
}
