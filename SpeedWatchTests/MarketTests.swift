import XCTest
@testable import SpeedWatch

@MainActor
final class MarketTests: XCTestCase {
    private func makeStore() -> MarketStore { MarketStore(fileURL: nil, me: UUID()) }

    private func draft(_ s: MarketStore, price: Int = 1000, access: AccessClass = .publicLegal, delivery: DeliveryKind = .digital) -> Listing {
        Listing(sellerID: s.me, sellerHandle: "", title: "Long Meadow loop guide", category: .mtb, delivery: delivery,
                summary: "A forty-plus character description of the loop, the climb and the descent.",
                region: "Santa Cruz", route: [RoutePoint(lat: 37.0, lng: -122.06), RoutePoint(lat: 37.01, lng: -122.05)],
                priceCents: price, vehicles: [.mtb], difficulty: .intermediate, whatYouGet: ["GPX"], access: access,
                lastVerified: Date(), capacity: delivery == .booking ? 2 : nil)
    }

    /// A seller store with one live listing, and a buyer id.
    private func sellerWithListing(price: Int = 1000, delivery: DeliveryKind = .digital) throws -> (MarketStore, Listing, UUID) {
        let s = makeStore()
        try s.becomeSeller(handle: "trail_seller", bio: "", region: "Santa Cruz", agreed: true)
        s.connectTestPayouts()
        let l = try s.submit(draft(s, price: price, delivery: delivery), confirmedRights: true, confirmedAccurate: true)
        return (s, l, UUID())
    }

    func testCommissionMatchesBriefTable() {
        let c = CommissionConfig()
        for (price, fee) in [(1000, 50), (2000, 100), (5000, 250), (10000, 500), (20000, 1000)] {
            XCTAssertEqual(Commission.quote(priceCents: price, seller: nil, config: c).commissionCents, fee)
        }
    }

    func testRoundingHalfUpToWholeCents() {
        XCTAssertEqual(Commission.percent(1250, bps: 500), 63)   // 62.5¢
        XCTAssertEqual(Commission.percent(1249, bps: 500), 62)
        XCTAssertEqual(Commission.processingFee(1000, config: CommissionConfig()), 59)
    }

    func testSellerPaysCardFeeByDefault() {
        let q = Commission.quote(priceCents: 1000, seller: nil, config: CommissionConfig())
        XCTAssertEqual(q.buyerPaysCents, 1000)
        XCTAssertEqual(q.sellerNetCents, 1000 - 50 - 59)
        XCTAssertEqual(q.platformNetCents, 50)
        XCTAssertEqual(q.sellerNetCents + q.commissionCents + q.processingCents, q.priceCents)
    }

    func testPlatformPaysCardFeeLosesMoneyOnTenDollarSale() {
        var c = CommissionConfig()
        c.processingPayer = .platform
        let q = Commission.quote(priceCents: 1000, seller: nil, config: c)
        XCTAssertEqual(q.platformNetCents, -9)
        XCTAssertEqual(Commission.breakEvenCents(config: c), 1429)
    }

    func testRatePriorityAndCap() {
        let seller = UUID()
        var c = CommissionConfig()
        c.promoBps = 300
        c.promoEnds = Date().addingTimeInterval(3600)
        XCTAssertEqual(c.rate(for: nil), 300)
        c.promoEnds = Date().addingTimeInterval(-3600)
        XCTAssertEqual(c.rate(for: nil), 500)
        c.sellerBps[seller] = 250
        XCTAssertEqual(c.rate(for: seller), 250)
        c.standardBps = 9000
        XCTAssertEqual(Commission.quote(priceCents: 1000, seller: nil, config: c).rateBps, CommissionConfig.maxBps)
        XCTAssertEqual(Commission.bpsText(500), "5%")
        XCTAssertEqual(Commission.bpsText(250), "2.5%")
        XCTAssertEqual(Commission.bpsText(1225), "12.25%")
    }

    func testPurchaseIsIdempotentAndLedgerBalances() throws {
        let (s, l, buyer) = try sellerWithListing()
        let a = try s.purchase(listingID: l.id, idempotencyKey: "k1", buyer: buyer)
        let b = try s.purchase(listingID: l.id, idempotencyKey: "k1", buyer: buyer)
        XCTAssertEqual(a.id, b.id)
        XCTAssertEqual(s.state.orders.count, 1)
        XCTAssertTrue(s.ledgerBalances())
        XCTAssertEqual(s.totals().commission, 50)
        XCTAssertThrowsError(try s.purchase(listingID: l.id, idempotencyKey: "k2", buyer: buyer)) {
            XCTAssertEqual($0 as? MarketError, .alreadyOwned)
        }
    }

    func testCannotBuyOwnListingOrWithoutPayouts() throws {
        let (s, l, _) = try sellerWithListing()
        XCTAssertThrowsError(try s.purchase(listingID: l.id, idempotencyKey: "own")) { XCTAssertEqual($0 as? MarketError, .ownListing) }
        let s2 = makeStore()
        try s2.becomeSeller(handle: "no_payouts", bio: "", region: "SJ", agreed: true)
        let l2 = try s2.submit(draft(s2), confirmedRights: true, confirmedAccurate: true)
        XCTAssertThrowsError(try s2.purchase(listingID: l2.id, idempotencyKey: "x", buyer: UUID())) {
            XCTAssertEqual($0 as? MarketError, .payoutsNotConnected)
        }
    }

    func testRefundIsNotRevenueAndBalances() throws {
        let (s, l, buyer) = try sellerWithListing(price: 2000)
        let o = try s.purchase(listingID: l.id, idempotencyKey: "r1", buyer: buyer)
        try s.refund(o.id, reason: "test", actor: "t")
        let t = s.totals()
        XCTAssertEqual(t.gmv, 0)
        XCTAssertEqual(t.commission, 0)
        XCTAssertEqual(t.refunds, 2000)
        XCTAssertEqual(t.completed, 0)
        XCTAssertTrue(s.ledgerBalances())
        XCTAssertThrowsError(try s.refund(o.id, reason: "again", actor: "t"))
        XCTAssertEqual(s.state.adminLog.last?.action, "Refund")
    }

    func testPayoutHoldThenRelease() throws {
        let (s, l, buyer) = try sellerWithListing(price: 2000)
        let now = Date()
        _ = try s.purchase(listingID: l.id, idempotencyKey: "p1", buyer: buyer, now: now)
        XCTAssertEqual(s.payOut(seller: s.me), 0)
        s.releaseDue(now: now.addingTimeInterval(8 * 86400))
        let paid = s.payOut(seller: s.me)
        XCTAssertEqual(paid, 2000 - 100 - 88)
        XCTAssertEqual(s.totals(seller: s.me).paidOutCents, paid)
    }

    func testBookingCapacity() throws {
        let (s, l, _) = try sellerWithListing(price: 5000, delivery: .booking)
        let day = Date().addingTimeInterval(5 * 86400)
        _ = try s.purchase(listingID: l.id, idempotencyKey: "b1", buyer: UUID(), bookingDate: day)
        _ = try s.purchase(listingID: l.id, idempotencyKey: "b2", buyer: UUID(), bookingDate: day)
        XCTAssertThrowsError(try s.purchase(listingID: l.id, idempotencyKey: "b3", buyer: UUID(), bookingDate: day)) {
            XCTAssertEqual($0 as? MarketError, .fullyBooked)
        }
    }

    func testAccessRules() throws {
        let s = makeStore()
        var l = draft(s, access: .unverified)
        l.title = "Legal secret loop"
        XCTAssertTrue(MarketStore.problems(with: l, confirmedRights: true, confirmedAccurate: true).contains { $0.contains("legal") })
        l.title = "No illegal shortcuts loop"
        l.summary = "A forty-plus character description that says nothing about access status."
        XCTAssertTrue(MarketStore.problems(with: l, confirmedRights: true, confirmedAccurate: true).isEmpty)
        var p = draft(s, access: .privateAuthorized)
        XCTAssertTrue(MarketStore.problems(with: p, confirmedRights: true, confirmedAccurate: true).contains { $0.contains("Private land") })
        p.accessEvidence = "Signed agreement with the owner, Jan to Dec"
        try s.becomeSeller(handle: "ranch_host", bio: "", region: "Gilroy", agreed: true)
        let saved = try s.submit(p, confirmedRights: true, confirmedAccurate: true)
        XCTAssertEqual(saved.status, .inReview)
        XCTAssertTrue(s.search("", filters: .init()).isEmpty)
        s.approve(saved.id, actor: "t")
        XCTAssertEqual(s.search("", filters: .init()).count, 1)
        XCTAssertFalse(MarketStore.problems(with: draft(s), confirmedRights: false, confirmedAccurate: true).isEmpty)
    }

    func testRouteOnlyForBuyersAndAreaIsRounded() throws {
        let (s, l, _) = try sellerWithListing()
        XCTAssertTrue(s.canSeeRoute(l))
        let buyerStore = MarketStore(fileURL: nil, me: UUID())
        XCTAssertFalse(buyerStore.canSeeRoute(l))
        let a = try XCTUnwrap(l.area)
        XCTAssertEqual(a.latitude / 0.015, (a.latitude / 0.015).rounded(), accuracy: 1e-6)
    }

    func testThreeReportsPullListing() throws {
        let (s, l, _) = try sellerWithListing()
        for _ in 0..<3 { s.report(l, reason: "Wrong access info", note: "") }
        XCTAssertEqual(s.listing(l.id)?.status, .inReview)
    }

    func testRateChangeIsLoggedAndOnlyAffectsNewSales() throws {
        let (s, l, _) = try sellerWithListing(price: 2000)
        let first = try s.purchase(listingID: l.id, idempotencyKey: "c1", buyer: UUID())
        var c = s.config
        c.standardBps = 300
        XCTAssertThrowsError(try s.updateConfig(c, reason: "", actor: "admin"))
        try s.updateConfig(c, reason: "Launch promo", actor: "admin")
        XCTAssertTrue(s.state.adminLog.last?.detail.contains("5% → 3%") ?? false)
        let second = try s.purchase(listingID: l.id, idempotencyKey: "c2", buyer: UUID())
        XCTAssertEqual(first.quote.commissionCents, 100)
        XCTAssertEqual(second.quote.commissionCents, 60)
    }

    func testGPXRoundTrip() {
        let pts = [RoutePoint(lat: 37.0, lng: -122.0, eleFt: 100), RoutePoint(lat: 37.01, lng: -122.0, eleFt: 200),
                   RoutePoint(lat: 37.02, lng: -122.0, eleFt: 150)]
        let xml = GPX.write(name: "Test & loop", points: pts)
        let g = GPX.parse(Data(xml.utf8))
        XCTAssertEqual(g?.points.count, 3)
        XCTAssertEqual(g?.name, "Test & loop")
        XCTAssertEqual(g?.miles ?? 0, 1.38, accuracy: 0.02)
        XCTAssertEqual(g?.gainFt, 100)
        XCTAssertEqual(g?.lossFt, 50)
    }

    func testCSVExport() throws {
        let (s, l, _) = try sellerWithListing()
        _ = try s.purchase(listingID: l.id, idempotencyKey: "csv", buyer: UUID())
        let csv = s.ledgerCSV()
        XCTAssertTrue(csv.hasPrefix("date,order,seller,kind,account,cents,note"))
        XCTAssertEqual(csv.split(separator: "\n").count, 5)
    }
}
