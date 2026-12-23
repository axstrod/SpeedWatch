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

    static func driveSaved(_ t: TripRecord) {
        let s = savedText(t)
        post(id: "drive-saved-\(t.id.uuidString)", title: s.title, body: s.body)
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["drive-started"])
    }

    static func friendStarted(handle: String, car: String?) {
        let body = car.flatMap { $0.isEmpty ? nil : "In their \($0)." } ?? "Open CurveCrew to see your club's board."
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

    // Keep the completion-handler versions of these two. With the `async` versions
    // Swift calls iOS's completion handler on a background thread, and UIKit then
    // crashes the app ("Call must be made on main thread") on every notification tap.
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        handle(action: response.actionIdentifier,
               category: response.notification.request.content.categoryIdentifier,
               completion: completionHandler)
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        let options: UNNotificationPresentationOptions =
            notification.request.identifier == "crash" ? [] : [.banner, .list, .sound]
        DispatchQueue.main.async { completionHandler(options) }
    }

    /// Acts on a tap, then calls `completion`, always on the main thread.
    func handle(action: String, category: String, completion: @escaping () -> Void) {
        let isCheck = category == DriveNotifier.stillCategory
        DispatchQueue.main.async {
            switch action {
            case DriveNotifier.keepAction: AppModel.shared.autoDrive.confirmStillDriving()
            case DriveNotifier.endAction: AppModel.shared.autoDrive.endAutoDrive()
            case UNNotificationDefaultActionIdentifier where isCheck:
                AppModel.shared.autoDrive.confirmStillDriving()   // opening it from the banner means you're still there
            default: break
            }
            completion()
        }
    }
}
