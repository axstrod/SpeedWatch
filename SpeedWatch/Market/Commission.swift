import Foundation

/// Who pays the card processor's fee.
enum ProcessingPayer: String, Codable, CaseIterable, Identifiable {
    /// Shown to the seller before they list; deducted from their share
    /// (Stripe Connect direct charges: the seller's own Stripe account pays it).
    case seller
    /// SpeedWatch pays it out of its commission.
    case platform
    var id: Self { self }
    var title: String { self == .seller ? "Seller (disclosed)" : "SpeedWatch" }
}

/// Commission settings. Changed only from the admin dashboard, and every
/// change is logged. The server copy (market_commission_config) is the one
/// that counts in a real build; the app never sends a commission amount.
struct CommissionConfig: Codable, Hashable {
    /// Basis points: 500 = 5%.
    var standardBps = 500
    /// Optional time-limited promotional rate.
    var promoBps: Int?
    var promoEnds: Date?
    /// Special seller agreements (seller id -> bps).
    var sellerBps: [UUID: Int] = [:]
    var processingPayer: ProcessingPayer = .seller
    /// Card fee assumption: 2.9% + 30¢ (Stripe's standard US card rate).
    var cardBps = 290
    var cardFixedCents = 30
    /// Days a sale is held before the seller can be paid (refund window).
    var holdDays = 7

    static let maxBps = 3000

    /// The rate that applies to this seller now: seller agreement, else promo, else standard.
    func rate(for seller: UUID?, now: Date = Date()) -> Int {
        if let seller, let s = sellerBps[seller] { return s }
        if let p = promoBps, promoEnds.map({ $0 > now }) ?? true { return p }
        return standardBps
    }
}

/// Every number for one sale, worked out once and stored on the order.
struct CommissionQuote: Codable, Hashable {
    var priceCents: Int
    var rateBps: Int
    var commissionCents: Int
    var processingCents: Int
    var processingPayer: ProcessingPayer
    var sellerNetCents: Int
    var platformNetCents: Int

    /// What the buyer pays. The commission is taken from the seller's price, never added on top.
    var buyerPaysCents: Int { priceCents }
}

enum Commission {
    /// Whole-cent rounding, half up: 5% of $12.50 = 62.5¢ -> 63¢.
    static func percent(_ cents: Int, bps: Int) -> Int {
        (cents * bps + 5_000) / 10_000
    }

    static func processingFee(_ cents: Int, config: CommissionConfig) -> Int {
        cents <= 0 ? 0 : percent(cents, bps: config.cardBps) + config.cardFixedCents
    }

    static func quote(priceCents: Int, seller: UUID?, config: CommissionConfig, now: Date = Date()) -> CommissionQuote {
        let price = max(0, priceCents)
        let bps = min(max(config.rate(for: seller, now: now), 0), CommissionConfig.maxBps)
        let commission = percent(price, bps: bps)
        let fee = processingFee(price, config: config)
        let sellerNet: Int
        let platformNet: Int
        switch config.processingPayer {
        case .seller:
            sellerNet = price - commission - fee
            platformNet = commission
        case .platform:
            sellerNet = price - commission
            platformNet = commission - fee
        }
        return CommissionQuote(priceCents: price, rateBps: bps, commissionCents: commission, processingCents: fee,
                               processingPayer: config.processingPayer, sellerNetCents: sellerNet, platformNetCents: platformNet)
    }

    /// Lowest price at which the platform's net is above zero when it pays processing.
    static func breakEvenCents(config: CommissionConfig) -> Int? {
        let spread = config.standardBps - config.cardBps
        guard spread > 0 else { return nil }
        return Int((Double(config.cardFixedCents) * 10_000 / Double(spread)).rounded(.up))
    }

    static func bpsText(_ bps: Int) -> String {
        if bps % 100 == 0 { return "\(bps / 100)%" }
        var s = String(format: "%.2f", Double(bps) / 100)
        while s.hasSuffix("0") { s.removeLast() }
        return s + "%"
    }
}
