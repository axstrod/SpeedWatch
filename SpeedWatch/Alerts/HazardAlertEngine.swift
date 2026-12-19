import CoreLocation
import Foundation

/// Spoken heads-up for live driver reports (police, cyclists, crashes...)
/// on approach. Pure: the trip feeds it fixes and the current report list.
enum HazardAlertEngine {
    /// Warn about 0.4 mi out; re-arm once well past.
    static let warnM = 650.0
    static let rearmM = 1200.0
    /// Kinds worth a spoken warning while driving.
    static let spoken: Set<HazardKind> = [.police, .cyclists, .crash, .closed, .animal, .debris]

    struct State {
        var warned: Set<UUID> = []
        var lastDistance: [UUID: Double] = [:]
    }

    static func evaluate(lat: Double, lng: Double, course: Double, hazards: [RoadHazard],
                         state: inout State) -> (RoadHazard, Double)? {
        var result: (RoadHazard, Double)?
        for h in hazards where spoken.contains(h.type) && abs(h.lat - lat) < 0.015 && abs(h.lng - lng) < 0.015 {
            let d = ExtraAlertEngine.metres(lat, lng, h.lat, h.lng)
            let prev = state.lastDistance[h.id]
            state.lastDistance[h.id] = d
            if d > rearmM { state.warned.remove(h.id); continue }
            guard d <= warnM, !state.warned.contains(h.id) else { continue }
            guard let p = prev, d < p - 1 else { continue }            // approaching only
            if course >= 0 {                                            // roughly in front of us
                let b = bearing(lat, lng, h.lat, h.lng)
                guard RoadVerdict.angleDiff(b, course) <= 60 else { continue }
            }
            state.warned.insert(h.id)
            if result == nil || d < result!.1 { result = (h, d) }
        }
        return result
    }

    static func text(for h: RoadHazard, distance d: Double) -> String {
        let dist = Units.distance(d)
        switch h.type {
        case .police: return "Police reported ahead, \(dist)"
        case .cyclists: return "Cyclists ahead, \(dist). Give them room"
        case .crash: return "Crash reported ahead, \(dist)"
        case .closed: return "Road reported closed ahead"
        case .animal: return "Animal on the road ahead, \(dist)"
        case .debris: return "Debris reported ahead, \(dist)"
        default: return "\(h.type.title) reported ahead"
        }
    }

    static func bearing(_ lat1: Double, _ lng1: Double, _ lat2: Double, _ lng2: Double) -> Double {
        let p1 = lat1 * .pi / 180, p2 = lat2 * .pi / 180, dl = (lng2 - lng1) * .pi / 180
        let y = sin(dl) * cos(p2)
        let x = cos(p1) * sin(p2) - sin(p1) * cos(p2) * cos(dl)
        return (atan2(y, x) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
    }
}
