import Foundation
import Observation

/// Apex: the premium AI driving coach. Grades corners live during a run,
/// keeps a combo, calls out streaks and personal bests, and levels you up.
/// Scores reward technique only (braking before turn-in, power after the
/// apex). Speed never earns points, and an over-limit alert resets the combo
/// and voids the run's personal best.
struct ApexSession: Equatable {
    private(set) var combo = 0
    private(set) var bestCombo = 0
    private(set) var clean = 0
    private(set) var graded = 0
    private(set) var xp = 0
    private(set) var voided = false

    /// Streak lengths that get called out.
    static let milestones: Set<Int> = [3, 5, 10, 15, 20, 30]

    /// Grades one corner; returns what Apex says, if anything.
    mutating func grade(_ v: CornerCoachNote.Verdict, grade cornerGrade: Int = 4) -> String? {
        graded += 1
        guard v == .good else {
            let lost = combo
            combo = 0
            if lost >= 3 { return "Combo broken at \(lost). " + Self.fix(v) }
            return nil
        }
        clean += 1
        combo += 1
        bestCombo = max(bestCombo, combo)
        guard !voided else { return nil }
        // Tighter corners are worth more: hairpin (grade 1) 30 XP, grade 6 10 XP; combos multiply.
        let base = max(10, 35 - cornerGrade * 5)
        xp += base * (1 + min(combo, 10) / 5)
        if Self.milestones.contains(combo) {
            return combo >= 10 ? "\(combo) clean in a row. High score pace!" : "Clean. \(combo) in a row."
        }
        return nil
    }

    /// Over the limit: no XP or personal best this run. The combo resets
    /// too unless the driver turned that off (You can keep the streak going).
    mutating func overLimit(resetsCombo: Bool = true) -> String {
        let had = !voided
        voided = true
        if resetsCombo { combo = 0 }
        guard had else { return "Over the limit." }
        return resetsCombo ? "Over the limit. Combo reset, this run won't count for a best." : "Over the limit. This run won't count for a best."
    }

    static let resetsComboKey = "apexSpeedResetsCombo"
    static var speedResetsCombo: Bool { UserDefaults.standard.object(forKey: resetsComboKey) as? Bool ?? true }

    var cleanPercent: Int { graded == 0 ? 0 : Int((Double(clean) / Double(graded) * 100).rounded()) }

    static func fix(_ v: CornerCoachNote.Verdict) -> String {
        switch v {
        case .lateBrake: "Brake earlier."
        case .earlyThrottle: "Wait for the apex."
        case .coasting: "Commit to the corner."
        case .good: ""
        }
    }
}

/// Your Apex career, kept on the phone.
struct ApexProfile: Codable, Equatable {
    var xp = 0
    var cleanCorners = 0
    var cleanHairpins = 0
    var runs = 0
    var perfectRuns = 0
    var bestCombo = 0
    /// Best clean-corner % per route (needs at least 8 graded corners).
    var bests: [String: Int] = [:]
    var badges: Set<String> = []

    struct Level: Equatable { var name: String; var floor: Int; var next: Int? }
    static let levels: [(String, Int)] = [("Rookie", 0), ("Club", 1_000), ("Sport", 3_000), ("Pro", 8_000), ("Apex", 20_000)]

    var level: Level {
        let i = Self.levels.lastIndex { xp >= $0.1 } ?? 0
        return Level(name: Self.levels[i].0, floor: Self.levels[i].1, next: i + 1 < Self.levels.count ? Self.levels[i + 1].1 : nil)
    }

    var levelProgress: Double {
        let l = level
        guard let n = l.next else { return 1 }
        return Double(xp - l.floor) / Double(n - l.floor)
    }

    struct Outcome: Equatable {
        var newBest = false
        var previousBest: Int?
        var levelUp: String?
        var newBadges: [String] = []
        var spoken: [String] = []
    }

    /// Folds a finished run in. Returns what to say.
    mutating func finish(route: String, session s: ApexSession, hairpinsClean: Int) -> Outcome {
        var o = Outcome()
        let before = level.name
        runs += 1
        xp += s.xp
        cleanCorners += s.clean
        cleanHairpins += hairpinsClean
        bestCombo = max(bestCombo, s.bestCombo)
        if !s.voided, s.graded >= 8 {
            o.previousBest = bests[route]
            if s.cleanPercent > (bests[route] ?? -1) {
                o.newBest = bests[route] != nil
                bests[route] = s.cleanPercent
                if o.newBest { o.spoken.append("New personal best on \(route): \(s.cleanPercent) percent clean.") }
            }
            if s.clean == s.graded { perfectRuns += 1 }
        }
        for b in ApexBadge.all where !badges.contains(b.id) && b.earned(self) {
            badges.insert(b.id); o.newBadges.append(b.name)
        }
        if level.name != before { o.levelUp = level.name; o.spoken.append("Level up. You're now \(level.name).") }
        if let b = o.newBadges.first { o.spoken.append("Badge unlocked: \(b).") }
        if o.spoken.isEmpty, s.graded > 0 { o.spoken.append("\(s.cleanPercent) percent clean, best combo \(s.bestCombo).") }
        return o
    }
}

struct ApexBadge: Identifiable {
    var id: String
    var name: String
    var icon: String
    var how: String
    var earned: (ApexProfile) -> Bool

    static let all: [ApexBadge] = [
        .init(id: "first", name: "First Run", icon: "flag.checkered", how: "Finish a graded run.") { $0.runs >= 1 },
        .init(id: "combo10", name: "In the Zone", icon: "flame.fill", how: "10 clean corners in a row.") { $0.bestCombo >= 10 },
        .init(id: "combo25", name: "Flow State", icon: "bolt.heart.fill", how: "25 clean corners in a row.") { $0.bestCombo >= 25 },
        .init(id: "perfect", name: "Perfect Run", icon: "star.circle.fill", how: "Every corner clean on a run of 8+ corners.") { $0.perfectRuns >= 1 },
        .init(id: "hairpin100", name: "Hairpin Hero", icon: "arrow.uturn.left.circle.fill", how: "100 clean hairpins.") { $0.cleanHairpins >= 100 },
        .init(id: "clean500", name: "Smooth Operator", icon: "hand.raised.fingers.spread.fill", how: "500 clean corners.") { $0.cleanCorners >= 500 },
        .init(id: "roads5", name: "Road Scholar", icon: "map.fill", how: "Set a best on 5 different roads.") { $0.bests.count >= 5 },
        .init(id: "pro", name: "Pro License", icon: "rosette", how: "Reach Pro level.") { $0.xp >= 8_000 },
    ]
}

@MainActor
@Observable
final class ApexStore {
    static let shared = ApexStore()
    static let trialRuns = 3
    private(set) var profile: ApexProfile
    private let key = "apexProfile"

    init() {
        profile = (UserDefaults.standard.data(forKey: key)).flatMap { try? JSONDecoder().decode(ApexProfile.self, from: $0) } ?? ApexProfile()
    }

    /// Premium, or one of the first free runs.
    var isUnlocked: Bool { Premium.isActive || profile.runs < Self.trialRuns }

    func finish(route: String, session: ApexSession, hairpinsClean: Int) -> ApexProfile.Outcome {
        let o = profile.finish(route: route, session: session, hairpinsClean: hairpinsClean)
        if let d = try? JSONEncoder().encode(profile) { UserDefaults.standard.set(d, forKey: key) }
        return o
    }
}

/// What pros do, matched to your habits.
enum ProTips {
    struct Tip: Identifiable, Hashable { var id: String { title }; var title: String; var body: String; var icon: String }

    static let library: [CornerCoachNote.Verdict: [Tip]] = [
        .lateBrake: [
            Tip(title: "Brake in a straight line", body: "Pros do their heavy braking while the wheels are straight, then ease off the pedal as they start to turn. Pick a brake marker (a sign, a driveway) and hit it every time.", icon: "arrow.down.to.line"),
            Tip(title: "Eyes up, earlier", body: "Late braking usually starts with late looking. Look as far through the corner as you can see, and you'll judge the entry speed sooner.", icon: "eye"),
        ],
        .earlyThrottle: [
            Tip(title: "Patience at the apex", body: "Instructors say: slow in, fast out. Wait until you can see the exit and start unwinding the wheel, then squeeze the throttle. If you have to lift mid-corner, you went early.", icon: "hourglass"),
            Tip(title: "Late apex on blind corners", body: "Turning in a bit later keeps you on your side of the road and shows you the exit before you commit. It's how pros drive public roads.", icon: "point.topleft.down.to.point.bottomright.curvepath"),
        ],
        .coasting: [
            Tip(title: "Maintenance throttle", body: "A touch of throttle through the middle keeps the car balanced and settled. Coasting lets weight drift forward and makes the car feel nervous.", icon: "gauge.with.dots.needle.33percent"),
        ],
        .good: [
            Tip(title: "Smooth is fast", body: "Every input, from brake to steering to throttle, should be one smooth motion. If a passenger's coffee wouldn't spill, you're doing it right.", icon: "cup.and.saucer"),
            Tip(title: "Same line, every time", body: "Consistency beats heroics. Pros nail the same brake point and line lap after lap. Your clean streak is that consistency.", icon: "repeat"),
        ],
    ]

    /// Tips for the habits that show up most in these notes, worst first.
    static func forHabits(_ notes: [CornerCoachNote]) -> [Tip] {
        let order: [CornerCoachNote.Verdict] = [.lateBrake, .earlyThrottle, .coasting]
            .filter { v in notes.contains { $0.verdict == v } }
            .sorted { a, b in notes.filter { $0.verdict == a }.count > notes.filter { $0.verdict == b }.count }
        var out = order.flatMap { library[$0] ?? [] }
        out += library[.good] ?? []
        return Array(out.prefix(4))
    }
}
