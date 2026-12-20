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

    static func friendStarted(handle: String, car: String?) {
        let body = car.flatMap { $0.isEmpty ? nil : "In their \($0)." } ?? "Open SpeedWatch to see your club's board."
        post(id: "crew-\(handle)", title: "\(handle) started driving", body: body)
    }

    static func post(id: String, title: String, body: String) {
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = body
        c.sound = nil
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: c, trigger: nil))
    }
}
