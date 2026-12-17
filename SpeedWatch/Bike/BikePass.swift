import Foundation
import Observation
import SwiftUI

/// Bike subscriptions. Trail Pass ($3.99/mo): one random local-knowledge trail unlocked each week,
/// kept forever. All Access ($7.99/mo): every trail. Free trails are always open.
/// Until App Store subscriptions exist (paid developer account), the tier is a preview switch.
@MainActor
@Observable
final class BikePass {
    enum Tier: String, CaseIterable, Identifiable {
        case none, trailPass, allAccess
        var id: Self { self }
        var title: String {
            switch self {
            case .none: "Free"
            case .trailPass: "Trail Pass"
            case .allAccess: "All Access"
            }
        }
        var price: String {
            switch self {
            case .none: "$0"
            case .trailPass: "$3.99/mo"
            case .allAccess: "$7.99/mo"
            }
        }
        var pitch: String {
            switch self {
            case .none: "Legal trails, fire roads and the well-known lines."
            case .trailPass: "A new local-knowledge trail unlocked every week. Keep every one you unlock. Ride coach included."
            case .allAccess: "Every trail on the map, locals-only lines included. Ride coach included."
            }
        }
    }

    static let shared = BikePass(freeForAll: Premium.launchFree)
    private let defaults: UserDefaults
    /// Launch-free App Store build: every trail is open, no plans shown.
    let freeForAll: Bool
    private(set) var tier: Tier
    private(set) var unlocked: Set<String>
    private(set) var lastUnlock: String?        // ISO week key, e.g. "2026-W50"
    /// The trail unlocked by the latest weekly drop (for the "new this week" banner).
    private(set) var newThisWeek: String?

    init(defaults: UserDefaults = .standard, freeForAll: Bool = false) {
        self.defaults = defaults
        self.freeForAll = freeForAll
        tier = Tier(rawValue: defaults.string(forKey: "bikePassTier") ?? "") ?? .none
        unlocked = Set(defaults.stringArray(forKey: "bikeUnlocked") ?? [])
        lastUnlock = defaults.string(forKey: "bikeLastUnlockWeek")
        newThisWeek = defaults.string(forKey: "bikeNewThisWeek")
    }

    func setTier(_ t: Tier) {
        tier = t
        defaults.set(t.rawValue, forKey: "bikePassTier")
    }

    func isUnlocked(_ t: BikeTrail) -> Bool { freeForAll || !t.isPremium || tier == .allAccess || unlocked.contains(t.id) }

    func name(_ t: BikeTrail) -> String { isUnlocked(t) ? t.name : "Locals-only trail" }

    static func weekKey(_ d: Date, calendar: Calendar = Calendar(identifier: .iso8601)) -> String {
        let c = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: d)
        return String(format: "%04d-W%02d", c.yearForWeekOfYear ?? 0, c.weekOfYear ?? 0)
    }

    /// Trail Pass: once per week, unlock one random premium trail the rider doesn't have yet.
    @discardableResult
    func weeklyDrop(trails: [BikeTrail], now: Date = Date(), pick: ([BikeTrail]) -> BikeTrail? = { $0.randomElement() }) -> BikeTrail? {
        guard tier == .trailPass else { return nil }
        let key = Self.weekKey(now)
        guard lastUnlock != key else { return nil }
        let locked = trails.filter { $0.isPremium && $0.kind != .connector && !unlocked.contains($0.id) }
        guard let t = pick(locked) else { return nil }
        unlocked.insert(t.id)
        lastUnlock = key
        newThisWeek = t.id
        defaults.set(Array(unlocked), forKey: "bikeUnlocked")
        defaults.set(key, forKey: "bikeLastUnlockWeek")
        defaults.set(t.id, forKey: "bikeNewThisWeek")
        return t
    }
}

/// Shown instead of a locked trail's page.
struct BikeLockedView: View {
    let trail: BikeTrail
    @State private var pass = BikePass.shared
    @State private var store = BikeStore.shared

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Locals-only trail", systemImage: "lock.fill").font(.title3.weight(.bold))
                    Text("This one's local knowledge. Ride at your own risk, be chill with hikers and leave no trace.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    HStack(spacing: 14) {
                        Label(trail.area, systemImage: "mappin.and.ellipse")
                        if let s = trail.steepness { Label("Steep \(s)/5", systemImage: "arrow.down.right") }
                    }
                    .font(.caption).foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            }
            BikePassPicker()
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .appBackground()
        .navigationTitle("Locked")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: pass.tier) { pass.weeklyDrop(trails: store.network.trails) }
    }
}

struct BikePassPicker: View {
    @State private var pass = BikePass.shared
    @State private var store = BikeStore.shared

    var body: some View {
        if !pass.freeForAll { plans }
    }

    private var plans: some View {
        Section {
            ForEach(BikePass.Tier.allCases) { t in
                Button { pass.setTier(t); pass.weeklyDrop(trails: store.network.trails) } label: {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(t.title) · \(t.price)").font(.subheadline.weight(.semibold))
                            Text(t.pitch).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if pass.tier == t { Image(systemName: "checkmark.circle.fill").foregroundStyle(.orange) }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("bikePass-\(t.rawValue)")
            }
        } header: {
            Text("Bike plans")
        } footer: {
            Text("Preview: subscriptions go live with the App Store version. \(store.network.trails.filter { $0.isPremium && pass.isUnlocked($0) }.count) of \(store.network.trails.filter(\.isPremium).count) locals-only trails unlocked.")
        }
    }
}
