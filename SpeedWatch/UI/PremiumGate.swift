import SwiftUI

/// Wraps a Premium screen. While Premium is free for everyone (launch) or
/// active, it shows the screen; otherwise a short explainer of what's
/// behind it. Premium features (John, 2026-12-20): OBD-II link, cornering
/// coach, road trip planner, "Describe your drive", bike rankings, plus
/// Apex and the locals-only trails.
struct PremiumGate<Content: View>: View {
    let feature: String
    let blurb: String
    let icon: String
    @ViewBuilder var content: () -> Content

    init(_ feature: String, blurb: String, icon: String = "crown.fill", @ViewBuilder content: @escaping () -> Content) {
        self.feature = feature; self.blurb = blurb; self.icon = icon; self.content = content
    }

    var body: some View {
        if Premium.isActive {
            content()
        } else {
            PremiumLockedView(feature: feature, blurb: blurb, icon: icon)
        }
    }
}

struct PremiumLockedView: View {
    let feature: String
    let blurb: String
    var icon = "crown.fill"

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: icon).font(.system(size: 44)).foregroundStyle(Theme.accent)
            Text(feature).font(.title2.bold())
            Text(blurb).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Label("Part of SpeedWatch Premium", systemImage: "crown.fill")
                .font(.headline).foregroundStyle(.orange)
            Text("Drive tracking, camera alerts, navigation, your garage, meets and clubs stay free.")
                .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .appBackground()
        .accessibilityIdentifier("premiumLocked")
    }
}
