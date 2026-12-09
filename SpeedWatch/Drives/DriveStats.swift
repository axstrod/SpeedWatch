import Foundation

/// Totals, recaps and records over recorded trips. Pure.
enum DriveStats {
    struct Totals: Equatable {
        var miles = 0.0
        var drives = 0
        var hours = 0.0
        var places = 0
    }

    enum Period: String, CaseIterable, Identifiable {
        case week, month, year, all
        var id: Self { self }
        var title: String {
            switch self { case .week: "Week"; case .month: "Month"; case .year: "Year"; case .all: "All time" }
        }
    }

    struct Bar: Identifiable, Equatable {
        var start: Date
        var miles: Double
        var id: Date { start }
    }

    struct Records: Equatable {
        var longestDrive: TripRecord?
        var longestDay: (date: Date, miles: Double)?
        var bestWeek: (start: Date, miles: Double)?
        var longestStreakDays = 0
        static func == (a: Records, b: Records) -> Bool {
            a.longestDrive == b.longestDrive && a.longestDay?.date == b.longestDay?.date
                && a.longestDay?.miles == b.longestDay?.miles && a.bestWeek?.start == b.bestWeek?.start
                && a.longestStreakDays == b.longestStreakDays
        }
    }

    static func totals(_ trips: [TripRecord]) -> Totals {
        // A "place" is a distinct end point, rounded to ~250 m.
        let places = Set(trips.map { "\(($0.endLat * 400).rounded()),\(($0.endLng * 400).rounded())" })
        return Totals(miles: trips.reduce(0) { $0 + $1.miles }, drives: trips.count,
                      hours: trips.reduce(0) { $0 + $1.duration } / 3600, places: places.count)
    }

    /// The date interval for the current period containing `now`.
    static func interval(_ p: Period, now: Date, calendar: Calendar) -> DateInterval? {
        switch p {
        case .week: calendar.dateInterval(of: .weekOfYear, for: now)
        case .month: calendar.dateInterval(of: .month, for: now)
        case .year: calendar.dateInterval(of: .year, for: now)
        case .all: nil
        }
    }

    /// The same-length period just before.
    static func previous(_ p: Period, now: Date, calendar: Calendar) -> DateInterval? {
        guard let cur = interval(p, now: now, calendar: calendar) else { return nil }
        return interval(p, now: cur.start.addingTimeInterval(-1), calendar: calendar)
    }

    static func trips(_ trips: [TripRecord], in i: DateInterval?) -> [TripRecord] {
        guard let i else { return trips }
        return trips.filter { $0.start >= i.start && $0.start < i.end }
    }

    /// Bars for the chart: days for a week or month, months for a year or all time.
    static func bars(_ trips: [TripRecord], period p: Period, now: Date, calendar: Calendar) -> [Bar] {
        let unit: Calendar.Component = (p == .week || p == .month) ? .day : .month
        let range: DateInterval
        if let i = interval(p, now: now, calendar: calendar) {
            range = i
        } else {
            guard let first = trips.map(\.start).min(),
                  let s = calendar.dateInterval(of: .month, for: first)?.start,
                  let e = calendar.dateInterval(of: .month, for: now)?.end else { return [] }
            range = DateInterval(start: s, end: e)
        }
        var sums: [Date: Double] = [:]
        for t in trips where range.contains(t.start) {
            if let s = calendar.dateInterval(of: unit, for: t.start)?.start { sums[s, default: 0] += t.miles }
        }
        var out: [Bar] = []
        var d = range.start
        while d < range.end {
            out.append(Bar(start: d, miles: sums[d] ?? 0))
            guard let n = calendar.date(byAdding: unit, value: 1, to: d) else { break }
            d = n
        }
        return out
    }

    static func records(_ trips: [TripRecord], calendar: Calendar) -> Records {
        var r = Records()
        r.longestDrive = trips.max { $0.miles < $1.miles }
        var days: [Date: Double] = [:], weeks: [Date: Double] = [:]
        for t in trips {
            days[calendar.startOfDay(for: t.start), default: 0] += t.miles
            if let w = calendar.dateInterval(of: .weekOfYear, for: t.start)?.start { weeks[w, default: 0] += t.miles }
        }
        if let d = days.max(by: { $0.value < $1.value }) { r.longestDay = (d.key, d.value) }
        if let w = weeks.max(by: { $0.value < $1.value }) { r.bestWeek = (w.key, w.value) }
        // Longest run of consecutive days with a drive.
        var best = 0, run = 0
        var prev: Date?
        for day in days.keys.sorted() {
            if let p = prev, calendar.date(byAdding: .day, value: 1, to: p) == day { run += 1 } else { run = 1 }
            best = max(best, run); prev = day
        }
        r.longestStreakDays = best
        return r
    }

    /// "+12%" style change, nil when there's nothing to compare against.
    static func change(_ now: Double, vs before: Double) -> Int? {
        guard before > 0.05 else { return nil }
        return Int(((now - before) / before * 100).rounded())
    }
}
