import Foundation

/// Joins a drive to the one just before it when they're really one drive
/// split by a long stop (a jam, a closure, a gas stop without getting far):
/// the new one starts within a few minutes and a few hundred feet of where
/// the last one ended, in the same vehicle.
enum TripStitch {
    static let maxGap: TimeInterval = 6 * 60
    static let maxMetres = 400.0

    static func merge(_ prev: TripRecord, _ next: TripRecord) -> TripRecord? {
        let gap = next.start.timeIntervalSince(prev.end)
        guard gap >= 0, gap <= maxGap, prev.kind == next.kind, prev.vehicleID == next.vehicleID,
              TripRecorder.metres(prev.endLat, prev.endLng, next.startLat, next.startLng) <= maxMetres else { return nil }
        var out = prev
        let offset = next.start.timeIntervalSince(prev.start)
        out.path = prev.path + next.path.map { p in p.count > 2 ? [p[0], p[1], p[2] + offset] : p }
        out.end = next.end
        out.miles = prev.miles + next.miles
        out.endLat = next.endLat; out.endLng = next.endLng
        out.endAddress = next.endAddress
        out.maxSpeedMph = max(prev.maxSpeedMph, next.maxSpeedMph)
        out.cameraPasses += next.cameraPasses
        out.overLimitAlerts += next.overLimitAlerts
        if prev.movingSeconds != nil || next.movingSeconds != nil {
            out.movingSeconds = (prev.movingSeconds ?? 0) + (next.movingSeconds ?? 0)
            out.stoppedSeconds = (prev.stoppedSeconds ?? 0) + (next.stoppedSeconds ?? 0) + gap
        }
        out.repairedGaps = nil
        if let a = prev.smooth, let b = next.smooth {
            let n = Double(prev.smoothInputs ?? 1), m = Double(next.smoothInputs ?? 1)
            out.smooth = (a * n + b * m) / max(1, n + m)
        } else {
            out.smooth = prev.smooth ?? next.smooth
        }
        if out.smooth != nil {
            out.smoothInputs = (prev.smoothInputs ?? 0) + (next.smoothInputs ?? 0)
            out.turns = (prev.turns ?? 0) + (next.turns ?? 0)
        }
        out.weather = nil                      // looked up again for the whole drive
        out.detail = DriveDetail.merged(prev.detail, next.detail, offset: offset)
        out.isBusiness = prev.isBusiness || next.isBusiness
        out.updatedAt = Date()
        return out
    }
}
