import Foundation
import Observation
import SwiftUI

/// Drives with friends: a weekly club leaderboard of miles, drives and time
/// behind the wheel (never speeds, never positions), and "<handle> started
/// driving" alerts for people in your clubs. Both are opt-in.
///
/// Friend alerts arrive while SpeedWatch is open or refreshing in the
/// background. Instant push with the app closed needs Apple push
/// notifications, which come with the paid developer account.
@MainActor
@Observable
final class CrewDrives {
    static let shared = CrewDrives()

    struct BoardRow: Codable, Identifiable, Hashable {
        var userID: UUID
        var handle: String
        var car: String?
        var miles: Double
        var drives: Int
        var seconds: Int
        var id: UUID { userID }
        enum CodingKeys: String, CodingKey { case handle, car, miles, drives, seconds, userID = "user_id" }
    }
    struct DrivingNow: Codable, Hashable {
        var userID: UUID
        var handle: String
        var car: String?
        var startedAt: Date
        enum CodingKeys: String, CodingKey { case handle, car, userID = "user_id", startedAt = "started_at" }
    }

    var shareWeekly: Bool { didSet { UserDefaults.standard.set(shareWeekly, forKey: "crewShareWeekly"); if shareWeekly { Task { await uploadWeek() } } } }
    var announceStarts: Bool { didSet { UserDefaults.standard.set(announceStarts, forKey: "crewAnnounceStarts") } }
    var friendAlerts: Bool { didSet { UserDefaults.standard.set(friendAlerts, forKey: "crewFriendAlerts"); if friendAlerts { DriveNotifier.requestPermission() } } }
    private(set) var unavailable = false
    private(set) var drivingNow: [DrivingNow] = []
    @ObservationIgnored private var seen: [UUID: Date] = [:]

    init() {
        let d = UserDefaults.standard
        shareWeekly = d.bool(forKey: "crewShareWeekly")
        announceStarts = d.bool(forKey: "crewAnnounceStarts")
        friendAlerts = d.object(forKey: "crewFriendAlerts") as? Bool ?? true
    }

    var api: Supabase { .shared }

    // MARK: Week totals

    /// Monday of the week containing `date`, as yyyy-MM-dd (the server's week key).
    nonisolated static func weekStart(_ date: Date, calendar: Calendar = .current) -> String {
        var cal = calendar
        cal.firstWeekday = 2
        let start = cal.dateInterval(of: .weekOfYear, for: date)?.start ?? date
        let f = DateFormatter()
        f.calendar = cal; f.timeZone = cal.timeZone; f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        return f.string(from: start)
    }

    nonisolated static func totals(_ trips: [TripRecord], week: String, calendar: Calendar = .current) -> (miles: Double, drives: Int, seconds: Int) {
        let inWeek = trips.filter { weekStart($0.start, calendar: calendar) == week && $0.kind != .aircraft }
        return ((inWeek.reduce(0) { $0 + $1.miles } * 10).rounded() / 10, inWeek.count,
                Int(inWeek.reduce(0) { $0 + ($1.movingSeconds ?? $1.duration) }))
    }

    /// Sends this week's totals (only when sharing is on and you have a handle).
    func uploadWeek() async {
        guard shareWeekly else { return }
        do {
            try await Community.shared.ensureSignedIn()
            guard Community.shared.profile != nil else { return }
            let week = Self.weekStart(.now)
            let t = Self.totals(HistoryStore.shared.trips, week: week)
            let row: [String: Any] = ["week_start": week, "miles": min(t.miles, 10_000), "drives": min(t.drives, 1000),
                                      "seconds": min(t.seconds, 604_800)]
            _ = try await api.rest("drive_weeks?on_conflict=user_id,week_start", method: "POST", json: row,
                                   prefer: "resolution=merge-duplicates,return=minimal")
            unavailable = false
        } catch SupabaseError.http(let code, _) where code == 404 {
            unavailable = true
        } catch {}
    }

    func board(_ club: Club, week: String = CrewDrives.weekStart(.now)) async -> [BoardRow] {
        do {
            try await Community.shared.ensureSignedIn()
            let data = try await api.rest("rpc/club_drive_board", method: "POST", json: ["p_club": club.id.uuidString, "p_week": week])
            unavailable = false
            return try Community.decoder.decode([BoardRow].self, from: data)
        } catch SupabaseError.http(let code, _) where code == 404 {
            unavailable = true
        } catch {}
        return []
    }

    // MARK: Started-driving alerts

    func pingStart() async {
        guard announceStarts else { return }
        do {
            try await Community.shared.ensureSignedIn()
            guard Community.shared.profile != nil else { return }
            _ = try await api.rest("rpc/drive_started", method: "POST", json: [String: Any]())
        } catch {}
    }

    func pingEnd() async {
        guard announceStarts else { return }
        _ = try? await api.rest("rpc/drive_ended", method: "POST", json: [String: Any]())
    }

    /// Checks who in your clubs started driving; notifies once per drive.
    func poll() async {
        guard api.isSignedIn else { return }
        try? await Community.shared.ensureSignedIn()
        guard Community.shared.profile != nil else { return }
        guard let data = try? await api.rest("rpc/crew_driving_now", method: "POST", json: [String: Any]()),
              let rows = try? Community.decoder.decode([DrivingNow].self, from: data) else { return }
        drivingNow = rows
        let fresh = Self.newStarts(rows, seen: seen)
        for r in rows { seen[r.userID] = r.startedAt }
        if friendAlerts { for r in fresh { DriveNotifier.friendStarted(handle: r.handle, car: r.car) } }
    }

    /// Drives not alerted yet (a new start time for that person).
    nonisolated static func newStarts(_ rows: [DrivingNow], seen: [UUID: Date]) -> [DrivingNow] {
        rows.filter { r in seen[r.userID].map { $0 < r.startedAt } ?? true }
    }
}

/// A club's weekly drive board: miles, drives and wheel time.
struct ClubDriveBoard: View {
    let club: Club
    @State private var crew = CrewDrives.shared
    @State private var rows: [CrewDrives.BoardRow] = []
    @State private var loading = true

    var body: some View {
        Section {
            Toggle("Put my weekly drives on club boards", isOn: $crew.shareWeekly)
                .accessibilityIdentifier("crewShareWeekly")
            Toggle("Tell my clubs when I start driving", isOn: $crew.announceStarts)
                .disabled(AgeCheck.shared.isMinor)   // 18 and older
            Toggle("Alert me when club friends start driving", isOn: $crew.friendAlerts)
            if crew.unavailable {
                Text("Switches on once the server update is in.").font(.caption).foregroundStyle(.secondary)
            } else if loading {
                ProgressView()
            } else if rows.isEmpty {
                Text("No drives on the board yet this week.").foregroundStyle(.secondary)
            } else {
                ForEach(Array(rows.enumerated()), id: \.element.id) { i, r in
                    HStack {
                        Text("\(i + 1)").font(.headline.monospacedDigit()).frame(width: 26)
                            .foregroundStyle(i == 0 ? Theme.accent : .secondary)
                        VStack(alignment: .leading) {
                            HandleMenu(handle: r.handle, user: r.userID) { Text(r.handle).font(.headline) }
                            Text("\(r.drives) drive\(r.drives == 1 ? "" : "s") · \(TripClusterStats.clock(Double(r.seconds))) behind the wheel"
                                 + (r.car.map { " · \($0)" } ?? ""))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(String(format: "%.1f mi", r.miles)).font(.headline.monospacedDigit())
                        if crew.drivingNow.contains(where: { $0.userID == r.userID }) {
                            Image(systemName: "steeringwheel").foregroundStyle(.green).accessibilityLabel("Driving now")
                        }
                    }
                }
            }
        } header: {
            Text("This week's drives")
        } footer: {
            Text("Ranks miles driven this week (Monday to Sunday). Only totals are shared with members of your clubs: no routes, places, times of day or speeds.")
        }
        .task {
            await crew.uploadWeek()
            rows = await crew.board(club)
            await crew.poll()
            loading = false
        }
    }
}
