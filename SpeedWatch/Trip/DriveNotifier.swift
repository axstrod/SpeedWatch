import CoreLocation
import Foundation
import UserNotifications

/// "You started driving" when a drive starts on its own, and
/// "<handle> started driving" when someone in your clubs does.
enum DriveNotifier {
    static func requestPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    static func selfText(name: String?, vehicle: Vehicle?) -> (title: String, body: String) {
        let who = name.map { "\($0) started driving" } ?? "You started driving"
        let car = vehicle.map { " in the \($0.title)" } ?? ""
        return (who, "Recording this drive\(car). It saves on its own a few minutes after you park.")
    }

    @MainActor
    static func driveStarted(vehicle: Vehicle?) {
        let t = selfText(name: Community.shared.profile?.handle, vehicle: vehicle)
        post(id: "drive-started", title: t.title, body: t.body)
        Task { await CrewDrives.shared.pingStart() }
    }

    /// "Drive saved" with the numbers, when an automatic drive ends.
    static func savedText(_ t: TripRecord) -> (title: String, body: String) {
        let mins = Int((t.duration / 60).rounded())
        let time = mins >= 60 ? "\(mins / 60)h \(mins % 60)m" : "\(mins) min"
        let corners = cornerCount(t)
        var parts = [String(format: "Top speed %.0f mph", t.maxSpeedMph),
                     corners == 1 ? "1 corner" : "\(corners) corners",
                     String(format: "%.1f mi", t.miles),
                     time]
        if let r = SpeedRating.of(t) { parts.append("rating \(r.letter)") }
        return ("Drive saved", parts.joined(separator: " · "))
    }

    /// Corners and turns along the drive's route (20°+ bends tighter than a 200 m radius).
    static func cornerCount(_ t: TripRecord) -> Int {
        let coords = t.path.filter { $0.count >= 2 }.map { CLLocationCoordinate2D(latitude: $0[0], longitude: $0[1]) }
        guard coords.count > 2 else { return 0 }
        return CornerFinder.corners(in: coords).count
    }

    static let savedPrefix = "drive-saved-"

    /// The drive a "Drive saved" notification is about (nil for any other notification).
    static func savedDriveID(_ notificationID: String) -> UUID? {
        guard notificationID.hasPrefix(savedPrefix) else { return nil }
        return UUID(uuidString: String(notificationID.dropFirst(savedPrefix.count)))
    }

    static func driveSaved(_ t: TripRecord, after delay: TimeInterval? = nil) {
        let s = savedText(t)
        post(id: savedPrefix + t.id.uuidString, title: s.title, body: s.body, after: delay)
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["drive-started"])
    }

    static func friendStarted(handle: String, car: String?) {
        let body = car.flatMap { $0.isEmpty ? nil : "In their \($0)." } ?? "Open CurveCrew to see your club's board."
        post(id: "crew-\(handle)", title: "\(handle) started driving", body: body)
    }

    static func post(id: String, title: String, body: String, category: String? = nil, sound: Bool = false,
                     after delay: TimeInterval? = nil) {
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = body
        c.sound = sound ? .default : nil
        if let category { c.categoryIdentifier = category }
        if category != nil { c.interruptionLevel = .timeSensitive }
        let trigger = delay.map { UNTimeIntervalNotificationTrigger(timeInterval: $0, repeats: false) }
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: c, trigger: trigger))
    }

    // MARK: "Still in traffic?"

    static let stillCategory = "driveCheck"
    static let keepAction = "driveCheck.keep"
    static let endAction = "driveCheck.end"
    static let stillID = "still-driving"

    /// Registers the Still driving / End drive buttons. Call once at launch.
    static func registerCategories() {
        let keep = UNNotificationAction(identifier: keepAction, title: "Still driving", options: [])
        let end = UNNotificationAction(identifier: endAction, title: "End drive", options: [.destructive])
        let cat = UNNotificationCategory(identifier: stillCategory, actions: [keep, end], intentIdentifiers: [], options: [])
        UNUserNotificationCenter.current().setNotificationCategories([cat])
    }

    static func askStillDriving() {
        post(id: stillID, title: "Still in traffic?",
             body: "You haven't moved for a few minutes. Tap Still driving to keep recording, or do nothing and the drive saves in about 3 minutes. Only answer when you're stopped.",
             category: stillCategory, sound: true)
    }

    static func clearStillDriving() {
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [stillID])
    }
}

#if DEBUG
extension DriveNotifier {
    /// UI-test hook: `-SWSavedDriveIn seconds` saves a sample drive and sends its real notification after that long.
    @MainActor
    static func debugSavedDrive() {
        let delay = UserDefaults.standard.double(forKey: "SWSavedDriveIn")
        guard delay > 0 else { return }
        let end = Date().addingTimeInterval(-3600), start = end.addingTimeInterval(-1500)
        let trip = TripRecord(start: start, end: end, miles: 12.3, startLat: 37.3382, startLng: -121.8863,
                              endLat: 37.3000, endLng: -121.8400, maxSpeedMph: 61,
                              path: [[37.3382, -121.8863, 0], [37.3200, -121.8700, 700], [37.3000, -121.8400, 1500]],
                              movingSeconds: 1320, stoppedSeconds: 180, repairedGaps: 0)
        AppModel.shared.trip.history.add(trip)
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in
            driveSaved(trip, after: delay)
        }
    }
}
#endif

/// Handles taps on notification buttons, and shows SpeedWatch banners while the app is open.
final class NotificationRouter: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationRouter()

    func install() {
        UNUserNotificationCenter.current().delegate = self
        DriveNotifier.registerCategories()
    }

    // Keep the completion-handler versions of these two. With the `async` versions
    // Swift calls iOS's completion handler on a background thread, and UIKit then
    // crashes the app ("Call must be made on main thread") on every notification tap.
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        handle(action: response.actionIdentifier,
               category: response.notification.request.content.categoryIdentifier,
               notificationID: response.notification.request.identifier,
               completion: completionHandler)
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        let options: UNNotificationPresentationOptions =
            notification.request.identifier == "crash" ? [] : [.banner, .list, .sound]
        DispatchQueue.main.async { completionHandler(options) }
    }

    /// Acts on a tap, then calls `completion`, always on the main thread.
    func handle(action: String, category: String, notificationID: String = "", completion: @escaping () -> Void) {
        let isCheck = category == DriveNotifier.stillCategory
        DispatchQueue.main.async {
            switch action {
            case DriveNotifier.keepAction: AppModel.shared.autoDrive.confirmStillDriving()
            case DriveNotifier.endAction: AppModel.shared.autoDrive.endAutoDrive()
            case UNNotificationDefaultActionIdentifier where isCheck:
                AppModel.shared.autoDrive.confirmStillDriving()   // opening it from the banner means you're still there
            case UNNotificationDefaultActionIdentifier:
                if let id = DriveNotifier.savedDriveID(notificationID) { DriveSummaryPresenter.shared.open(id) }
                if let week = RecapReminder.week(notificationID: notificationID) { DriveSummaryPresenter.shared.openRecap(week) }
            default: break
            }
            completion()
        }
    }
}
