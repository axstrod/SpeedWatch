import Foundation
import Observation
import SwiftUI

/// One row of a route's smoothness leaderboard (server function `leaderboard`).
struct LeaderboardRow: Codable, Hashable, Identifiable {
    var handle: String
    var car: String?
    var smoothness: Int
    var runs: Int
    var bestAt: Date
    var isMe: Bool
    var id: String { handle }
    enum CodingKeys: String, CodingKey {
        case handle, car, smoothness, runs, bestAt = "best_at", isMe = "is_me"
    }
}

/// A smoothness score waiting to be posted (no signal, or not signed in yet).
struct PendingScore: Codable, Hashable {
    var routeID: String
    var smoothness: Int
    var corners: Int
    var at: Date
}

/// Smoothness leaderboards for the built-in routes. Ranks how smoothly you
/// drive (motion sensor), never time or speed: a run with any over-limit alert
/// doesn't count, here and on the server.
@MainActor
@Observable
final class Leaderboards {
    static let shared = Leaderboards()
    static let postKey = "postSmoothScores"
    /// Posting is on unless turned off in You › Settings.
    static var posting: Bool { UserDefaults.standard.object(forKey: postKey) as? Bool ?? true }

    enum Period: String, CaseIterable, Identifiable {
        case season, allTime
        var id: Self { self }
        var title: String { self == .season ? Challenges.Season.current.name : "All time" }
        var since: Date? { self == .season ? Challenges.Season.current.start : nil }
    }

    enum Eligibility: Equatable {
        case ok
        case notARoute, noSmoothness, speedAlert, tooFewCorners
        var reason: String {
            switch self {
            case .ok: "Counts for the leaderboard."
            case .notARoute: "Only the built-in Twisties routes have leaderboards."
            case .noSmoothness: "No smoothness score (needs a phone in a mount and motion data)."
            case .speedAlert: "A speed alert on this run, so it doesn't count. Smooth beats fast."
            case .tooFewCorners: "Fewer than 3 scored corners."
            }
        }
    }

    private(set) var rows: [String: [LeaderboardRow]] = [:]
    private(set) var unavailable = false   // server not set up yet (migration 0007 not run)
    private(set) var lastPostResult: String?
    private(set) var pending: [PendingScore]

    private let api: Supabase
    private let pendingURL: URL? = try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                                appropriateFor: nil, create: true)
        .appendingPathComponent("pending-scores.json")

    init(api: Supabase = .shared) {
        self.api = api
        pending = []
        if let u = pendingURL, let d = try? Data(contentsOf: u), let p = try? JSONDecoder().decode([PendingScore].self, from: d) {
            pending = p
        }
    }

    nonisolated static func eligibility(_ r: RunRecord) -> Eligibility {
        guard r.templateID != nil else { return .notARoute }
        guard r.overLimitAlerts == 0 else { return .speedAlert }
        guard let s = r.smoothness, (0...100).contains(s) else { return .noSmoothness }
        guard (r.cornerScores?.count ?? 0) >= 3 else { return .tooFewCorners }
        return .ok
    }

    nonisolated static func key(_ route: String, _ p: Period) -> String { "\(route)|\(p.rawValue)" }

    func rows(for route: String, period: Period) -> [LeaderboardRow]? { rows[Self.key(route, period)] }

    func load(route: String, period: Period) async {
        do {
            try await Community.shared.ensureSignedIn()
            var body: [String: Any] = ["p_route": route]
            if let since = period.since { body["p_since"] = ISO8601DateFormatter().string(from: since) }
            let data = try await api.rest("rpc/leaderboard", method: "POST", json: body)
            rows[Self.key(route, period)] = try Community.decoder.decode([LeaderboardRow].self, from: data)
            unavailable = false
        } catch SupabaseError.http(let code, _) where code == 404 {
            unavailable = true
        } catch {
            print("SpeedWatch LEADERBOARD error \(error)"); fflush(stdout)
        }
    }

    /// Called at the end of every run. Queues the score and tries to post.
    func submit(_ r: RunRecord) {
        guard Self.posting, Self.eligibility(r) == .ok, let id = r.templateID, let s = r.smoothness else { return }
        pending.append(PendingScore(routeID: id, smoothness: s, corners: r.cornerScores?.count ?? r.corners, at: r.end))
        savePending()
        Task { await flush() }
    }

    /// Posts queued scores. Needs a handle (scores show under it).
    func flush() async {
        guard !pending.isEmpty else { return }
        do {
            try await Community.shared.ensureSignedIn()
            guard Community.shared.profile != nil else { lastPostResult = "Pick a handle in You › Community to post scores."; return }
            while let p = pending.first {
                _ = try await api.rest("rpc/submit_run_score", method: "POST", json: [
                    "p_route": p.routeID, "p_smoothness": p.smoothness, "p_corners": p.corners, "p_over_limit": 0,
                ])
                pending.removeFirst()
                savePending()
                lastPostResult = "Posted: smoothness \(p.smoothness)."
            }
        } catch SupabaseError.http(let code, let msg) where code >= 400 && code < 500 && code != 404 && code != 401 {
            // Refused for good (rules above): drop it so the queue doesn't jam.
            if !pending.isEmpty { pending.removeFirst(); savePending() }
            lastPostResult = "Not posted: \(msg)"
        } catch {
            lastPostResult = "Saved; will post when there's signal."
        }
    }

    private func savePending() {
        guard let u = pendingURL, let d = try? JSONEncoder().encode(pending) else { return }
        try? d.write(to: u, options: .atomic)
    }
}

/// Briefing section: the route's smoothness leaderboard.
struct LeaderboardSection: View {
    let route: SavedRoute
    @State private var boards = Leaderboards.shared
    @State private var period: Leaderboards.Period = .season

    var body: some View {
        if let id = route.templateID {
            Section {
                Picker("Period", selection: $period) {
                    ForEach(Leaderboards.Period.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                if boards.unavailable {
                    Text("Leaderboards switch on once the server update is in. Your smooth runs are saved and will post then.")
                        .font(.footnote).foregroundStyle(.secondary)
                } else if let rows = boards.rows(for: id, period: period) {
                    if rows.isEmpty {
                        Text("Nobody yet. Drive it smoothly and take the top spot.").foregroundStyle(.secondary)
                    }
                    ForEach(Array(rows.prefix(10).enumerated()), id: \.element.id) { i, r in
                        LeaderboardRowView(rank: i + 1, row: r)
                            .reportOrBlock(handle: r.handle, isMe: r.isMe) { await boards.load(route: id, period: period) }
                    }
                    if let me = rows.firstIndex(where: \.isMe), me >= 10 {
                        LeaderboardRowView(rank: me + 1, row: rows[me])
                    }
                } else {
                    HStack { ProgressView(); Text("Loading…").foregroundStyle(.secondary) }
                }
            } header: {
                Text("Smoothest drivers")
            } footer: {
                Text("Ranked by smoothness from the motion sensor, never by time or speed. Runs with a speed alert don't count. Touch and hold a name to report or block.")
            }
            .task(id: period) { await boards.load(route: id, period: period) }
        }
    }
}

struct LeaderboardRowView: View {
    let rank: Int
    let row: LeaderboardRow
    var body: some View {
        HStack(spacing: 12) {
            Text("\(rank)").font(Theme.instrument(17, weight: .bold))
                .foregroundStyle(rank <= 3 ? Theme.accent : .secondary)
                .frame(width: 30)
            VStack(alignment: .leading, spacing: 1) {
                HandleMenu(handle: row.handle) { Text("@\(row.handle)" + (row.isMe ? " (you)" : "")).font(.subheadline.weight(row.isMe ? .bold : .regular)) }
                if let car = row.car, !car.isEmpty { Text(car).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer()
            Text("\(row.smoothness)").font(Theme.instrument(20, weight: .bold))
                .foregroundStyle(SmoothnessPanel.color(row.smoothness))
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Rank \(rank), \(row.handle), smoothness \(row.smoothness)")
    }
}
