import Foundation

/// When to ask for an App Store rating. Wheelz loses stars for asking before
/// people have used it, so SpeedWatch only asks after real use: at least three
/// saved drives, at least three days after first launch, never during a drive
/// or navigation, and at most once every four months.
enum ReviewPrompt {
    static let minDrives = 3
    static let minDaysSinceInstall = 3.0
    static let minDaysBetween = 120.0
    static let firstLaunchKey = "firstLaunchAt"
    static let lastAskedKey = "reviewLastAskedAt"

    static func shouldAsk(savedDrives: Int, firstLaunch: Date?, lastAsked: Date?, busy: Bool, now: Date = .now) -> Bool {
        guard !busy, savedDrives >= minDrives, let firstLaunch else { return false }
        guard now.timeIntervalSince(firstLaunch) >= minDaysSinceInstall * 86_400 else { return false }
        if let lastAsked, now.timeIntervalSince(lastAsked) < minDaysBetween * 86_400 { return false }
        return true
    }

    /// Call once per launch; records the first launch date.
    static func noteLaunch(_ d: UserDefaults = .standard) {
        if d.object(forKey: firstLaunchKey) == nil { d.set(Date(), forKey: firstLaunchKey) }
    }

    /// True (and remembers it) when it's a good moment to ask.
    static func takeTurn(savedDrives: Int, busy: Bool, defaults d: UserDefaults = .standard) -> Bool {
        let args = ProcessInfo.processInfo.arguments
        if args.contains(where: { $0.hasPrefix("-SW") }) || args.contains("-UITest") { return false }
        guard shouldAsk(savedDrives: savedDrives, firstLaunch: d.object(forKey: firstLaunchKey) as? Date,
                        lastAsked: d.object(forKey: lastAskedKey) as? Date, busy: busy) else { return false }
        d.set(Date(), forKey: lastAskedKey)
        return true
    }
}
