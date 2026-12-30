import Foundation

/// The private part of a drive: each hard brake, launch and corner, what cost
/// smoothness, and possible missed stops. Kept on the phone, never sent.
struct DriveDetail: Codable, Equatable {
    enum Kind: String, Codable, CaseIterable { case brake, launch, corner, stopSign }

    struct Event: Codable, Equatable, Identifiable {
        var id = UUID()
        var kind: Kind
        /// Seconds since the drive started.
        var t: Double
        var lat, lng: Double
        /// g-force, or for a stop sign the slowest speed in mph.
        var value: Double
        /// Stop signs only: the direction the sign applies to.
        var heading: Double?
        var stopSign: StopSign? { heading.map { StopSign(lat: lat, lng: lng, heading: $0) } }
    }

    /// A traffic light gone through, and seconds spent waiting at it (0: didn't stop).
    struct Light: Codable, Equatable { var t: Double; var lat, lng: Double; var wait: Double }

    /// Past these counts as hard (g). Braking uses the same limit as runs in The Twisties.
    static let limits: [Kind: Double] = [.brake: BrakeMeter.hard, .launch: 0.30, .corner: 0.40]

    var events: [Event] = []
    /// The strongest of each, over the limit or not.
    var peakBrake = 0.0, peakLaunch = 0.0, peakCorner = 0.0
    /// Smoothness points lost to each.
    var lostBrake = 0.0, lostLaunch = 0.0, lostCorner = 0.0
    /// Known stop signs GPS could judge, missed or not.
    var stopSigns = 0
    var lights: [Light] = []
    var lightsStopped: Int { lights.filter { $0.wait > 0 }.count }
    var lightWait: Double { lights.reduce(0) { $0 + $1.wait } }

    func count(_ k: Kind) -> Int { events.filter { $0.kind == k }.count }

    /// What cost the most smoothness, and its share of everything lost.
    var worst: (kind: Kind, share: Double)? {
        let all: [(Kind, Double)] = [(.brake, lostBrake), (.launch, lostLaunch), (.corner, lostCorner)]
        let sum = all.reduce(0) { $0 + $1.1 }
        guard sum > 1, let top = all.max(by: { $0.1 < $1.1 }) else { return nil }
        return (top.0, top.1 / sum)
    }

    /// Adds a later part of the same drive that began `offset` seconds in.
    mutating func append(_ d: DriveDetail, offset: Double) {
        events += d.events.map { var e = $0; e.t += offset; return e }
        peakBrake = max(peakBrake, d.peakBrake); peakLaunch = max(peakLaunch, d.peakLaunch); peakCorner = max(peakCorner, d.peakCorner)
        lostBrake += d.lostBrake; lostLaunch += d.lostLaunch; lostCorner += d.lostCorner
        stopSigns += d.stopSigns
        lights += d.lights.map { var l = $0; l.t += offset; return l }
    }

    static func merged(_ a: DriveDetail?, _ b: DriveDetail?, offset: Double) -> DriveDetail? {
        guard let b else { return a }
        var out = a ?? DriveDetail()
        out.append(b, offset: offset)
        return out
    }
}

/// Speed through a drive, from the saved path.
enum SpeedTrace {
    struct Point: Equatable, Identifiable { var t: Double; var mph: Double; var id: Double { t } }

    static func points(_ trip: TripRecord, limit: Int = 200) -> [Point] {
        var out: [Point] = []
        for (a, b) in zip(trip.path, trip.path.dropFirst()) where a.count > 2 && b.count > 2 {
            let dt = b[2] - a[2]
            guard dt > 0 else { continue }
            let mph = min(TripRecorder.metres(a[0], a[1], b[0], b[1]) / dt * 2.236936, max(trip.maxSpeedMph, 1))
            // A long wait inside one step: show it as a wait, not a dot.
            if dt > 10 { out.append(.init(t: a[2] + 1, mph: mph)); out.append(.init(t: b[2] - 1, mph: mph)) }
            else { out.append(.init(t: (a[2] + b[2]) / 2, mph: mph)) }
        }
        guard out.count > limit else { return out }
        let step = Double(out.count) / Double(limit)
        return (0..<limit).map { i in
            let part = out[Int(Double(i) * step)..<min(out.count, max(Int(Double(i) * step) + 1, Int(Double(i + 1) * step)))]
            return Point(t: part.first!.t, mph: part.reduce(0) { $0 + $1.mph } / Double(part.count))
        }
    }
}

/// Your own driving over a week, month, year or for good. Worked out on the phone.
struct DrivingSummary: Equatable {
    var drives = 0, miles = 0.0, seconds = 0.0
    var movingSeconds = 0.0, stoppedSeconds = 0.0
    var topMph = 0.0
    var averageMph: Double?
    var smooth: Double?
    /// Drives with the detailed numbers (recorded since they were added).
    var detailed = 0, detailedMiles = 0.0
    var detail = DriveDetail()
    var overLimit = 0, cameras = 0

    init(_ trips: [TripRecord]) {
        let road = trips.filter { $0.kind == .car || $0.kind == .motorcycle }
        var inputs = 0.0, sum = 0.0, movingMiles = 0.0
        for t in road {
            drives += 1; miles += t.miles; seconds += t.duration
            if let m = t.movingSeconds { movingSeconds += m; movingMiles += t.miles }
            stoppedSeconds += t.stoppedSeconds ?? 0
            topMph = max(topMph, t.maxSpeedMph)
            overLimit += t.overLimitAlerts; cameras += t.cameraPasses
            if let s = t.smooth { let n = Double(t.smoothInputs ?? 1); inputs += n; sum += s * n }
            if let d = t.detail { detailed += 1; detailedMiles += t.miles; detail.append(d, offset: 0) }
        }
        if movingSeconds > 30 { averageMph = movingMiles / (movingSeconds / 3600) }
        if inputs > 0 { smooth = sum / inputs }
    }

    struct Week: Equatable, Identifiable { var start: Date; var smooth: Double; var id: Date { start } }

    /// Average smoothness for each of the last `count` weeks that has any.
    static func trend(_ trips: [TripRecord], weeks count: Int = 10, now: Date = .now, calendar: Calendar = .current) -> [Week] {
        guard let this = calendar.dateInterval(of: .weekOfYear, for: now) else { return [] }
        return (0..<count).reversed().compactMap { i in
            guard let s = calendar.date(byAdding: .weekOfYear, value: -i, to: this.start),
                  let e = calendar.date(byAdding: .weekOfYear, value: 1, to: s) else { return nil }
            return DrivingSummary(trips.filter { $0.start >= s && $0.start < e }).smooth.map { Week(start: s, smooth: $0) }
        }
    }

    /// Plain words for the trend: the latest week against the average of the ones before.
    static func trendText(_ w: [Week]) -> String? {
        guard w.count >= 2, let last = w.last else { return nil }
        let before = w.dropLast().reduce(0) { $0 + $1.smooth } / Double(w.count - 1)
        let d = last.smooth - before
        if abs(d) < 1 { return "About as smooth as your earlier weeks." }
        return String(format: "%.0f point%@ %@ than your earlier weeks.", abs(d), abs(d).rounded() == 1 ? "" : "s", d > 0 ? "smoother" : "rougher")
    }
}
