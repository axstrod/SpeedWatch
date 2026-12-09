import SwiftUI

/// Dash-style look: dark by default, one accent, numbers read as instruments.
enum Theme {
    /// The single accent colour (signal amber unless changed in You › Appearance).
    static var accent: Color { Appearance.shared.accent }
    static var panel: Color { Appearance.shared.panel }
    static var panelStroke: Color { Color.primary.opacity(0.10) }
    static var dim: Color { Color.primary.opacity(0.55) }

    /// Telemetry numerals.
    static func instrument(_ size: CGFloat, weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
    /// Condensed caps for labels.
    static func label(_ style: Font.TextStyle = .caption) -> Font {
        .system(style).weight(.semibold).width(.condensed)
    }
}

/// Display mode, set in You › Settings.
enum DisplayMode: String, CaseIterable, Identifiable {
    case dark, night, system
    var id: Self { self }
    var title: String {
        switch self { case .dark: "Dark"; case .night: "Night (dimmed)"; case .system: "Match phone" }
    }
    var scheme: ColorScheme? { self == .system ? nil : .dark }
    /// Night mode dims the whole UI for dawn and dusk runs.
    var dimming: Double { self == .night ? 0.38 : 0 }
}

/// Dark panel used for bars over the map.
struct DashPanel: ViewModifier {
    var radius: CGFloat = 14
    func body(content: Content) -> some View {
        content
            .background(Theme.panel.opacity(0.92), in: .rect(cornerRadius: radius))
            .overlay(RoundedRectangle(cornerRadius: radius).stroke(Theme.panelStroke, lineWidth: 1))
    }
}

extension View {
    func dashPanel(radius: CGFloat = 14) -> some View { modifier(DashPanel(radius: radius)) }
}

/// Small caps section label: "BOOKMARKS".
struct DashLabel: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text.uppercased())
            .font(Theme.label(.caption2))
            .tracking(1.2)
            .foregroundStyle(Theme.dim)
    }
}
