import Foundation
import UserNotifications

/// The "Your week of driving" notification: Sunday at 6 PM, only in a week with
/// drives, and never in the middle of one. The phone schedules it for itself
/// after every drive, so nothing has to run on Sunday and nothing is sent anywhere.
enum RecapReminder {
    static let defaultsKey = "weeklyRecapNote", heldKey = "weeklyRecapHeld", idPrefix = "weekly-recap-"
    static let hour = 18

    static func isOn(_ d: UserDefaults = .standard) -> Bool { d.object(forKey: defaultsKey) as? Bool ?? true }

    /// The week a tapped recap notification is about (nil for any other notification).
    static func week(notificationID id: String) -> String? {
        guard id.hasPrefix(idPrefix) else { return nil }
        let key = String(id.dropFirst(idPrefix.count))
        return WeeklyRecap.week(key: key) == nil ? nil : key
    }

    // MARK: When (pure)

    /// A recap that came due during a drive: which week, and when it goes out instead.
    struct Held: Codable, Equatable { var week: String; var at: Date? }
    struct Note: Equatable { var week: DateInterval; var at: Date }

    static func due(_ week: DateInterval, calendar: Calendar = .current) -> Date {
        let sunday = calendar.date(byAdding: .day, value: 6, to: week.start) ?? week.start
        return calendar.date(bySettingHour: hour, minute: 0, second: 0, of: sunday) ?? sunday
    }

    /// A drive began. This week's recap may come due before it ends.
    static func hold(_ held: Held?, now: Date, calendar: Calendar = .current) -> Held? {
        let week = WeeklyRecap.week(containing: now, calendar: calendar)
        let this = Held(week: WeeklyRecap.key(week, calendar: calendar), at: nil)
        // An earlier one that hasn't gone out waits for the end of this drive too.
        if let held, held != this, held.at.map({ $0 > now }) ?? true { return Held(week: held.week, at: nil) }
        if now < due(week, calendar: calendar) { return this }
        return held == this ? this : nil
    }

    /// What to schedule now that nobody is driving.
    static func plan(_ held: Held?, now: Date, calendar: Calendar = .current) -> (notes: [Note], held: Held?) {
        let this = WeeklyRecap.week(containing: now, calendar: calendar)
        let sunday = due(this, calendar: calendar)
        var notes = now < sunday ? [Note(week: this, at: sunday)] : []
        guard var h = held, let w = WeeklyRecap.week(key: h.week, calendar: calendar), now >= due(w, calendar: calendar) else { return (notes, nil) }
        if let at = h.at, at <= now { return (notes, nil) }                    // it went out
        guard now < w.end.addingTimeInterval(2 * 86_400) else { return (notes, nil) }      // old news
        if h.at == nil { h.at = polite(now.addingTimeInterval(300), calendar: calendar) }
        notes.append(Note(week: w, at: h.at!))
        return (notes, h)
    }

    /// Not at night: after 9 PM it waits for 9 the next morning.
    private static func polite(_ d: Date, calendar: Calendar) -> Date {
        let h = calendar.component(.hour, from: d)
        if (8..<21).contains(h) { return d }
        let day = h < 8 ? d : calendar.date(byAdding: .day, value: 1, to: d) ?? d
        return calendar.date(bySettingHour: 9, minute: 0, second: 0, of: day) ?? d
    }

    // MARK: Scheduling

    private static func load() -> Held? {
        UserDefaults.standard.data(forKey: heldKey).flatMap { try? JSONDecoder().decode(Held.self, from: $0) }
    }
    private static func save(_ h: Held?) {
        UserDefaults.standard.set(h.flatMap { try? JSONEncoder().encode($0) }, forKey: heldKey)
    }

    private static func id(_ w: DateInterval) -> String { idPrefix + WeeklyRecap.key(w) }

    private static func cancel(now: Date) {
        let this = WeeklyRecap.week(containing: now)
        UNUserNotificationCenter.current()
            .removePendingNotificationRequests(withIdentifiers: [id(this), id(WeeklyRecap.earlier(this))])
    }

    static func driveStarted(now: Date = .now) {
        cancel(now: now)
        save(hold(load(), now: now))
    }

    /// Call when a drive ends, drives change, the app opens or the switch moves.
    @MainActor
    static func refresh(trips: [TripRecord], driving: Bool, now: Date = .now) {
        guard !driving else { return }
        #if DEBUG
        if UserDefaults.standard.double(forKey: "SWRecapIn") > 0 { return }      // would move the test's notification to Sunday
        #endif
        cancel(now: now)
        guard isOn() else { save(nil); return }
        let p = plan(load(), now: now)
        save(p.held)
        for n in p.notes {
            let recap = WeeklyRecap(trips, week: n.week)
            guard recap.summary.drives > 0 else { continue }
            let c = UNMutableNotificationContent()
            (c.title, c.body) = recap.notification
            let at = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: n.at)
            // No permission question from here: without permission iOS just doesn't show it.
            UNUserNotificationCenter.current().add(UNNotificationRequest(
                identifier: id(n.week), content: c, trigger: UNCalendarNotificationTrigger(dateMatching: at, repeats: false)))
        }
    }
}

#if DEBUG
extension RecapReminder {
    /// UI-test hook: `-SWRecapIn seconds` sends this week's real notification after that long.
    @MainActor
    static func debugNotify() {
        let delay = UserDefaults.standard.double(forKey: "SWRecapIn")
        guard delay > 0 else { return }
        let week = WeeklyRecap.week(containing: .now)
        let end = max(week.start.addingTimeInterval(1), Date().addingTimeInterval(-3600))
        AppModel.shared.trip.history.add(TripRecord(
            start: end, end: end + 1500, miles: 12.3, startLat: 37.3382, startLng: -121.8863, endLat: 37.3, endLng: -121.84,
            maxSpeedMph: 61, path: [[37.3382, -121.8863, 0], [37.32, -121.87, 700], [37.3, -121.84, 1500]], repairedGaps: 0))
        let recap = WeeklyRecap(AppModel.shared.trip.history.trips, week: week)
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in
            DriveNotifier.post(id: idPrefix + WeeklyRecap.key(week), title: recap.notification.title, body: recap.notification.body, after: delay)
        }
    }
}
#endif
