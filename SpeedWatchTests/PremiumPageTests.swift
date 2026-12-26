import StoreKitTest
import SwiftUI
import XCTest
@testable import SpeedWatch

/// The Premium page on screen with real plans from Apple's local test store:
/// scroll it end to end and restore, as a free user, a subscriber, and after
/// the plan ends. tools/ci/premium-tests.sh runs this in a Release build too.
@MainActor
final class PremiumPageTests: XCTestCase {
    private var window: UIWindow!

    override func tearDown() async throws { window?.isHidden = true; window = nil }

    private func settle(_ seconds: Double) async { try? await Task.sleep(for: .seconds(seconds)) }

    private func scrollView(in v: UIView) -> UIScrollView? {
        if let s = v as? UIScrollView, s.contentSize.height > s.bounds.height { return s }
        for sub in v.subviews { if let s = scrollView(in: sub) { return s } }
        return nil
    }

    private func scroll(_ s: UIScrollView, toEnd: Bool) async {
        let y = toEnd ? s.contentSize.height - s.bounds.height + s.adjustedContentInset.bottom : -s.adjustedContentInset.top
        s.setContentOffset(CGPoint(x: 0, y: y), animated: true)
        await settle(0.8)
    }

    private func snapshot(_ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"] else { return }
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        try? image.pngData()?.write(to: URL(fileURLWithPath: dir + "/premium-\(name).png"))
    }

    func testScrollAndRestore() async throws {
        guard let session = try? SKTestSession(configurationFileNamed: "CurveCrew") else {
            throw XCTSkip("the local test store isn't available here")
        }
        session.resetToDefaultState()
        session.disableDialogs = true
        session.clearTransactions()
        defer { session.clearTransactions() }
        let store = PremiumStore.shared
        await store.refresh()
        await store.loadProducts()
        guard store.products.count == 4 else { throw XCTSkip("no StoreKit test products on this simulator") }

        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        window = UIWindow(windowScene: scene)
        window.windowLevel = .alert
        window.overrideUserInterfaceStyle = .dark
        window.rootViewController = UIHostingController(rootView: NavigationStack { PaywallView() }.tint(Theme.accent))
        window.isHidden = false
        await settle(2)
        snapshot("plans")
        let page = try XCTUnwrap(scrollView(in: window))

        func round(_ who: String, expect notice: PremiumStore.Notice) async {
            for _ in 0..<5 {
                await scroll(page, toEnd: true)
                await store.restore()
                XCTAssertEqual(store.notice, notice, who)
                await settle(0.5)
                await scroll(page, toEnd: false)
            }
            await scroll(page, toEnd: true)
            snapshot(who)
        }

        await round("free", expect: .nothingToRestore)
        await store.buy(.yearly)
        XCTAssertEqual(store.plan, .yearly)
        await round("subscriber", expect: .restored)
        await store.buy(.lifetime)
        XCTAssertEqual(store.plan, .lifetime)
        await round("lifetime", expect: .restored)

        for t in session.allTransactions() { try session.refundTransaction(identifier: t.identifier) }
        for _ in 0..<20 where store.isActive { await settle(0.25); await store.refresh() }
        await round("ended", expect: .nothingToRestore)
    }
}
