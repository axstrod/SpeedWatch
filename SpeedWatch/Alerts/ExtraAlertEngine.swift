import Foundation

/// Red-light camera and school-zone alerts. Pure: no CoreLocation.
enum ExtraAlertEngine {
    static let redLightEnterM = 150.0      // ~500 ft before the intersection
    static let schoolEnterM = 152.4        // 500 ft: California school-zone distance
    static let rearmM = 400.0
    static let minGap: TimeInterval = 20
    static let schoolQuiet: TimeInterval = 120   // schools cluster: one alert per 2 min

    enum Event: Equatable {
        case redLight(RedLightCamera)
        case schoolZone(School)
    }

    struct State {
        var fired: Set<String> = []
        var lastDistance: [String: Double] = [:]
        var lastAlertAt: Date = .distantPast
        var lastSchoolAt: Date = .distantPast
    }

    /// Weekdays, 7:00 to 16:30 local time.
    static func isSchoolHours(_ date: Date, calendar: Calendar = .current) -> Bool {
        let c = calendar.dateComponents([.weekday, .hour, .minute], from: date)
        guard let wd = c.weekday, (2...6).contains(wd), let h = c.hour, let m = c.minute else { return false }
        let mins = h * 60 + m
        return mins >= 7 * 60 && mins <= 16 * 60 + 30
    }

    static func text(for e: Event) -> String {
        switch e {
        case .redLight(let c): return "Red light camera ahead" + (c.name.isEmpty ? "" : " at \(spoken(c.name))")
        case .schoolZone: return "School zone. 25 when children are present"
        }
    }

    static func evaluate(lat: Double, lng: Double, now: Date, redLights: [RedLightCamera], schools: [School],
                         state: inout State, calendar: Calendar = .current) -> Event? {
        var result: Event?
        for c in redLights where abs(c.lat - lat) < 0.01 && abs(c.lng - lng) < 0.01 {
            let key = "R" + c.id
            let d = metres(lat, lng, c.lat, c.lng)
            let prev = state.lastDistance[key]
            state.lastDistance[key] = d
            if d > rearmM { state.fired.remove(key); continue }
            guard d <= redLightEnterM, !state.fired.contains(key) else { continue }
            // Only when approaching: moving away from the intersection stays quiet.
            guard let p = prev, d < p - 1 else { continue }
            state.fired.insert(key)
            if result == nil, now.timeIntervalSince(state.lastAlertAt) >= minGap { result = .redLight(c) }
        }
        let hours = isSchoolHours(now, calendar: calendar)
        for s in schools where abs(s.lat - lat) < 0.01 && abs(s.lng - lng) < 0.01 {
            let key = "S" + s.id
            let d = metres(lat, lng, s.lat, s.lng)
            if d > rearmM + s.campusRadiusM { state.fired.remove(key); continue }
            guard d <= schoolEnterM + s.campusRadiusM, !state.fired.contains(key) else { continue }
            state.fired.insert(key)
            guard hours, result == nil,
                  now.timeIntervalSince(state.lastSchoolAt) >= schoolQuiet,
                  now.timeIntervalSince(state.lastAlertAt) >= minGap else { continue }
            result = .schoolZone(s)
        }
        if let r = result {
            state.lastAlertAt = now
            if case .schoolZone = r { state.lastSchoolAt = now }
        }
        return result
    }

    /// "Bascom Ave & Camden Ave" -> "Bascom Avenue and Camden Avenue"
    static func spoken(_ name: String) -> String {
        let words: [String: String] = ["Ave": "Avenue", "Av": "Avenue", "Rd": "Road", "St": "Street",
                                       "Blvd": "Boulevard", "Dr": "Drive", "Ln": "Lane", "Expy": "Expressway",
                                       "Pkwy": "Parkway", "&": "and", "/": "and", "@": "at"]
        return name.replacingOccurrences(of: "/", with: " / ")
            .split(separator: " ")
            .map { w in words[String(w)] ?? words[String(w).trimmingCharacters(in: CharacterSet(charactersIn: ".,"))] ?? String(w) }
            .joined(separator: " ")
    }

    static func metres(_ lat1: Double, _ lng1: Double, _ lat2: Double, _ lng2: Double) -> Double {
        TripRecorder.metres(lat1, lng1, lat2, lng2)
    }
}
