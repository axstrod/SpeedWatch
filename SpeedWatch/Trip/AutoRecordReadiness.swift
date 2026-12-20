import CoreLocation
import CoreMotion
import SwiftUI
import UserNotifications

/// What's stopping automatic drive recording right now, in plain words.
/// Shown in Garage › Drives and, at most once a day, when the app opens.
struct AutoRecordReadiness: Equatable, Identifiable {
    var id: String { problems.map(\.id).joined(separator: ",") }
    struct Problem: Equatable, Identifiable {
        let id: String
        let title: String
        let fix: String
    }
    var problems: [Problem] = []
    var ready: Bool { problems.isEmpty }

    enum Location { case unknown, whenInUse, always, denied }

    static func check(mode: AutoRecordMode, location: Location, preciseOff: Bool,
                      motion: CMAuthorizationStatus, notificationsOff: Bool,
                      requireCar: Bool, pairedCars: Int) -> AutoRecordReadiness {
        guard mode != .never else { return .init() }
        var p: [Problem] = []
        switch location {
        case .denied, .unknown:
            p.append(.init(id: "location", title: "Location is off for SpeedWatch",
                           fix: "Settings › SpeedWatch › Location › Always"))
        case .whenInUse where mode == .always:
            p.append(.init(id: "always", title: "Location is set to \"While Using\", so drives can't start with the app closed",
                           fix: "Settings › SpeedWatch › Location › Always"))
        default: break
        }
        if preciseOff {
            p.append(.init(id: "precise", title: "Precise Location is off, so speed and routes are rough",
                           fix: "Settings › SpeedWatch › Location › Precise Location on"))
        }
        if motion == .denied || motion == .restricted {
            p.append(.init(id: "motion", title: "Motion & Fitness is off, so the phone can't tell it's in a car",
                           fix: "Settings › SpeedWatch › Motion & Fitness on"))
        }
        if notificationsOff {
            p.append(.init(id: "notify", title: "Notifications are off, so you won't see drive started or saved alerts",
                           fix: "Settings › SpeedWatch › Notifications › Allow"))
        }
        if requireCar && pairedCars == 0 {
            p.append(.init(id: "car", title: "\"Only when my car is connected\" is on but no car stereo is paired, so only CarPlay starts drives",
                           fix: "Turn it off in Garage › Drives, or pair your car's Bluetooth in Garage › your car"))
        }
        return .init(problems: p)
    }

    @MainActor
    static func current() async -> AutoRecordReadiness {
        let loc = AppModel.shared.trip.location
        let notify = await UNUserNotificationCenter.current().notificationSettings()
        let l: Location = switch loc.auth {
        case .always: .always
        case .whenInUse: .whenInUse
        case .denied: .denied
        case .unknown: .unknown
        }
        return check(mode: AppModel.shared.autoDrive.mode, location: l, preciseOff: loc.reducedAccuracy,
                     motion: CMMotionActivityManager.authorizationStatus(),
                     notificationsOff: notify.authorizationStatus == .denied,
                     requireCar: CarLink.shared.requireCar, pairedCars: CarLink.shared.pairings.count)
    }

    /// At most once a day, and only while something is wrong.
    static let nagKey = "autoRecordNagAt"
    static func shouldNag(now: Date = .now, defaults: UserDefaults = .standard) -> Bool {
        let last = defaults.object(forKey: nagKey) as? Date ?? .distantPast
        return now.timeIntervalSince(last) > 20 * 3600
    }
}

/// The problems list with an Open Settings button.
struct AutoRecordProblemsView: View {
    let readiness: AutoRecordReadiness
    @Environment(\.openURL) private var openURL
    var body: some View {
        ForEach(readiness.problems) { p in
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(p.title)
                    Text(p.fix).font(.caption).foregroundStyle(.secondary)
                }
            } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
        }
        if !readiness.ready {
            Button("Open Settings") {
                if let u = URL(string: UIApplication.openSettingsURLString) { openURL(u) }
            }
            .accessibilityIdentifier("autoRecordOpenSettings")
        }
    }
}
