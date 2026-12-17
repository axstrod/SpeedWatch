import Charts
import SwiftUI

/// Private admin dashboard. In the test build anyone on this phone can open
/// it; in a real build it is gated by the server's admins table, and every
/// change here is written to the audit log.
struct AdminDashboardView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case money = "Money", market = "Market", review = "Review", settings = "Rates", log = "Log"
        var id: Self { self }
    }
    @State private var store = MarketStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var tab: Tab = .money
    @State private var csvURL: URL?
    private let actor = "admin (test build)"

    var body: some View {
        VStack(spacing: 0) {
            TestModeStrip()
            Picker("Section", selection: $tab) { ForEach(Tab.allCases) { Text($0.rawValue).tag($0) } }
                .pickerStyle(.segmented).padding(.horizontal).padding(.vertical, 6)
            switch tab {
            case .money: money
            case .market: market
            case .review: review
            case .settings: CommissionSettingsView(actor: actor)
            case .log: log
            }
        }
        .appBackground()
        .navigationTitle("Admin")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            ToolbarItem(placement: .topBarLeading) {
                if let csvURL { ShareLink(item: csvURL) { Image(systemName: "square.and.arrow.up") } }
            }
        }
        .onAppear {
            store.releaseDue()
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("speedwatch-ledger.csv")
            if (try? store.ledgerCSV().write(to: url, atomically: true, encoding: .utf8)) != nil { csvURL = url }
            #if DEBUG
            if let t = UserDefaults.standard.string(forKey: "SWMarketAdminTab"), let a = Tab(rawValue: t) { tab = a }
            #endif
        }
    }

    // MARK: Money

    private var money: some View {
        let t = store.totals()
        let daily = store.dailyCommission(days: 30)
        let demo = store.totals(demo: true)
        return List {
            if demo.completed > 0 {
                Section {
                    Label("\(demo.completed) of these sales are DEMO orders made by the test build, not real buyers.", systemImage: "testtube.2")
                        .font(.footnote).foregroundStyle(.orange)
                }
            }
            Section {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    tile("Gross sales", t.gmv.dollars)
                    tile("Commission", t.commission.dollars, Theme.accent)
                    tile("Net to SpeedWatch", t.platformNet.dollars, .green)
                    tile("Card fees", t.processing.dollars)
                    tile("Refunded", t.refunds.dollars, t.refunds > 0 ? Color.orange : nil)
                    tile("Completed sales", "\(t.completed)")
                    tile("Seller payouts pending", (t.heldCents + t.availableCents).dollars)
                    tile("Seller payouts sent", t.paidOutCents.dollars)
                }
                .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
            } header: { DashLabel("All time") } footer: {
                Text("Only completed sales count. Pending and refunded orders are never revenue. Net is commission minus card fees SpeedWatch paid and fees lost on refunds; it doesn't include servers, support or taxes.")
            }
            Section {
                Chart(daily) { d in
                    BarMark(x: .value("Day", d.day, unit: .day), y: .value("Commission", Double(d.cents) / 100))
                        .foregroundStyle(Theme.accent)
                }
                .chartYAxis { AxisMarks { v in AxisGridLine(); AxisValueLabel { if let y = v.as(Double.self) { Text("$\(Int(y))") } } } }
                .frame(height: 160)
                HStack {
                    period("7 days", days: 7)
                    period("30 days", days: 30)
                    period("This year", days: Calendar.current.ordinality(of: .day, in: .year, for: Date()) ?? 365)
                }
            } header: { DashLabel("Commission by day") }
            Section {
                let cats = store.revenueByCategory()
                if cats.isEmpty { Text("No sales yet.").foregroundStyle(.secondary) }
                ForEach(cats) { item in
                    LabeledContent { Text(item.cents.dollars).font(Theme.instrument(14)) } label: { Label(item.category.title, systemImage: item.category.icon) }
                }
            } header: { DashLabel("Commission by category") }
            Section {
                ForEach(store.state.orders.filter { $0.status != .pending }.sorted { $0.createdAt > $1.createdAt }.prefix(40)) { o in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(o.listingTitle).font(.subheadline).lineLimit(1)
                            if o.isDemo { DemoBadge() }
                            Spacer()
                            Text(o.quote.priceCents.dollars).font(Theme.instrument(14))
                        }
                        Text("\(Commission.bpsText(o.quote.rateBps)) = \(o.quote.commissionCents.dollars) · card \(o.quote.processingCents.dollars) (\(o.quote.processingPayer.rawValue)) · seller \(o.quote.sellerNetCents.dollars) · \(o.status.rawValue)")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .swipeActions {
                        if o.status == .paid {
                            Button("Refund") { try? store.refund(o.id, reason: "Admin refund", actor: actor) }.tint(.orange)
                        }
                    }
                }
                Text(store.ledgerBalances() ? "Ledger balances: every cent in equals a cent out." : "Ledger does NOT balance. Check recent entries.")
                    .font(.caption).foregroundStyle(store.ledgerBalances() ? .green : .red)
            } header: { DashLabel("Transactions (swipe to refund)") }
        }
        .listStyle(.insetGrouped).scrollContentBackground(.hidden)
    }

    private func period(_ title: String, days: Int) -> some View {
        let cents = store.dailyCommission(days: days).reduce(0) { $0 + $1.cents }
        return VStack(alignment: .leading, spacing: 2) {
            DashLabel(title)
            Text(cents.dollars).font(Theme.instrument(14, weight: .bold))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Market

    private var market: some View {
        let s = store.state
        let t = store.totals()
        let buyers = Set(s.orders.filter { $0.status == .paid }.map(\.buyerID)).count
        let sellersWithSales = Set(s.orders.filter { $0.status == .paid }.map(\.sellerID)).count
        let live = store.published
        let avgPrice = live.isEmpty ? 0 : live.reduce(0) { $0 + $1.priceCents } / live.count
        let views = s.listings.reduce(0) { $0 + $1.views }
        return List {
            Section {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    tile("Sellers", "\(s.sellers.count)")
                    tile("Sellers with sales", "\(sellersWithSales)")
                    tile("Buyers", "\(buyers)")
                    tile("Live listings", "\(live.count)")
                    tile("Avg listing price", avgPrice.dollars)
                    tile("Avg order", t.aov.dollars)
                    tile("Listing views", "\(views)")
                    tile("View → sale", views == 0 ? "—" : String(format: "%.1f%%", Double(t.completed) / Double(views) * 100))
                }
                .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
            } header: { DashLabel("Marketplace") }
            Section {
                ForEach(ListingCategory.allCases) { c in
                    let n = live.filter { $0.category == c }.count
                    LabeledContent { Text("\(n) live").foregroundStyle(.secondary) } label: { Label(c.title, systemImage: c.icon) }
                }
            } header: { DashLabel("Listings by category") }
            Section {
                let misses = Dictionary(grouping: s.searches, by: { $0 }).mapValues(\.count).sorted { $0.value > $1.value }.prefix(10)
                if misses.isEmpty { Text("No empty searches yet.").foregroundStyle(.secondary) }
                ForEach(misses.map { $0.key }, id: \.self) { k in
                    LabeledContent("\"\(k)\"", value: "\(misses.first { $0.key == k }?.value ?? 0)×")
                }
            } header: { DashLabel("Searches that found nothing") } footer: {
                Text("What riders look for and can't find: tell sellers to make these.")
            }
            Section {
                ForEach(s.sellers) { seller in
                    let r = store.rating(of: seller.id)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("@\(seller.handle)").font(.subheadline.weight(.semibold))
                            if seller.verified { Image(systemName: "checkmark.seal.fill").foregroundStyle(.blue) }
                            if seller.suspended { Text("SUSPENDED").font(.caption2.bold()).foregroundStyle(.red) }
                            if seller.id == MarketDemo.sellerID { DemoBadge() }
                        }
                        Text("\(seller.region) · \(r.sold) sold · \(r.refunds) refunded · payouts \(seller.payoutsConnected ? "on" : "off")")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .swipeActions {
                        Button(seller.suspended ? "Reinstate" : "Suspend") { store.setSuspended(seller.id, !seller.suspended, actor: actor) }
                            .tint(seller.suspended ? .green : .red)
                        Button(seller.verified ? "Unverify" : "Verify") { store.setVerified(seller.id, !seller.verified, actor: actor) }
                            .tint(.blue)
                    }
                }
            } header: { DashLabel("Sellers (swipe to verify or suspend)") }
            Section {
                Button("Release all payout holds (test)") { store.releaseAllHolds(actor: actor) }
                if store.hasDemo {
                    Button("Remove all DEMO data", role: .destructive) { store.clearDemo() }
                } else {
                    Button("Load DEMO listings and sales") { store.seedDemo(withSales: true) }
                }
                Button("Reset test marketplace", role: .destructive) { store.resetAll() }
            } header: { DashLabel("Test build tools") }
        }
        .listStyle(.insetGrouped).scrollContentBackground(.hidden)
    }

    // MARK: Review

    private var review: some View {
        let pending = store.state.listings.filter { $0.status == .inReview }
        let openReports = store.state.reports.filter(\.open)
        return List {
            Section {
                if pending.isEmpty { Text("Nothing waiting.").foregroundStyle(.secondary) }
                ForEach(pending) { l in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(l.title).font(.subheadline.weight(.semibold))
                            if l.isDemo { DemoBadge() }
                        }
                        MarketAccessBadge(access: l.access)
                        if !l.accessEvidence.isEmpty {
                            Text("Evidence: \(l.accessEvidence)").font(.caption).foregroundStyle(.secondary)
                        }
                        if l.reports > 0 { Text("\(l.reports) report\(l.reports == 1 ? "" : "s")").font(.caption).foregroundStyle(.orange) }
                        HStack {
                            Button("Approve") { store.approve(l.id, actor: actor) }.buttonStyle(.borderedProminent).tint(.green)
                            Button("Remove", role: .destructive) { store.remove(l.id, reason: "Failed review", actor: actor) }.buttonStyle(.bordered)
                        }
                    }
                    .padding(.vertical, 4)
                }
            } header: { DashLabel("Waiting for review") }
            Section {
                if openReports.isEmpty { Text("No open reports.").foregroundStyle(.secondary) }
                ForEach(openReports) { r in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(store.listing(r.listingID)?.title ?? "Removed listing").font(.subheadline.weight(.semibold))
                        Text(r.reason + (r.note.isEmpty ? "" : ": \(r.note)")).font(.caption)
                        Text(MarketFormat.dayTime.string(from: r.at)).font(.caption2).foregroundStyle(.secondary)
                    }
                    .swipeActions {
                        Button("Remove listing", role: .destructive) { store.remove(r.listingID, reason: r.reason, actor: actor) }
                        Button("Keep") { store.approve(r.listingID, actor: actor) }.tint(.green)
                    }
                }
            } header: { DashLabel("Reports") } footer: {
                Text("Remove a listing when access changes, permission is withdrawn, or the place is sensitive.")
            }
        }
        .listStyle(.insetGrouped).scrollContentBackground(.hidden)
    }

    // MARK: Log

    private var log: some View {
        List {
            if store.state.adminLog.isEmpty { Text("No admin actions yet.").foregroundStyle(.secondary) }
            ForEach(store.state.adminLog.reversed()) { a in
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(a.action).font(.subheadline.weight(.semibold))
                        Spacer()
                        Text(MarketFormat.dayTime.string(from: a.at)).font(.caption2).foregroundStyle(.secondary)
                    }
                    Text(a.detail).font(.caption)
                    Text(a.actor).font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
        .listStyle(.insetGrouped).scrollContentBackground(.hidden)
    }

    private func tile(_ k: String, _ v: String, _ color: Color? = nil) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            DashLabel(k)
            Text(v).font(Theme.instrument(18, weight: .bold)).foregroundStyle(color ?? .primary).lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12).dashPanel(radius: 12)
    }
}

/// Commission rates: standard, promo and per-seller agreements, with a
/// reason for every change. No code change needed to try a new rate.
struct CommissionSettingsView: View {
    let actor: String
    @State private var store = MarketStore.shared
    @State private var draft = CommissionConfig()
    @State private var promoOn = false
    @State private var reason = ""
    @State private var message: String?
    @State private var samplePrice = 1500

    var body: some View {
        Form {
            Section {
                Stepper("Standard: \(Commission.bpsText(draft.standardBps))", value: $draft.standardBps, in: 0...CommissionConfig.maxBps, step: 25)
                Toggle("Promotional rate", isOn: $promoOn)
                if promoOn {
                    Stepper("Promo: \(Commission.bpsText(draft.promoBps ?? 300))",
                            value: Binding(get: { draft.promoBps ?? 300 }, set: { draft.promoBps = $0 }), in: 0...CommissionConfig.maxBps, step: 25)
                    DatePicker("Ends", selection: Binding(get: { draft.promoEnds ?? Date().addingTimeInterval(30 * 86400) }, set: { draft.promoEnds = $0 }),
                               displayedComponents: .date)
                }
                Picker("Card fee paid by", selection: $draft.processingPayer) { ForEach(ProcessingPayer.allCases) { Text($0.title).tag($0) } }
                Stepper("Payout hold: \(draft.holdDays) days", value: $draft.holdDays, in: 0...30)
            } header: { Text("Commission") } footer: {
                Text("Applies to new sales only. Past orders keep the rate they were sold at. Sellers are shown the rate before they list.")
            }
            Section {
                if store.state.sellers.isEmpty { Text("No sellers yet.").foregroundStyle(.secondary) }
                ForEach(store.state.sellers) { s in
                    Stepper("@\(s.handle): \(draft.sellerBps[s.id].map(Commission.bpsText) ?? "standard")",
                            value: Binding(get: { draft.sellerBps[s.id] ?? draft.standardBps },
                                           set: { draft.sellerBps[s.id] = $0 == draft.standardBps ? nil : $0 }),
                            in: 0...CommissionConfig.maxBps, step: 25)
                    .font(.subheadline)
                }
            } header: { Text("Seller agreements") }
            Section {
                Stepper("Sample sale: \(samplePrice.dollars)", value: $samplePrice, in: 100...50_000, step: 500)
                let q = Commission.quote(priceCents: samplePrice, seller: nil, config: normalized)
                LabeledContent("SpeedWatch commission", value: q.commissionCents.dollars)
                LabeledContent("Card fee", value: q.processingCents.dollars)
                LabeledContent("SpeedWatch keeps", value: q.platformNetCents.dollars)
                LabeledContent("Seller gets", value: q.sellerNetCents.dollars)
                if normalized.processingPayer == .platform, let be = Commission.breakEvenCents(config: normalized) {
                    Text("SpeedWatch loses money on sales under \(be.dollars) when it pays the card fee.").font(.caption).foregroundStyle(.orange)
                }
            } header: { Text("Preview") }
            Section {
                TextField("Reason for the change (logged)", text: $reason)
                Button("Save rates") {
                    do {
                        try store.updateConfig(normalized, reason: reason, actor: actor)
                        message = "Saved and logged."
                        reason = ""
                    } catch { message = error.localizedDescription }
                }
                .disabled(normalized == store.config)
                if let message { Text(message).font(.caption) }
            }
        }
        .scrollContentBackground(.hidden)
        .onAppear {
            draft = store.config
            promoOn = draft.promoBps != nil
        }
    }

    private var normalized: CommissionConfig {
        var c = draft
        if !promoOn { c.promoBps = nil; c.promoEnds = nil }
        return c
    }
}
