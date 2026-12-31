import SwiftUI

/// Everything Premium unlocks (John's list, 2026-12-20, plus what was already
/// marked Premium in the app). One list, used by the locked screens, the
/// welcome page and You.
enum PremiumFeature: String, CaseIterable, Identifiable {
    case ask, moods, courses, coach, apex, obd, trips, picker, ghost, bikes
    var id: Self { self }

    var title: String {
        switch self {
        case .ask: "Describe your drive"
        case .moods: "All roads by mood"
        case .courses: "More custom drives"
        case .coach: "Cornering coach"
        case .apex: "Apex coach"
        case .obd: "OBD-II link"
        case .trips: "Road trip planner"
        case .picker: "What kind of drive?"
        case .ghost: "Ghost"
        case .bikes: "Bike trail rankings and locals-only trails"
        }
    }

    var blurb: String {
        switch self {
        case .ask: "Say what you're after (\"fast and twisty, no traffic, at night\") and get roads that fit, checked against live conditions. Up to 60 AI answers every 30 days; after that your phone picks the roads."
        case .moods: "Backroads and scenic loops across the US, sorted by mood and distance, and the best ones near you for each car in your garage. Free shows five roads near you for each mood."
        case .courses: "Save as many of your own drives as you like, keep up to 50 published (10 new ones a day), and let others go for the course record. Free includes 3 saved drives and your first 3 published. Driving other people's is always free."
        case .coach: "Every corner of your runs graded: braking point, throttle and line, with trends across your runs."
        case .apex: "Combos, levels, personal bests and tips for smooth, clean corners on measured roads."
        case .obd: "Live RPM, throttle, boost and coolant from your car's OBD-II port, on your runs and drives."
        case .trips: "Plan trips across California on its best driving roads, with stops, legs and seasonal closures."
        case .picker: "Pick a mood and get measured roads near you that fit, with named pull-offs."
        case .ghost: "Replay your last drive on the same trip while you navigate."
        case .bikes: "Rank California's trails by switchbacks, steepness, descent and difficulty, plus every UCSC trail, the locals-only network, and a ride coach that calls the turns."
        }
    }

    var icon: String {
        switch self {
        case .ask: "text.bubble.fill"
        case .moods: "road.lanes.curved.right"
        case .courses: "mappin.and.ellipse"
        case .coach: "gauge.with.dots.needle.67percent"
        case .apex: "trophy.fill"
        case .obd: "engine.combustion"
        case .trips: "map.fill"
        case .picker: "wand.and.stars"
        case .ghost: "figure.walk.motion"
        case .bikes: "bicycle"
        }
    }
}

/// Wraps a Premium screen: the screen itself with Premium, the paywall without.
/// The content closure isn't even run for free users.
struct PremiumGate<Content: View>: View {
    let feature: PremiumFeature
    @ViewBuilder var content: () -> Content

    init(_ feature: PremiumFeature, @ViewBuilder content: @escaping () -> Content) {
        self.feature = feature; self.content = content
    }

    var body: some View {
        if Premium.isActive {
            content()
        } else {
            PaywallView(feature: feature)
        }
    }
}

/// The crown on entry points to Premium screens. Gone once you have it.
struct PremiumCrown: View {
    var body: some View {
        if !Premium.isActive {
            Image(systemName: "crown.fill").foregroundStyle(Theme.accent).accessibilityLabel("Premium")
        }
    }
}

/// The paywall as a sheet, for places with no screen to push onto.
struct PaywallSheet: View {
    var feature: PremiumFeature?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            PaywallView(feature: feature)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
        .onChange(of: Premium.isActive) { _, on in if on { dismiss() } }
    }
}

/// The offer: what it adds, the four plans with the App Store's own prices,
/// and everything Apple requires next to a buy button (length, price, renewal,
/// restore, terms and privacy).
struct PaywallView: View {
    var feature: PremiumFeature?
    @State private var store = PremiumStore.shared
    @State private var pick: PremiumPlan = .yearly
    @State private var managing = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                if store.isActive { owned }
                if store.plan != .lifetime { plans }
                features
                fine
            }
            .padding()
        }
        .appBackground()
        .navigationTitle("Premium")
        .navigationBarTitleDisplayMode(.inline)
        .manageSubscriptionsSheet(isPresented: $managing)
        .task {
            await store.loadProducts()
            if store.isActive, pick != .lifetime { pick = store.plan ?? pick }
        }
        .accessibilityIdentifier("premiumLocked")
        .crashNote("Premium page")
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("CurveCrew Premium", systemImage: "crown.fill").font(.headline).foregroundStyle(.orange)
            if let feature {
                Text(feature.title).font(.title.bold())
                Text(feature.blurb).font(.subheadline).foregroundStyle(.secondary)
            } else {
                Text("More from every drive").font(.title.bold())
            }
        }
    }

    private var owned: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(store.plan == .lifetime ? "You have Premium for life" : "You have Premium", systemImage: "checkmark.seal.fill")
                .font(.headline).foregroundStyle(.green)
            if store.hasSubscription {
                if store.plan == .lifetime {
                    Text("Your subscription is still renewing. You don't need it any more, so cancel it here.")
                        .font(.subheadline)
                }
                Button("Manage or cancel subscription") { managing = true }.buttonStyle(.bordered)
            }
            if store.canShowFreeVersion {
                Button("Show the free version") { pick = .yearly; store.showFreeVersion() }.buttonStyle(.bordered)
                    .accessibilityIdentifier("showFreeVersion")
                Text("This is a test purchase. Restore purchases brings Premium back. App Store customers don't see this button.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding().frame(maxWidth: .infinity, alignment: .leading).dashPanel()
    }

    @ViewBuilder private var plans: some View {
        if AgeCheck.shared.isUnder13 {
            Text("Premium isn't sold to children under 13.").font(.subheadline)
                .frame(maxWidth: .infinity).padding().dashPanel()
        } else if store.products.isEmpty {
            VStack(spacing: 10) {
                if store.isLoading {
                    ProgressView("Getting prices from the App Store…")
                } else {
                    Text("Can't reach the App Store right now.").font(.subheadline)
                    Button("Try again") { Task { await store.loadProducts() } }.buttonStyle(.bordered)
                }
            }
            .frame(maxWidth: .infinity).padding().dashPanel()
        } else {
            VStack(spacing: 10) {
                ForEach(PremiumPlan.allCases) { p in
                    if let product = store.products[p] { row(p, price: product.displayPrice) }
                }
                buyButton
                if let n = store.notice, !isRestoreNotice(n) { noticeText(n) }
            }
        }
    }

    private func row(_ p: PremiumPlan, price: String) -> some View {
        Button { pick = p } label: {
            HStack(spacing: 12) {
                Image(systemName: pick == p ? "largecircle.fill.circle" : "circle").font(.title3).foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(p.title).font(.headline)
                        if p == store.plan { badge("CURRENT") } else if p == .yearly, let s = savings { badge("SAVE \(s)%") }
                    }
                    Text(p.renews ? "Renews every \(p.period.dropFirst(2))" : "One payment, no renewals")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 0) {
                    Text(price).font(.headline.monospacedDigit())
                    Text(p.period).font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(12)
            .contentShape(Rectangle())
            .dashPanel(radius: 14)
            .overlay { if pick == p { RoundedRectangle(cornerRadius: 14).stroke(Theme.accent, lineWidth: 2) } }
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(pick == p ? .isSelected : [])
        .accessibilityIdentifier("plan-\(p.rawValue)")
    }

    private func badge(_ t: String) -> some View {
        Text(t).font(.caption2.weight(.heavy)).padding(.horizontal, 6).padding(.vertical, 2)
            .background(Color.orange, in: Capsule()).foregroundStyle(.black)
    }

    private var savings: Int? {
        guard let y = store.products[.yearly], let m = store.products[.monthly] else { return nil }
        return PremiumStore.savings(yearly: y.price, monthly: m.price)
    }

    private var buyButton: some View {
        Button { Task { await store.buy(pick) } } label: {
            Group {
                if store.isBuying { ProgressView() } else { Text(buyTitle) }
            }
            .font(.headline).frame(maxWidth: .infinity, minHeight: 34)
        }
        .buttonStyle(.borderedProminent)
        .disabled(store.isBuying || store.products[pick] == nil || pick == store.plan)
        .accessibilityIdentifier("buyPremium")
    }

    private var buyTitle: String {
        if pick == store.plan { return "Your current plan" }
        guard let p = store.products[pick] else { return "Not available" }
        if store.isActive, pick.renews { return "Switch to \(p.displayPrice) \(pick.period)" }
        return pick.renews ? "Subscribe for \(p.displayPrice) \(pick.period)" : "Buy for \(p.displayPrice)"
    }

    private func isRestoreNotice(_ n: PremiumStore.Notice) -> Bool { n == .restored || n == .nothingToRestore }

    private func noticeText(_ n: PremiumStore.Notice) -> some View {
        let text: String = switch n {
        case .pending: "Waiting for approval. Premium turns on by itself once it's approved."
        case .failed(let why): why
        case .restored: "Your Premium is on."
        case .nothingToRestore: "No active Premium purchase found on this Apple Account. A plan that has ended can't be restored, but you can subscribe again."
        }
        return Text(text).font(.footnote).foregroundStyle(.orange).frame(maxWidth: .infinity, alignment: .leading)
    }

    private var features: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Premium includes").font(.headline)
            ForEach(PremiumFeature.allCases) { f in
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: f.icon).foregroundStyle(Theme.accent).frame(width: 26)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(f.title).font(.subheadline.weight(.semibold))
                        Text(f.blurb).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            Text("Free for everyone: automatic drive tracking, camera alerts, navigation, your garage, meets and clubs.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding().frame(maxWidth: .infinity, alignment: .leading).dashPanel()
    }

    private var fine: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Weekly, monthly and yearly plans are charged to your Apple Account and renew at the same price until you cancel. Cancel at least 24 hours before the period ends in iPhone Settings › your name › Subscriptions. Lifetime is a single payment.")
            Button("Restore purchases") { Task { await store.restore() } }
                .disabled(store.isBuying)
                .accessibilityIdentifier("restorePremium")
            // The answer to Restore shows right under its button.
            if let n = store.notice, isRestoreNotice(n) { noticeText(n) }
            HStack(spacing: 18) {
                Link("Terms", destination: LegalLinks.terms)
                Link("Privacy policy", destination: LegalLinks.privacy)
            }
        }
        .font(.footnote).foregroundStyle(.secondary)
    }
}
