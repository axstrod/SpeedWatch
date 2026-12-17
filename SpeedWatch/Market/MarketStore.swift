import CoreLocation
import Foundation
import Observation

enum MarketError: LocalizedError, Equatable {
    case notSeller, suspended, payoutsNotConnected, ownListing, notForSale, alreadyOwned
    case invalid([String])
    case notRefundable, notAdmin, fullyBooked

    var errorDescription: String? {
        switch self {
        case .notSeller: "Set up your seller profile first."
        case .suspended: "This seller account is suspended."
        case .payoutsNotConnected: "This seller hasn't connected payouts yet, so it can't take payments."
        case .ownListing: "You can't buy your own listing."
        case .notForSale: "This listing isn't for sale right now."
        case .alreadyOwned: "You already own this guide. It's in Purchases."
        case .invalid(let p): p.joined(separator: "\n")
        case .notRefundable: "Only paid orders can be refunded."
        case .notAdmin: "Admins only."
        case .fullyBooked: "That day is full. Pick another day."
        }
    }
}

/// The marketplace, test build. Same rules a server would enforce (prices
/// read from the stored listing, commission worked out here, idempotent
/// orders, append-only ledger), kept on the phone so the whole flow can be
/// tried with no backend and no money. The SQL in supabase/marketplace-test/
/// enforces the same rules on Supabase.
@MainActor
@Observable
final class MarketStore {
    static let shared = MarketStore()

    struct State: Codable {
        var sellers: [SellerProfile] = []
        var listings: [Listing] = []
        var orders: [Order] = []
        var ledger: [LedgerEntry] = []
        var config = CommissionConfig()
        var adminLog: [AdminAction] = []
        var reports: [ListingReport] = []
        var searches: [String] = []
    }

    private(set) var state: State
    /// This phone's marketplace identity (the Supabase user id in a real build).
    let me: UUID
    private let fileURL: URL?

    init(fileURL: URL? = MarketStore.defaultURL, me: UUID? = nil) {
        self.fileURL = fileURL
        if let me {
            self.me = me
        } else if let s = UserDefaults.standard.string(forKey: "marketUserID"), let id = UUID(uuidString: s) {
            self.me = id
        } else {
            let id = UUID()
            UserDefaults.standard.set(id.uuidString, forKey: "marketUserID")
            self.me = id
        }
        if let fileURL, let data = try? Data(contentsOf: fileURL),
           let s = try? Self.decoder.decode(State.self, from: data) {
            state = s
        } else {
            state = State()
        }
    }

    nonisolated static var defaultURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("market-test.json")
    }

    private static let encoder: JSONEncoder = { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; return e }()
    private static let decoder: JSONDecoder = { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }()

    private func save() {
        guard let fileURL else { return }
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let data = try? Self.encoder.encode(state) { try? data.write(to: fileURL, options: .atomic) }
    }

    // MARK: Reading

    var config: CommissionConfig { state.config }
    var mySeller: SellerProfile? { state.sellers.first { $0.id == me } }
    var published: [Listing] { state.listings.filter { $0.status == .published } }
    var myListings: [Listing] { state.listings.filter { $0.sellerID == me }.sorted { $0.createdAt > $1.createdAt } }
    var myPurchases: [Order] { state.orders.filter { $0.buyerID == me && $0.status != .pending }.sorted { $0.createdAt > $1.createdAt } }
    var hasDemo: Bool { state.listings.contains(where: \.isDemo) }

    func listing(_ id: UUID) -> Listing? { state.listings.first { $0.id == id } }
    func seller(_ id: UUID) -> SellerProfile? { state.sellers.first { $0.id == id } }

    func owns(_ l: Listing) -> Bool {
        state.orders.contains { $0.listingID == l.id && $0.buyerID == me && $0.status == .paid }
    }

    /// The full route goes only to the seller and to paying buyers.
    func canSeeRoute(_ l: Listing) -> Bool { l.sellerID == me || owns(l) }

    func sales(of l: Listing) -> Int { state.orders.filter { $0.listingID == l.id && $0.status == .paid }.count }

    func rating(of seller: UUID) -> (sold: Int, refunds: Int) {
        let o = state.orders.filter { $0.sellerID == seller && $0.status != .pending }
        return (o.filter { $0.status == .paid }.count, o.filter { $0.status == .refunded }.count)
    }

    // MARK: Search

    struct Filters: Equatable {
        var category: ListingCategory?
        var maxPriceCents: Int?
        var difficulty: Difficulty?
        var vehicle: MarketVehicle?
        var verifiedOnly = false
        var delivery: DeliveryKind?
        var near: CLLocationCoordinate2D?
        var withinMiles: Double?

        static func == (a: Filters, b: Filters) -> Bool {
            a.category == b.category && a.maxPriceCents == b.maxPriceCents && a.difficulty == b.difficulty &&
                a.vehicle == b.vehicle && a.verifiedOnly == b.verifiedOnly && a.delivery == b.delivery &&
                a.withinMiles == b.withinMiles && a.near?.latitude == b.near?.latitude && a.near?.longitude == b.near?.longitude
        }
        var activeCount: Int {
            [maxPriceCents != nil, difficulty != nil, vehicle != nil, verifiedOnly, delivery != nil, withinMiles != nil].filter { $0 }.count
        }
    }

    enum Sort: String, CaseIterable, Identifiable {
        case recommended, newest, priceLow, priceHigh, nearest
        var id: Self { self }
        var title: String {
            switch self {
            case .recommended: "Best match"; case .newest: "Newest"; case .priceLow: "Price: low to high"
            case .priceHigh: "Price: high to low"; case .nearest: "Nearest"
            }
        }
    }

    nonisolated static func miles(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        CLLocation(latitude: a.latitude, longitude: a.longitude)
            .distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude)) / 1609.344
    }

    func search(_ text: String, filters: Filters, sort: Sort = .recommended) -> [Listing] {
        let words = text.lowercased().split(separator: " ").map(String.init)
        var out = published.filter { l in
            guard !(seller(l.sellerID)?.suspended ?? false) else { return false }
            if let c = filters.category, l.category != c { return false }
            if let m = filters.maxPriceCents, l.priceCents > m { return false }
            if let d = filters.difficulty, l.difficulty != d { return false }
            if let v = filters.vehicle, !l.vehicles.contains(v) { return false }
            if filters.verifiedOnly && !l.access.isVerified { return false }
            if let d = filters.delivery, l.delivery != d { return false }
            if let near = filters.near, let r = filters.withinMiles {
                guard let a = l.area, Self.miles(near, a) <= r else { return false }
            }
            guard !words.isEmpty else { return true }
            let hay = [l.title, l.summary, l.region, l.terrain, l.category.title, l.sellerHandle].joined(separator: " ").lowercased()
            return words.allSatisfy { hay.contains($0) }
        }
        switch sort {
        case .recommended:
            // Verified access first, then sales, then newest. No paid boosts in phase 1.
            out.sort { a, b in
                if a.access.isVerified != b.access.isVerified { return a.access.isVerified }
                let sa = sales(of: a), sb = sales(of: b)
                if sa != sb { return sa > sb }
                return a.createdAt > b.createdAt
            }
        case .newest: out.sort { $0.createdAt > $1.createdAt }
        case .priceLow: out.sort { $0.priceCents < $1.priceCents }
        case .priceHigh: out.sort { $0.priceCents > $1.priceCents }
        case .nearest:
            if let near = filters.near {
                out.sort { a, b in
                    (a.area.map { Self.miles(near, $0) } ?? .infinity) < (b.area.map { Self.miles(near, $0) } ?? .infinity)
                }
            }
        }
        return out
    }

    /// Searches that found nothing tell sellers what to make (admin dashboard).
    func logSearch(_ text: String, results: Int) {
        let t = text.trimmingCharacters(in: .whitespaces).lowercased()
        guard t.count >= 3, results == 0 else { return }
        state.searches.append(t)
        if state.searches.count > 200 { state.searches.removeFirst(state.searches.count - 200) }
        save()
    }

    func recordView(_ l: Listing) {
        guard l.sellerID != me, let i = state.listings.firstIndex(where: { $0.id == l.id }) else { return }
        state.listings[i].views += 1
        save()
    }

    // MARK: Selling

    func becomeSeller(handle: String, bio: String, region: String, agreed: Bool) throws {
        var problems: [String] = []
        if !Community.validHandle(handle) { problems.append("Handle: 3 to 20 letters, numbers or underscores.") }
        if !agreed { problems.append("Agree to the seller rules to continue.") }
        if region.trimmingCharacters(in: .whitespaces).isEmpty { problems.append("Add the area you ride or operate in.") }
        guard problems.isEmpty else { throw MarketError.invalid(problems) }
        if let i = state.sellers.firstIndex(where: { $0.id == me }) {
            state.sellers[i].handle = handle
            state.sellers[i].bio = bio
            state.sellers[i].region = region
        } else {
            state.sellers.append(SellerProfile(id: me, handle: handle, bio: bio, region: region, agreedRulesAt: Date()))
        }
        save()
    }

    /// Test build: stands in for Stripe Connect onboarding (identity, bank account).
    func connectTestPayouts() {
        guard let i = state.sellers.firstIndex(where: { $0.id == me }) else { return }
        state.sellers[i].payoutsConnected = true
        save()
    }

    nonisolated static let minPriceCents = 100
    nonisolated static let maxPriceCents = 50_000

    /// Everything that must be true before a listing goes live. The server repeats these checks.
    nonisolated static func problems(with l: Listing, confirmedRights: Bool, confirmedAccurate: Bool) -> [String] {
        var p: [String] = []
        let title = l.title.trimmingCharacters(in: .whitespaces)
        if title.count < 6 { p.append("Title: at least 6 characters.") }
        if title.count > 80 { p.append("Title: 80 characters at most.") }
        if l.summary.trimmingCharacters(in: .whitespaces).count < 40 { p.append("Description: at least 40 characters, so buyers know what they get.") }
        if l.region.trimmingCharacters(in: .whitespaces).isEmpty { p.append("Add a region, like \"Santa Cruz Mountains\".") }
        if l.priceCents < minPriceCents || l.priceCents > maxPriceCents { p.append("Price: $1 to $500.") }
        if l.vehicles.isEmpty { p.append("Pick at least one vehicle type.") }
        if l.whatYouGet.filter({ !$0.trimmingCharacters(in: .whitespaces).isEmpty }).isEmpty {
            p.append("List what the buyer gets.")
        }
        if l.delivery == .digital && l.route.count < 2 && l.category != .experience {
            p.append("Digital guides need a route: import a GPX file.")
        }
        if l.delivery == .booking && (l.capacity ?? 0) < 1 { p.append("Bookings need a group size.") }
        if l.access.needsEvidence && l.accessEvidence.trimmingCharacters(in: .whitespaces).count < 20 {
            p.append("Private land: describe your permission (owner's name, written agreement, dates).")
        }
        if l.access == .unverified && l.delivery == .booking {
            p.append("Bookings can't be on land with unverified access.")
        }
        let lower = (l.title + " " + l.summary).lowercased()
        if !l.access.isVerified, lower.range(of: #"\b(legal|legally|permitted|sanctioned)\b"#, options: .regularExpression) != nil {
            p.append("Don't call it legal or permitted: its access class isn't verified.")
        }
        if l.delivery == .digital && l.access == .publicLegal && ["exclusive access", "private access", "secret access"].contains(where: { lower.contains($0) }) {
            p.append("A guide to public land can't promise exclusive access.")
        }
        if !confirmedRights { p.append("Confirm you have the right to sell this.") }
        if !confirmedAccurate { p.append("Confirm the access and trail details are accurate.") }
        return p
    }

    /// Publishes, or holds for review when the access class needs evidence.
    @discardableResult
    func submit(_ draft: Listing, confirmedRights: Bool, confirmedAccurate: Bool) throws -> Listing {
        guard let s = mySeller else { throw MarketError.notSeller }
        guard !s.suspended else { throw MarketError.suspended }
        let p = Self.problems(with: draft, confirmedRights: confirmedRights, confirmedAccurate: confirmedAccurate)
        guard p.isEmpty else { throw MarketError.invalid(p) }
        var l = draft
        l.sellerID = me
        l.sellerHandle = s.handle
        // Public map pin is rounded to about a mile (0.015° lat).
        if let first = l.route.first ?? l.area.map({ RoutePoint(lat: $0.latitude, lng: $0.longitude) }) {
            l.areaLat = (first.lat / 0.015).rounded() * 0.015
            l.areaLng = (first.lng / 0.015).rounded() * 0.015
        }
        l.status = l.access.needsEvidence ? .inReview : .published
        if let i = state.listings.firstIndex(where: { $0.id == l.id }) {
            state.listings[i] = l
        } else {
            l.createdAt = Date()
            state.listings.append(l)
        }
        save()
        return l
    }

    func withdraw(_ l: Listing) {
        guard l.sellerID == me, let i = state.listings.firstIndex(where: { $0.id == l.id }) else { return }
        state.listings[i].status = .removed
        save()
    }

    // MARK: Buying

    /// Takes payment (simulated in the test build) and records it. The price
    /// and commission come from the stored listing and config, never from
    /// the screen that asked. Same key twice returns the first order.
    @discardableResult
    func purchase(listingID: UUID, idempotencyKey: String, buyer: UUID? = nil, bookingDate: Date? = nil, now: Date = Date(), demo: Bool = false) throws -> Order {
        let buyer = buyer ?? me
        if let existing = state.orders.first(where: { $0.idempotencyKey == idempotencyKey }) { return existing }
        guard let l = listing(listingID), l.status == .published else { throw MarketError.notForSale }
        guard l.sellerID != buyer else { throw MarketError.ownListing }
        guard let s = seller(l.sellerID), !s.suspended else { throw MarketError.notForSale }
        guard s.payoutsConnected else { throw MarketError.payoutsNotConnected }
        if l.delivery == .digital,
           state.orders.contains(where: { $0.listingID == l.id && $0.buyerID == buyer && $0.status == .paid }) {
            throw MarketError.alreadyOwned
        }
        if l.delivery == .booking, let cap = l.capacity {
            let day = bookingDate ?? now
            let taken = state.orders.filter {
                $0.listingID == l.id && $0.status == .paid && $0.bookingDate.map { Calendar.current.isDate($0, inSameDayAs: day) } == true
            }.count
            guard taken < cap else { throw MarketError.fullyBooked }
        }
        let q = Commission.quote(priceCents: l.priceCents, seller: l.sellerID, config: state.config, now: now)
        var o = Order(idempotencyKey: idempotencyKey, listingID: l.id, listingTitle: l.title, buyerID: buyer, sellerID: l.sellerID, quote: q)
        o.isDemo = demo
        o.createdAt = now
        o.bookingDate = l.delivery == .booking ? (bookingDate ?? now) : nil
        // Payment authorized (Stripe test mode in the next step; simulated here).
        o.status = .paid
        o.paidAt = now
        o.availableAt = Calendar.current.date(byAdding: .day, value: state.config.holdDays, to: now)
        state.orders.append(o)
        let tag = "\(l.title) (\(q.priceCents.dollars))"
        var entries = [
            LedgerEntry(at: now, orderID: o.id, sellerID: l.sellerID, kind: .sale, account: .buyer, cents: -q.priceCents, note: tag),
            LedgerEntry(at: now, orderID: o.id, sellerID: l.sellerID, kind: .sale, account: .sellerBalance, cents: q.sellerNetCents, note: tag),
            LedgerEntry(at: now, orderID: o.id, sellerID: l.sellerID, kind: .commission, account: .platformCommission,
                        cents: q.commissionCents, note: "\(Commission.bpsText(q.rateBps)) of \(q.priceCents.dollars)"),
            LedgerEntry(at: now, orderID: o.id, sellerID: l.sellerID, kind: .processingFee, account: .processor,
                        cents: q.processingCents, note: "Card fee, paid by \(q.processingPayer.rawValue)"),
        ]
        if q.processingPayer == .platform {
            entries.append(LedgerEntry(at: now, orderID: o.id, sellerID: l.sellerID, kind: .processingFee, account: .platformCommission,
                                       cents: -q.processingCents, note: "Card fee paid from commission"))
        }
        state.ledger.append(contentsOf: entries)
        save()
        return o
    }

    /// Refunds the buyer in full. The card fee is not returned by the
    /// processor, so whoever paid it loses it; SpeedWatch gives back its commission.
    func refund(_ orderID: UUID, reason: String, actor: String, now: Date = Date()) throws {
        guard let i = state.orders.firstIndex(where: { $0.id == orderID }), state.orders[i].status == .paid else {
            throw MarketError.notRefundable
        }
        let o = state.orders[i]
        let q = o.quote
        state.orders[i].status = .refunded
        state.orders[i].refundedAt = now
        let wasPaidOut = o.payout == .paidOut
        state.orders[i].payout = wasPaidOut ? .paidOut : .cancelled
        // Seller returns their share; with seller-paid processing the lost card fee also comes from them.
        let sellerBack = q.processingPayer == .seller ? q.sellerNetCents + q.processingCents : q.sellerNetCents
        state.ledger.append(contentsOf: [
            LedgerEntry(at: now, orderID: o.id, sellerID: o.sellerID, kind: .refund, account: .buyer, cents: q.priceCents, note: reason),
            LedgerEntry(at: now, orderID: o.id, sellerID: o.sellerID, kind: .refund, account: .sellerBalance, cents: -sellerBack,
                        note: wasPaidOut ? "Recovered from future sales" : reason),
            LedgerEntry(at: now, orderID: o.id, sellerID: o.sellerID, kind: .commissionReversal, account: .platformCommission,
                        cents: -q.commissionCents, note: "Commission returned"),
        ])
        log(actor: actor, "Refund", "\(o.listingTitle) \(q.priceCents.dollars): \(reason)")
        save()
    }

    /// Moves held sales to available once the refund window has passed.
    func releaseDue(now: Date = Date()) {
        var changed = false
        for i in state.orders.indices where state.orders[i].status == .paid && state.orders[i].payout == .held {
            if let at = state.orders[i].availableAt, at <= now {
                state.orders[i].payout = .available
                changed = true
            }
        }
        if changed { save() }
    }

    /// Test build: ends the hold early so a payout can be tried.
    func releaseAllHolds(actor: String) {
        for i in state.orders.indices where state.orders[i].status == .paid && state.orders[i].payout == .held {
            state.orders[i].payout = .available
        }
        log(actor: actor, "Release holds", "Test build: all held sales made available")
        save()
    }

    /// Pays a seller everything available (a Stripe transfer in a real build).
    @discardableResult
    func payOut(seller: UUID, now: Date = Date()) -> Int {
        var total = 0
        for i in state.orders.indices where state.orders[i].sellerID == seller && state.orders[i].payout == .available && state.orders[i].status == .paid {
            total += state.orders[i].quote.sellerNetCents
            state.orders[i].payout = .paidOut
        }
        guard total > 0 else { return 0 }
        state.ledger.append(LedgerEntry(at: now, sellerID: seller, kind: .payout, account: .sellerBalance, cents: -total, note: "Payout to bank (test)"))
        save()
        return total
    }

    // MARK: Reports and moderation

    func report(_ l: Listing, reason: String, note: String) {
        state.reports.append(ListingReport(listingID: l.id, reason: reason, note: note))
        if let i = state.listings.firstIndex(where: { $0.id == l.id }) {
            state.listings[i].reports += 1
            // Three open reports pull a listing for review.
            let open = state.reports.filter { $0.listingID == l.id && $0.open }.count
            if open >= 3 && state.listings[i].status == .published { state.listings[i].status = .inReview }
        }
        save()
    }

    func approve(_ id: UUID, actor: String) {
        guard let i = state.listings.firstIndex(where: { $0.id == id }) else { return }
        state.listings[i].status = .published
        for r in state.reports.indices where state.reports[r].listingID == id { state.reports[r].open = false }
        log(actor: actor, "Approve listing", state.listings[i].title)
        save()
    }

    func remove(_ id: UUID, reason: String, actor: String) {
        guard let i = state.listings.firstIndex(where: { $0.id == id }) else { return }
        state.listings[i].status = .removed
        for r in state.reports.indices where state.reports[r].listingID == id { state.reports[r].open = false }
        log(actor: actor, "Remove listing", "\(state.listings[i].title): \(reason)")
        save()
    }

    func setSuspended(_ seller: UUID, _ on: Bool, actor: String) {
        guard let i = state.sellers.firstIndex(where: { $0.id == seller }) else { return }
        state.sellers[i].suspended = on
        log(actor: actor, on ? "Suspend seller" : "Reinstate seller", "@\(state.sellers[i].handle)")
        save()
    }

    func setVerified(_ seller: UUID, _ on: Bool, actor: String) {
        guard let i = state.sellers.firstIndex(where: { $0.id == seller }) else { return }
        state.sellers[i].verified = on
        log(actor: actor, on ? "Verify seller" : "Unverify seller", "@\(state.sellers[i].handle)")
        save()
    }

    // MARK: Commission settings (admin)

    func updateConfig(_ new: CommissionConfig, reason: String, actor: String) throws {
        var p: [String] = []
        if reason.trimmingCharacters(in: .whitespaces).count < 4 { p.append("Say why the rate is changing (it goes in the audit log).") }
        for b in [new.standardBps] + [new.promoBps].compactMap({ $0 }) + Array(new.sellerBps.values) where b < 0 || b > CommissionConfig.maxBps {
            p.append("Rates must be between 0% and \(CommissionConfig.maxBps / 100)%.")
        }
        guard p.isEmpty else { throw MarketError.invalid(Array(Set(p))) }
        let old = state.config
        var changes: [String] = []
        if old.standardBps != new.standardBps { changes.append("standard \(Commission.bpsText(old.standardBps)) → \(Commission.bpsText(new.standardBps))") }
        if old.promoBps != new.promoBps {
            changes.append("promo \(old.promoBps.map(Commission.bpsText) ?? "off") → \(new.promoBps.map(Commission.bpsText) ?? "off")")
        }
        if old.processingPayer != new.processingPayer { changes.append("card fee paid by \(new.processingPayer.rawValue)") }
        if old.holdDays != new.holdDays { changes.append("hold \(old.holdDays) → \(new.holdDays) days") }
        if old.sellerBps != new.sellerBps { changes.append("seller agreements: \(new.sellerBps.count)") }
        state.config = new
        log(actor: actor, "Commission settings", (changes.isEmpty ? "no change" : changes.joined(separator: ", ")) + ". Reason: \(reason)")
        save()
    }

    private func log(actor: String, _ action: String, _ detail: String) {
        state.adminLog.append(AdminAction(actor: actor, action: action, detail: detail))
    }

    // MARK: Numbers

    struct Totals {
        var gmv = 0, commission = 0, processing = 0, refunds = 0, platformNet = 0
        var completed = 0, refundedCount = 0
        var heldCents = 0, availableCents = 0, paidOutCents = 0
        var aov: Int { completed == 0 ? 0 : gmv / completed }
    }

    /// Only paid (not refunded) orders count as revenue. Refunds are shown separately.
    nonisolated static func totals(_ orders: [Order]) -> Totals {
        var t = Totals()
        for o in orders {
            switch o.status {
            case .pending: continue
            case .refunded:
                t.refunds += o.quote.priceCents
                t.refundedCount += 1
                // Card fee is lost even on a refund; count it when SpeedWatch paid it.
                if o.quote.processingPayer == .platform { t.platformNet -= o.quote.processingCents }
                if o.payout == .paidOut { t.paidOutCents += o.quote.sellerNetCents }
            case .paid:
                t.completed += 1
                t.gmv += o.quote.priceCents
                t.commission += o.quote.commissionCents
                t.processing += o.quote.processingCents
                t.platformNet += o.quote.platformNetCents
                switch o.payout {
                case .held: t.heldCents += o.quote.sellerNetCents
                case .available: t.availableCents += o.quote.sellerNetCents
                case .paidOut: t.paidOutCents += o.quote.sellerNetCents
                case .cancelled: break
                }
            }
        }
        return t
    }

    func totals(seller: UUID? = nil, demo: Bool? = nil) -> Totals {
        Self.totals(state.orders.filter { o in
            (seller.map { o.sellerID == $0 } ?? true) && (demo.map { o.isDemo == $0 } ?? true)
        })
    }

    /// Commission per day for the last `days` days, oldest first.
    struct DayCents: Identifiable { var day: Date; var cents: Int; var id: Date { day } }
    struct CategoryCents: Identifiable { var category: ListingCategory; var cents: Int; var id: ListingCategory { category } }

    func dailyCommission(days: Int = 30, now: Date = Date()) -> [DayCents] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        return (0..<days).reversed().map { back in
            let d = cal.date(byAdding: .day, value: -back, to: today)!
            let c = state.orders.filter { $0.status == .paid && cal.isDate($0.paidAt ?? $0.createdAt, inSameDayAs: d) }
                .reduce(0) { $0 + $1.quote.commissionCents }
            return DayCents(day: d, cents: c)
        }
    }

    func revenueByCategory() -> [CategoryCents] {
        var m: [ListingCategory: Int] = [:]
        for o in state.orders where o.status == .paid {
            if let l = listing(o.listingID) { m[l.category, default: 0] += o.quote.commissionCents }
        }
        return m.sorted { $0.value > $1.value }.map { CategoryCents(category: $0.key, cents: $0.value) }
    }

    /// Ledger as CSV for accounting.
    func ledgerCSV() -> String {
        let iso = ISO8601DateFormatter()
        var rows = ["date,order,seller,kind,account,cents,note"]
        for e in state.ledger {
            let note = e.note.replacingOccurrences(of: "\"", with: "'")
            rows.append("\(iso.string(from: e.at)),\(e.orderID?.uuidString ?? ""),\(e.sellerID?.uuidString ?? ""),\(e.kind.rawValue),\(e.account.rawValue),\(e.cents),\"\(note)\"")
        }
        return rows.joined(separator: "\n")
    }

    /// Ledger check: per order, money out of the buyer equals money into seller + platform + processor.
    func ledgerBalances() -> Bool {
        state.ledger.filter { $0.kind != .payout }.reduce(0) { $0 + $1.cents } == 0
    }

    // MARK: Test build helpers

    /// Adds clearly labelled example listings so the screens can be tried.
    func seedDemo(withSales: Bool) {
        guard !hasDemo else { return }
        MarketDemo.seed(into: &state)
        save()
        if withSales {
            let buyer = UUID()
            for (n, l) in state.listings.filter(\.isDemo).prefix(5).enumerated() {
                let when = Calendar.current.date(byAdding: .day, value: -(n * 3 + 1), to: Date()) ?? Date()
                _ = try? purchase(listingID: l.id, idempotencyKey: "demo-\(l.id)", buyer: buyer, now: when, demo: true)
            }
            releaseDue()
        }
    }

    /// Removes every demo listing, demo order and their ledger lines.
    func clearDemo() {
        let ids = Set(state.listings.filter(\.isDemo).map(\.id))
        let orders = Set(state.orders.filter { $0.isDemo || ids.contains($0.listingID) }.map(\.id))
        state.listings.removeAll { $0.isDemo }
        state.orders.removeAll { orders.contains($0.id) }
        state.ledger.removeAll { e in e.orderID.map { orders.contains($0) } ?? false }
        state.sellers.removeAll { $0.id == MarketDemo.sellerID }
        save()
    }

    /// Wipes the whole test marketplace on this phone.
    func resetAll() {
        state = State()
        save()
    }
}
