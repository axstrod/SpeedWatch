import Foundation
import Observation
import SwiftUI

/// Badges and seasonal challenges, earned from runs on this phone. None of
/// them reward speed: they reward smoothness, clean runs, variety and showing
/// up. "Conquer the map" badges stay on the coverage screen and are counted here.
@MainActor
@Observable
final class Challenges {
    static let shared = Challenges()

    /// Seasons run with the calendar: winter is Dec–Feb, and so on.
    struct Season: Equatable {
        var name: String
        var start: Date
        var end: Date

        static var current: Season { season(containing: Date()) }

        static func season(containing d: Date, calendar: Calendar = .current) -> Season {
            let y = calendar.component(.year, from: d), m = calendar.component(.month, from: d)
            func date(_ y: Int, _ m: Int) -> Date { calendar.date(from: DateComponents(year: y, month: m, day: 1))! }
            switch m {
            case 12: return Season(name: "Winter \(y)–\(String(y + 1).suffix(2))", start: date(y, 12), end: date(y + 1, 3))
            case 1, 2: return Season(name: "Winter \(y - 1)–\(String(y).suffix(2))", start: date(y - 1, 12), end: date(y, 3))
            case 3...5: return Season(name: "Spring \(y)", start: date(y, 3), end: date(y, 6))
            case 6...8: return Season(name: "Summer \(y)", start: date(y, 6), end: date(y, 9))
            default: return Season(name: "Fall \(y)", start: date(y, 9), end: date(y, 12))
            }
        }

        func contains(_ d: Date) -> Bool { d >= start && d < end }
        var daysLeft: Int { max(0, Calendar.current.dateComponents([.day], from: Date(), to: end).day ?? 0) }
    }

    struct Item: Identifiable, Hashable {
        let id: String
        let title: String
        let detail: String
        let icon: String
        let progress: Double          // 0…1
        var earned: Bool { progress >= 1 }
        var badge: CoverageBadge { CoverageBadge(id: id, title: title, detail: detail, icon: icon, earned: earned, progress: progress) }
    }

    /// Badges earned for the first time by the latest run (shown after it).
    private(set) var newlyEarned: [Item] = []
    private let earnedKey = "earnedBadges"
    private var earnedIDs: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: earnedKey) ?? []) }
        set { UserDefaults.standard.set(Array(newValue), forKey: earnedKey) }
    }

    // MARK: Rules (pure, unit-tested)

    nonisolated static func badges(runs: [RunRecord], routeCount: Int) -> [Item] {
        let n = runs.count
        let clean = runs.filter { $0.overLimitAlerts == 0 && $0.missedTurns == 0 }.count
        let best = runs.compactMap(\.smoothness).max() ?? 0
        let routes = Set(runs.compactMap(\.templateID)).count
        let corners = runs.reduce(0) { $0 + $1.corners }
        let golden = runs.filter(isGoldenHour).count
        func ratio(_ a: Int, _ b: Int) -> Double { min(1, Double(a) / Double(max(1, b))) }
        return [
            Item(id: "run1", title: "First Run", detail: "Finish a run", icon: "flag.checkered", progress: ratio(n, 1)),
            Item(id: "run10", title: "Regular", detail: "10 runs", icon: "repeat", progress: ratio(n, 10)),
            Item(id: "run50", title: "Devoted", detail: "50 runs", icon: "flame.fill", progress: ratio(n, 50)),
            Item(id: "silk", title: "Silk", detail: "Smoothness 85+ on a run", icon: "wind", progress: min(1, Double(best) / 85)),
            Item(id: "glass", title: "Glass", detail: "Smoothness 92+ on a run", icon: "drop.fill", progress: min(1, Double(best) / 92)),
            Item(id: "clean10", title: "Clean Sheet", detail: "10 runs, no speed alerts or missed turns", icon: "checkmark.seal.fill", progress: ratio(clean, 10)),
            Item(id: "routes5", title: "Explorer", detail: "Run 5 different routes", icon: "map.fill", progress: ratio(routes, 5)),
            Item(id: "routesAll", title: "Every Twisty", detail: "Run every built-in route", icon: "crown.fill", progress: ratio(routes, routeCount)),
            Item(id: "corners1k", title: "1,000 Corners", detail: "Corners across all runs", icon: "arrow.triangle.turn.up.right.diamond.fill", progress: ratio(corners, 1000)),
            Item(id: "golden3", title: "Golden Hour", detail: "3 runs in the hour before sunset", icon: "sun.horizon.fill", progress: ratio(golden, 3)),
        ]
    }

    nonisolated static func seasonal(runs: [RunRecord], season: Season) -> [Item] {
        let rs = runs.filter { season.contains($0.start) }
        let routes = Set(rs.compactMap(\.templateID)).count
        let smooth = rs.filter { ($0.smoothness ?? 0) >= 85 && $0.overLimitAlerts == 0 }.count
        let golden = rs.filter(isGoldenHour).count
        let clean = rs.filter { $0.overLimitAlerts == 0 }.count
        func ratio(_ a: Int, _ b: Int) -> Double { min(1, Double(a) / Double(max(1, b))) }
        return [
            Item(id: "s-roads", title: "Road Tour", detail: "5 different routes this season", icon: "point.topleft.down.to.point.bottomright.curvepath", progress: ratio(routes, 5)),
            Item(id: "s-smooth", title: "Smooth Operator", detail: "3 runs at 85+ smoothness", icon: "waveform.path.ecg", progress: ratio(smooth, 3)),
            Item(id: "s-golden", title: "Golden Hour Series", detail: "3 golden-hour runs", icon: "sun.horizon.fill", progress: ratio(golden, 3)),
            Item(id: "s-clean", title: "Clean Season", detail: "10 runs with no speed alerts", icon: "checkmark.shield.fill", progress: ratio(clean, 10)),
        ]
    }

    /// Started in the hour before sunset at the run's start.
    nonisolated static func isGoldenHour(_ r: RunRecord) -> Bool {
        guard let p = r.path.first, p.count >= 2,
              let w = GoldenHour.windows(on: r.start, lat: p[0], lng: p[1]).evening else { return false }
        return r.start >= w.start && r.start <= w.end
    }

    // MARK: Live

    var badges: [Item] { Self.badges(runs: RunStore.shared.records, routeCount: RouteTemplates.all.count) }
    var seasonal: [Item] { Self.seasonal(runs: RunStore.shared.records, season: .current) }

    /// After each run: which badges are new.
    func runFinished(_ r: RunRecord) {
        let seasonID = Season.current.name
        let all = badges + seasonal.map { Item(id: "\(seasonID)-\($0.id)", title: $0.title, detail: $0.detail, icon: $0.icon, progress: $0.progress) }
        var known = earnedIDs
        newlyEarned = all.filter { $0.earned && !known.contains($0.id) }
        for b in newlyEarned { known.insert(b.id) }
        earnedIDs = known
        for b in newlyEarned { print("SpeedWatch BADGE \(b.title)"); fflush(stdout) }
    }
}

/// Garage › Badges and challenges.
struct ChallengesScreen: View {
    @State private var challenges = Challenges.shared
    private let columns = [GridItem(.adaptive(minimum: 100), spacing: 12)]

    var body: some View {
        let season = Challenges.Season.current
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(season.name.uppercased()).font(Theme.label(.caption)).foregroundStyle(Theme.accent)
                    Text("Season challenges").font(.title2.weight(.bold))
                    Text("\(season.daysLeft) days left. Progress resets next season; earned ones stay in your trophy case.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                LazyVGrid(columns: columns, spacing: 16) {
                    ForEach(challenges.seasonal) { BadgeTile(badge: $0.badge) }
                }
                Divider()
                Text("Badges").font(.title2.weight(.bold))
                LazyVGrid(columns: columns, spacing: 16) {
                    ForEach(challenges.badges) { BadgeTile(badge: $0.badge) }
                }
                NavigationLink(value: CoverageDestination()) {
                    Label("Conquer the map badges: \(CoverageStore.shared.badges.filter(\.earned).count) of \(CoverageStore.shared.badges.count)",
                          systemImage: "map")
                }
                Text("Nothing here rewards speed. A speed alert on a run doesn't take a badge away, but it never counts toward smoothness or clean-run ones.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding()
        }
        .appBackground()
        .navigationTitle("Badges")
        .navigationDestination(for: CoverageDestination.self) { _ in CoverageScreen() }
    }
}

/// Run summary strip: badges this run just earned.
struct NewBadgesPanel: View {
    let items: [Challenges.Item]
    var body: some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Label("New badge\(items.count == 1 ? "" : "s")", systemImage: "rosette").font(.headline)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(items) { BadgeTile(badge: $0.badge).frame(width: 110) }
                    }
                }
            }
            .padding(16)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 18))
        }
    }
}
