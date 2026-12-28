import BackgroundTasks
import CoreLocation
import Observation
import SwiftUI
import UserNotifications

/// Roads you asked to watch. The app checks Caltrans closures and chain
/// controls for them when it opens and in the background (iOS decides how
/// often, usually every few hours), and sends a notification for anything new.
@MainActor
@Observable
final class RoadWatch {
    static let shared = RoadWatch()
    static let taskID = "com.axstrod.SpeedWatch.roadwatch"

    struct Watched: Codable, Identifiable, Hashable {
        var id: String
        var name: String
        /// [lat, lng] pairs, thinned to at most ~150 points.
        var line: [[Double]]
        var coordinates: [CLLocationCoordinate2D] { line.map { .init(latitude: $0[0], longitude: $0[1]) } }
    }

    private(set) var roads: [Watched] = []
    /// Live alerts by road id from the last check.
    private(set) var current: [String: [String]] = [:]
    private(set) var lastChecked: Date?
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let d = defaults.data(forKey: "watchedRoads"), let r = try? JSONDecoder().decode([Watched].self, from: d) { roads = r }
    }

    func isWatched(_ id: String) -> Bool { roads.contains { $0.id == id } }

    func toggle(id: String, name: String, line: [CLLocationCoordinate2D]) async {
        if isWatched(id) {
            roads.removeAll { $0.id == id }
            current[id] = nil
        } else {
            roads.append(Watched(id: id, name: name, line: Self.thin(line, to: 150).map { [$0.latitude, $0.longitude] }))
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        }
        save()
        Self.schedule()
        if !roads.isEmpty { await check(notify: false) }
    }

    func remove(_ id: String) { roads.removeAll { $0.id == id }; current[id] = nil; save() }

    private func save() {
        if let d = try? JSONEncoder().encode(roads) { defaults.set(d, forKey: "watchedRoads") }
    }

    /// Checks every watched road; notifies only for alerts not seen before.
    func check(notify: Bool = true) async {
        guard !roads.isEmpty else { return }
        var seen = Set(defaults.stringArray(forKey: "watchedRoadSeen") ?? [])
        var stillLive = Set<String>()
        for r in roads {
            let (checked, items) = await ConditionsService.shared.alerts(for: r.coordinates)
            guard checked || !items.isEmpty else {
                current[r.id] = nil
                stillLive.formUnion(seen.filter { $0.hasPrefix("\(r.id)|") })   // unknown, not cleared
                continue
            }
            current[r.id] = items
            for text in items {
                let key = "\(r.id)|\(text)"
                stillLive.insert(key)
                if !seen.contains(key) {
                    seen.insert(key)
                    if notify { Self.post(title: r.name, body: text) }
                }
            }
        }
        // Forget cleared alerts so a closure that comes back notifies again.
        defaults.set(Array(seen.intersection(stillLive)), forKey: "watchedRoadSeen")
        lastChecked = Date()
        print("SpeedWatch ROADWATCH roads=\(roads.count) alerts=\(current.values.reduce(0) { $0 + $1.count })"); fflush(stdout)
    }

    nonisolated static func post(title: String, body: String) {
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = body
        c.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil))
    }

    /// Asks iOS for the next background check (no sooner than an hour).
    nonisolated static func schedule() {
        let r = BGAppRefreshTaskRequest(identifier: taskID)
        r.earliestBeginDate = Date(timeIntervalSinceNow: 3600)
        try? BGTaskScheduler.shared.submit(r)
    }

    nonisolated static func thin(_ line: [CLLocationCoordinate2D], to n: Int) -> [CLLocationCoordinate2D] {
        guard line.count > n, n > 1 else { return line }
        let step = Double(line.count - 1) / Double(n - 1)
        return (0..<n).map { line[Int((Double($0) * step).rounded())] }
    }
}

/// You > Watched roads.
struct WatchedRoadsView: View {
    @State private var watch = RoadWatch.shared

    var body: some View {
        List {
            if watch.roads.isEmpty {
                Text("Open any road and tap \"Alert me about closures and chain controls\". We'll check Caltrans for it and send a notification if something changes.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            ForEach(watch.roads) { r in
                VStack(alignment: .leading, spacing: 4) {
                    Text(r.name).font(.headline)
                    let items = watch.current[r.id] ?? []
                    if watch.current[r.id] == nil {
                        Label("Couldn't check Caltrans yet", systemImage: "questionmark.circle").font(.caption).foregroundStyle(.secondary)
                    } else if items.isEmpty {
                        Label("No closures or chain controls", systemImage: "checkmark.circle").font(.caption).foregroundStyle(.green)
                    }
                    ForEach(items, id: \.self) { Label($0, systemImage: "exclamationmark.octagon.fill").font(.caption).foregroundStyle(.red) }
                }
            }
            .onDelete { idx in idx.map { watch.roads[$0].id }.forEach(watch.remove) }
            if let t = watch.lastChecked {
                Text("Checked \(t.formatted(date: .omitted, time: .shortened)). Caltrans lane closures (Bay Area and Central Coast) and chain controls (Sierra routes).")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
        .appBackground()
        .navigationTitle("Watched roads")
        .refreshable { await watch.check(notify: false) }
        .task { await watch.check(notify: false) }
    }
}
