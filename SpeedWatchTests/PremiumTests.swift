import StoreKit
import StoreKitTest
import XCTest
@testable import SpeedWatch

@MainActor
final class PremiumTests: XCTestCase {
    func testProductIDs() {
        XCTAssertEqual(PremiumPlan.allCases.map(\.id), ["weekly", "monthly", "annual", "lifetime"].map { "com.axstrod.CurveCrew.premium.\($0)" })
        XCTAssertEqual(PremiumPlan.allCases.map(\.title), ["Weekly", "Monthly", "Yearly", "Lifetime"])
        XCTAssertEqual(PremiumPlan(productID: "com.axstrod.CurveCrew.premium.annual"), .yearly)
        XCTAssertNil(PremiumPlan(productID: "com.other.app.premium.annual"))
        XCTAssertNil(PremiumPlan(productID: "com.axstrod.CurveCrew.premium.free"))
    }

    func testBestPlanAndSavings() {
        XCTAssertNil(PremiumStore.best([]))
        XCTAssertEqual(PremiumStore.best([.monthly, .lifetime]), .lifetime)
        let yearly = Decimal(string: "49.99")!, monthly = Decimal(string: "4.99")!
        XCTAssertEqual(PremiumStore.savings(yearly: yearly, monthly: monthly), 16)
        XCTAssertNil(PremiumStore.savings(yearly: 60, monthly: monthly), "no saving, no badge")
    }

    /// Free, then subscribed, then refunded, against Apple's local test store.
    func testBuyingUnlocksAndRefundLocks() async throws {
        guard let session = try? SKTestSession(configurationFileNamed: "CurveCrew") else {
            throw XCTSkip("the local test store isn't available here")
        }
        session.resetToDefaultState()
        session.disableDialogs = true
        session.clearTransactions()
        defer { session.clearTransactions() }
        let store = PremiumStore()
        await store.refresh()
        XCTAssertFalse(store.isActive, "free users start locked")

        await store.loadProducts()
        // Some simulators can't reach the local test store at all; that says nothing about the app.
        guard store.products.count == 4 else { throw XCTSkip("no StoreKit test products on this simulator") }
        await store.buy(.monthly)
        XCTAssertNil(store.notice)
        XCTAssertEqual(store.plan, .monthly)
        XCTAssertTrue(store.isActive)

        // A reinstalled app starts with nothing and gets it back.
        let reinstalled = PremiumStore()
        await reinstalled.restore()
        XCTAssertEqual(reinstalled.plan, .monthly)
        XCTAssertEqual(reinstalled.notice, .restored)

        // A test purchase can look at the free version, and Restore ends that.
        XCTAssertTrue(store.canShowFreeVersion)
        store.showFreeVersion()
        XCTAssertFalse(store.isActive)
        XCTAssertNil(store.plan)
        await store.refresh()
        XCTAssertFalse(store.isActive, "coming back to the app doesn't end it")
        await store.restore()
        XCTAssertEqual(store.plan, .monthly)
        XCTAssertEqual(store.notice, .restored)

        let bought = try XCTUnwrap(session.allTransactions().first)
        try session.refundTransaction(identifier: bought.identifier)
        for _ in 0..<20 where store.isActive {
            try await Task.sleep(for: .milliseconds(250))
            await store.refresh()
        }
        XCTAssertFalse(store.isActive, "a refund locks Premium again")
        XCTAssertFalse(store.canShowFreeVersion, "nothing to hide without a purchase")
        await store.restore()
        XCTAssertEqual(store.notice, .nothingToRestore)
        XCTAssertFalse(store.isBuying)
    }
}
