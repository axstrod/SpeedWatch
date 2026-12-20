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
        var body = String(format: "%.1f mi in %@, top speed %.0f mph", t.miles, time, t.maxSpeedMph)
        if let r = SpeedRating.of(t) { body += ", rating \(r.letter)" }
        return ("Drive saved", body + ". It's in Drives.")
    }

    static func driveSaved(_ t: TripRecord) {
        let s = savedText(t)
        post(id: "drive-saved-\(t.id.uuidString)", title: s.title, body: s.body)
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["drive-started"])
    }

    static func friendStarted(handle: String, car: String?) {
        let body = car.flatMap { $0.isEmpty ? nil : "In their \($0)." } ?? "Open SpeedWatch to see your club's board."
        post(id: "crew-\(handle)", title: "\(handle) started driving", body: body)
    }

    static func post(id: String, title: String, body: String, category: String? = nil, sound: Bool = false) {
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = body
        c.sound = sound ? .default : nil
        if let category { c.categoryIdentifier = category }
        if category != nil { c.interruptionLevel = .timeSensitive }
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: c, trigger: nil))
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

/// Handles taps on notification buttons, and shows SpeedWatch banners while the app is open.
final class NotificationRouter: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationRouter()

    func install() {
        UNUserNotificationCenter.current().delegate = self
        DriveNotifier.registerCategories()
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let action = response.actionIdentifier
        let isCheck = response.notification.request.content.categoryIdentifier == DriveNotifier.stillCategory
        await MainActor.run {
            switch action {
            case DriveNotifier.keepAction: AppModel.shared.autoDrive.confirmStillDriving()
            case DriveNotifier.endAction: AppModel.shared.autoDrive.endAutoDrive()
            case UNNotificationDefaultActionIdentifier where isCheck:
                AppModel.shared.autoDrive.confirmStillDriving()   // opening it from the banner means you're still there
            default: break
            }
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        notification.request.identifier == "crash" ? [] : [.banner, .list, .sound]
    }
}
