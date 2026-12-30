import UIKit

/// Asks once before anything is sent to the AI service (App Review 5.1.2(i):
/// say what goes to a third-party AI and get permission first). The answer is
/// kept; it can be changed in You › Privacy. Declining keeps every feature
/// working with the phone's own answers.
@MainActor
enum AIConsent {
    nonisolated static let defaultsKey = "aiConsent"          // "yes" / "no"; missing = not asked yet

    /// Edge Functions that send the user's content to Claude (Anthropic).
    nonisolated static let aiFunctions: Set<String> = ["spot-car", "road-finder"]

    static var granted: Bool { UserDefaults.standard.string(forKey: defaultsKey) == "yes" }
    static var decided: Bool { UserDefaults.standard.string(forKey: defaultsKey) != nil }
    static func set(_ allowed: Bool) { UserDefaults.standard.set(allowed ? "yes" : "no", forKey: defaultsKey) }

    nonisolated static let explanation = "To name a car from your photo, or to pick roads for what you describe, CurveCrew sends the photo (licence plates blurred, location removed) or your question and a list of nearby roads to Claude, an AI model made by Anthropic. Nothing is used to identify you, and CurveCrew doesn't keep the photo or the question. If you say no, the phone answers on its own."

    /// True when the call may go ahead. Asks the first time.
    static func ensure(for function: String) async -> Bool {
        guard aiFunctions.contains(function) else { return true }
        if decided { return granted }
        #if DEBUG
        // CI and screenshot runs drive the app with -SW… launch arguments.
        if ProcessInfo.processInfo.arguments.contains(where: { $0.hasPrefix("-SW") }) { return true }
        #endif
        guard let top = topViewController() else { return false }
        let allowed: Bool = await withCheckedContinuation { cont in
            let alert = UIAlertController(title: "Use AI answers?", message: explanation, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "Not now", style: .cancel) { _ in cont.resume(returning: false) })
            alert.addAction(UIAlertAction(title: "Allow", style: .default) { _ in cont.resume(returning: true) })
            top.present(alert, animated: true)
        }
        set(allowed)
        return allowed
    }

    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let window = scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? scenes.first?.windows.first
        var top = window?.rootViewController
        while let next = top?.presentedViewController, !next.isBeingDismissed { top = next }
        return top
    }
}

/// Credit for the open data the app is built on (OpenStreetMap's license requires it).
enum DataCredits {
    static let short = "Road data © OpenStreetMap contributors."
    static let text = "Road and trail lines, stop signs and speed limits © OpenStreetMap contributors, under the Open Database License. Cameras, school zones, intersections and some traffic lights: City of San José. More signs and signals: City and County of San Francisco, City of Mountain View, and California Department of Transportation (CC BY 4.0, adapted). Weather: National Weather Service. Road closures: Caltrans. Elevation: Open-Meteo and USGS. None of them endorse CurveCrew."
    /// For the traffic signs layer. Name every source whose records are in the files.
    static let signs = "Government records: City of San José, City and County of San Francisco, City of Mountain View, and California Department of Transportation (Caltrans, CC BY 4.0, adapted). Everything else © OpenStreetMap contributors, added by the community."
    static let osm = URL(string: "https://www.openstreetmap.org/copyright")!
}

/// Published policy pages (source in website/).
enum LegalLinks {
    static let privacy = URL(string: "https://curvecrew.com/privacy")!
    static let terms = URL(string: "https://curvecrew.com/terms")!
}
