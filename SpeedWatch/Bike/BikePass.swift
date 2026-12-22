import Foundation
import SwiftUI

/// Which UCSC trails you can see. Legal and widely published trails are always
/// open; the local-knowledge ones come with CurveCrew Premium. (This replaced
/// the separate Trail Pass and All Access plans when Premium launched.)
@MainActor
final class BikePass {
    static let shared = BikePass()
    private let hasPremium: @MainActor () -> Bool

    init(hasPremium: @escaping @MainActor () -> Bool = { Premium.isActive }) { self.hasPremium = hasPremium }

    func isUnlocked(_ t: BikeTrail) -> Bool { !t.isPremium || hasPremium() }

    func name(_ t: BikeTrail) -> String { isUnlocked(t) ? t.name : "Locals-only trail" }
}

/// Shown instead of a locked trail's page. Turns into the trail as soon as
/// Premium is bought.
struct BikeLockedView: View {
    let trail: BikeTrail

    var body: some View {
        PaywallView(feature: .bikes)
            .navigationTitle("Locals-only trail")
    }
}
