import AppIntents
import CoreLocation
import Foundation

/// Siri and Shortcuts: "Find me a twisty road in CurveCrew", "Report police
/// in CurveCrew", "What meets are on in CurveCrew", night drive, start a drive.

enum RoadMoodEntity: String, AppEnum {
    case calm, views, twisty, coast, redwoods, flowing, wine, quiet, lights

    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Kind of road" }
    static var caseDisplayRepresentations: [RoadMoodEntity: DisplayRepresentation] {
        [.calm: "Calm and scenic", .views: "Mountain views", .twisty: "Twisty", .coast: "Coast",
         .redwoods: "Redwoods", .flowing: "Open and flowing", .wine: "Wine country", .quiet: "Least traffic",
         .lights: "Night views"]
    }
}

struct FindRoadIntent: AppIntent {
    static var title: LocalizedStringResource = "Find a road"
    static var description = IntentDescription("Opens Bay Area roads for the kind of drive you want.")
    static var openAppWhenRun = true

    @Parameter(title: "Kind of road", default: .twisty)
    var mood: RoadMoodEntity

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        UserDefaults.standard.set(mood.rawValue, forKey: "bayMood")
        AppRouter.shared.tab = .roads
        AppRouter.shared.openBayArea = true
        let m = RoadMood(rawValue: mood.rawValue) ?? .twisty
        guard Premium.isActive else {
            return .result(dialog: "Here are \(BayAreaRoads.shared.preview(for: m).count) \(m.title.lowercased()) roads to try. Premium has them all.")
        }
        let n = BayAreaRoads.shared.count(m)
        return .result(dialog: "Here are \(n) \(m.title.lowercased()) roads.")
    }
}

struct ReportPoliceIntent: AppIntent {
    static var title: LocalizedStringResource = "Report police ahead"
    static var description = IntentDescription("Pins a police report where you are, for other drivers.")
    static var openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await QuickReport.send(.police)
    }
}

struct ReportCyclistIntent: AppIntent {
    static var title: LocalizedStringResource = "Report cyclists ahead"
    static var description = IntentDescription("Pins a cyclist report where you are, so drivers behind you slow down.")
    static var openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await QuickReport.send(.cyclists)
    }
}

@MainActor
enum QuickReport {
    static func send(_ kind: HazardKind) async throws -> some IntentResult & ProvidesDialog {
        let fix = AppModel.shared.trip.location.fix ?? CLLocationManager().location
        guard let fix, -fix.timestamp.timeIntervalSinceNow < 120 else {
            return .result(dialog: "I couldn't get your location. Open CurveCrew and try again.")
        }
        do {
            try await HazardStore.shared.quickReport(kind, at: fix.coordinate)
            let said = kind == .police ? "Reported police. Thanks." : "Reported cyclists. Thanks."
            return .result(dialog: "\(said)")
        } catch {
            return .result(dialog: "\(MeetsModel.friendly(error))")
        }
    }
}

struct MeetsNowIntent: AppIntent {
    static var title: LocalizedStringResource = "What meets are on"
    static var description = IntentDescription("Opens the live meet map and says what's happening now.")
    static var openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let model = MeetsModel.shared
        await model.load()
        let ev = model.todaysEvents()
        let on = model.meets.compactMap { m in model.live(m, events: ev).flatMap { $0.isHappening ? m.name : nil } }
        AppRouter.shared.tab = .meets
        AppRouter.shared.openMeetsMap = true
        if on.isEmpty { return .result(dialog: "Nothing's reported on right now. Here's the map.") }
        return .result(dialog: "On now: \(on.prefix(3).joined(separator: ", "))\(on.count > 3 ? ", and \(on.count - 3) more" : "").")
    }
}

struct NightDriveIntent: AppIntent {
    static var title: LocalizedStringResource = "Night drive mode"
    static var description = IntentDescription("Turns night-drive mode on or off.")

    @Parameter(title: "On", default: true)
    var on: Bool

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        NightDrive.shared.mode = on ? .on : .off
        return .result(dialog: "Night drive is \(on ? "on" : "off").")
    }
}

struct StartDriveIntent: AppIntent {
    static var title: LocalizedStringResource = "Start a drive"
    static var description = IntentDescription("Starts camera alerts and records the drive.")
    static var openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        AppRouter.shared.tab = .drive
        AppModel.shared.trip.start()
        let said = AppModel.shared.trip.isActive ? "Drive started. Camera alerts are on." : "Allow location for CurveCrew to start a drive."
        return .result(dialog: "\(said)")
    }
}

/// For a Shortcuts automation ("When CarPlay connects"): starts the drive and
/// puts the drive card on the CarPlay Dashboard without opening the app. Being a
/// LiveActivityIntent is what lets iOS show the card from the background.
struct StartCarDriveIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Start a drive in the car"
    static var description = IntentDescription("Starts camera alerts and shows the drive on the CarPlay Dashboard, without opening CurveCrew. Made for a \"CarPlay connects\" automation.")
    static var openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let app = AppModel.shared
        if app.trip.isActive {          // started on its own: just add the card
            DriveLiveActivity.shared.start(title: DriveLiveActivity.shared.title)
            return .result(dialog: "Your drive is on the car screen.")
        }
        // iOS gives no location to a drive started in the background on "While Using".
        guard app.trip.location.auth == .always else {
            return .result(dialog: "Set Location to Always for CurveCrew in Settings, or open CurveCrew and start the drive there.")
        }
        // Ends by itself after parking, unless automatic drives are off.
        app.trip.start(auto: app.autoDrive.isEnabled)
        guard app.trip.isActive else { return .result(dialog: "CurveCrew couldn't start a drive.") }
        if app.trip.autoStarted { Task { await CrewDrives.shared.pingStart() } }
        return .result(dialog: "Drive started. Camera alerts are on.")
    }
}

/// The other half: "When CarPlay disconnects".
struct EndDriveIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "End the drive"
    static var description = IntentDescription("Ends and saves the drive.")
    static var openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let app = AppModel.shared
        guard app.trip.isActive else { return .result(dialog: "No drive is running.") }
        if app.run.isActive { return .result(dialog: "Finish your run in CurveCrew first.") }
        if app.nav.phase == .navigating || app.nav.phase == .arrived { app.nav.end() }
        if app.trip.isActive { app.trip.stop() }
        return .result(dialog: "Drive saved.")
    }
}

struct SpeedWatchShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: FindRoadIntent(), phrases: [
            "Find me a road in \(.applicationName)",
            "Find me a \(\.$mood) road in \(.applicationName)",
            "Find a \(\.$mood) drive in \(.applicationName)",
        ], shortTitle: "Find a road", systemImageName: "road.lanes.curved.right")
        AppShortcut(intent: ReportPoliceIntent(), phrases: [
            "Report police in \(.applicationName)",
            "Police ahead in \(.applicationName)",
        ], shortTitle: "Report police", systemImageName: "light.beacon.max.fill")
        AppShortcut(intent: ReportCyclistIntent(), phrases: [
            "Report cyclists in \(.applicationName)",
            "Cyclist ahead in \(.applicationName)",
        ], shortTitle: "Report cyclists", systemImageName: "bicycle")
        AppShortcut(intent: MeetsNowIntent(), phrases: [
            "What meets are on in \(.applicationName)",
            "Show the meet map in \(.applicationName)",
        ], shortTitle: "Meets now", systemImageName: "person.3.fill")
        AppShortcut(intent: StartDriveIntent(), phrases: [
            "Start a drive in \(.applicationName)",
        ], shortTitle: "Start a drive", systemImageName: "steeringwheel")
        AppShortcut(intent: NightDriveIntent(), phrases: [
            "Turn on night drive in \(.applicationName)",
        ], shortTitle: "Night drive", systemImageName: "moon.stars.fill")
    }
}
