import Foundation
import Observation
import StoreKit

/// Is Premium on? The only switch: every Premium screen and feature asks here.
@MainActor
enum Premium {
    static var isActive: Bool { PremiumStore.shared.isActive }
}

/// The four ways to buy Premium. They all unlock the same things.
enum PremiumPlan: String, CaseIterable, Identifiable {
    case weekly, monthly
    /// The product ID ends in "annual"; people see "Yearly".
    case yearly = "annual"
    case lifetime

    /// Product IDs in App Store Connect (docs/Premium-setup.md)
    /// and in the "premium" Edge Function. Apple never lets an ID be reused.
    static let prefix = "com.axstrod.CurveCrew.premium."
    var id: String { Self.prefix + rawValue }

    init?(productID: String) {
        guard productID.hasPrefix(Self.prefix) else { return nil }
        self.init(rawValue: String(productID.dropFirst(Self.prefix.count)))
    }

    var title: String { self == .yearly ? "Yearly" : rawValue.capitalized }
    var period: String {
        switch self {
        case .weekly: "a week"
        case .monthly: "a month"
        case .yearly: "a year"
        case .lifetime: "once"
        }
    }
    var renews: Bool { self != .lifetime }
}

/// Buys, restores and checks Premium with StoreKit. Apple signs every purchase
/// and StoreKit checks the signature on the phone, so there's no flag in
/// settings to flip. Works offline: iOS keeps the receipts.
///
/// The server keeps its own copy (Edge Function "premium"), because "Describe
/// your drive" costs money per question and the server won't take the app's word.
@MainActor
@Observable
final class PremiumStore {
    static let shared = PremiumStore()

    enum Notice: Equatable { case pending, failed(String), restored, nothingToRestore }

    /// What this Apple Account owns now. A lifetime purchase wins over a subscription.
    var plan: PremiumPlan? { showingFreeVersion ? nil : owned }
    private(set) var owned: PremiumPlan?
    /// Admins testing with free test purchases can look at the free version,
    /// because a TestFlight lifetime purchase never ends. It can only turn
    /// Premium off, and Restore purchases or reopening the app brings it back.
    private(set) var showingFreeVersion = false
    var canShowFreeVersion = false
    @ObservationIgnored private var isTestPurchase = false
    /// Also paying for a subscription (so it can be cancelled after buying lifetime).
    private(set) var hasSubscription = false
    private(set) var products: [PremiumPlan: Product] = [:]
    private(set) var isLoading = false
    private(set) var isBuying = false
    var notice: Notice?

    var isActive: Bool {
        #if DEBUG
        if let o = Self.debugOverride { return o }
        #endif
        return plan != nil
    }

    #if DEBUG
    /// CI drives debug builds with -SW… launch arguments and expects Premium on;
    /// `-SWPremium NO` shows what free users get. Not in TestFlight or App Store builds.
    static let debugOverride: Bool? = {
        guard ProcessInfo.processInfo.arguments.contains(where: { $0.hasPrefix("-SW") }) else { return nil }
        return UserDefaults.standard.string(forKey: "SWPremium") != "NO"
    }()
    #endif

    @ObservationIgnored private var updates: Task<Void, Never>?
    @ObservationIgnored private var signed: [String] = []
    @ObservationIgnored private var syncedKey: String?

    /// Called once at launch: listens for renewals, refunds, Ask to Buy
    /// approvals and purchases made on other devices.
    func start() {
        guard updates == nil else { return }
        updates = Task { [weak self] in
            for await result in StoreKit.Transaction.updates {
                if case .verified(let t) = result { await t.finish() }
                await self?.refresh()
            }
        }
        Task { await refresh() }
    }

    /// Re-reads what's owned. Runs at launch, on every return to the app and after purchases.
    func refresh() async {
        var plans: Set<PremiumPlan> = []
        var sandbox = false
        var jws: [String] = []
        // Apple's own list: leaves out expired and refunded ones, keeps the billing grace period.
        for await result in StoreKit.Transaction.currentEntitlements {
            guard case .verified(let t) = result, t.revocationDate == nil,
                  let p = PremiumPlan(productID: t.productID) else { continue }
            plans.insert(p)
            if t.environment != .production { sandbox = true }
            jws.append(result.jwsRepresentation)
        }
        let best = Self.best(plans)
        if owned != best { owned = best }
        hasSubscription = plans.contains { $0.renews }
        isTestPurchase = sandbox
        signed = jws.sorted()
        if best == nil { OBDLink.shared.premiumEnded() }
        await sync()
    }

    /// Asks the server whether this account is an admin, only for test purchases.
    func checkFreeVersionSwitch() async {
        guard owned != nil, isTestPurchase, Supabase.shared.isSignedIn else { canShowFreeVersion = false; return }
        let data = try? await Supabase.shared.rest("rpc/is_admin", method: "POST", json: [String: String]())
        canShowFreeVersion = data.flatMap { try? JSONDecoder().decode(Bool.self, from: $0) } ?? false
    }

    func showFreeVersion() {
        guard canShowFreeVersion, isTestPurchase else { return }
        notice = nil
        showingFreeVersion = true
        OBDLink.shared.premiumEnded()
    }

    nonisolated static func best(_ owned: Set<PremiumPlan>) -> PremiumPlan? {
        [.lifetime, .yearly, .monthly, .weekly].first { owned.contains($0) }
    }

    func loadProducts() async {
        guard products.count < PremiumPlan.allCases.count, !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        let found = (try? await Product.products(for: PremiumPlan.allCases.map(\.id))) ?? []
        for p in found { if let plan = PremiumPlan(productID: p.id) { products[plan] = p } }
    }

    func buy(_ p: PremiumPlan) async {
        guard let product = products[p], !isBuying else { return }
        isBuying = true
        notice = nil
        defer { isBuying = false }
        do {
            switch try await product.purchase() {
            case .success(let result):
                guard case .verified(let t) = result else {
                    notice = .failed("Apple couldn't verify this purchase. Try Restore purchases.")
                    return
                }
                showingFreeVersion = false
                await refresh()
                await t.finish()
            case .pending: notice = .pending
            case .userCancelled: break
            @unknown default: break
            }
        } catch {
            notice = .failed(error.localizedDescription)
        }
    }

    /// Reads what this Apple Account owns. iOS keeps that list up to date by
    /// itself, on new phones too. Don't call AppStore.sync() here: it opens
    /// Apple's sign-in, and the TestFlight app crashed there (2026-12-25).
    func restore() async {
        guard !isBuying else { return }
        isBuying = true
        notice = nil
        defer { isBuying = false }
        await refresh()
        showingFreeVersion = false
        notice = plan == nil ? .nothingToRestore : .restored
    }

    /// Shows the server our Apple-signed purchases, once per account and receipt.
    /// Buying never needs an account; without one there's nothing to sync yet.
    /// Returns true when the server agrees this account has Premium.
    @discardableResult
    func sync(force: Bool = false) async -> Bool {
        guard !signed.isEmpty, let user = Supabase.shared.session?.userID else { return false }
        let key = user + signed.joined()
        if !force, key == syncedKey { return true }
        struct Answer: Decodable { var premium: Bool }
        guard let data = try? await Supabase.shared.function("premium", json: ["transactions": signed]),
              let a = try? JSONDecoder().decode(Answer.self, from: data) else { return false }
        syncedKey = a.premium ? key : nil
        return a.premium
    }

    /// Yearly against twelve months of monthly, in whole percent, from the
    /// store's own prices (so it's right in every country).
    nonisolated static func savings(yearly: Decimal, monthly: Decimal) -> Int? {
        guard monthly > 0, yearly < monthly * 12 else { return nil }
        let f = NSDecimalNumber(decimal: 1 - yearly / (monthly * 12)).doubleValue
        let pct = Int((f * 100).rounded(.down))
        return pct > 0 ? pct : nil
    }
}
