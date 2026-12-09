import SwiftUI
import UIKit

/// User-chosen look: accent colour, background colour, font style, weight and
/// size. Saved on the phone; every screen reads it through `Theme`.
@Observable
final class Appearance {
    static let shared = Appearance()
    static let defaultAccent = "#FF9E17"   // signal amber

    enum FontStyle: String, CaseIterable, Identifiable {
        case classic, rounded, serif, typewriter
        var id: Self { self }
        var title: String {
            switch self { case .classic: "Classic"; case .rounded: "Rounded"; case .serif: "Serif"; case .typewriter: "Typewriter" }
        }
        var design: Font.Design {
            switch self { case .classic: .default; case .rounded: .rounded; case .serif: .serif; case .typewriter: .monospaced }
        }
    }

    enum Weight: String, CaseIterable, Identifiable {
        case light, regular, bold
        var id: Self { self }
        var title: String { rawValue.capitalized }
        var fontWeight: Font.Weight? {
            switch self { case .light: .light; case .regular: nil; case .bold: .semibold }
        }
    }

    /// Text size steps, mapped onto Dynamic Type so layouts keep working.
    static let sizes: [(title: String, size: DynamicTypeSize)] = [
        ("Small", .small), ("Medium", .medium), ("Default", .large),
        ("Large", .xLarge), ("Larger", .xxLarge), ("Largest", .xxxLarge),
    ]

    struct Preset: Identifiable {
        let id: String
        let name: String
        let accent: String
        let background: String?
        let font: FontStyle
    }

    static let presets: [Preset] = [
        Preset(id: "dash", name: "Dash", accent: Appearance.defaultAccent, background: nil, font: .classic),
        Preset(id: "cabin", name: "Cabin", accent: "#E0893A", background: "#2A1D15", font: .serif),
        Preset(id: "cream", name: "Coffee & cream", accent: "#8B5A2B", background: "#F4ECDD", font: .serif),
        Preset(id: "forest", name: "Forest", accent: "#7CC47F", background: "#13211A", font: .rounded),
        Preset(id: "coast", name: "Coast", accent: "#4FC3F7", background: "#0F1B2B", font: .rounded),
        Preset(id: "rose", name: "Rose", accent: "#D9577F", background: "#FFF0F3", font: .rounded),
        Preset(id: "garage", name: "Garage", accent: "#E53935", background: "#1A1A1A", font: .typewriter),
    ]

    var accentHex: String { didSet { save("appearanceAccent", accentHex) } }
    /// nil = the standard dark/system background.
    var backgroundHex: String? { didSet { save("appearanceBackground", backgroundHex ?? "") } }
    var font: FontStyle { didSet { save("appearanceFont", font.rawValue) } }
    var weight: Weight { didSet { save("appearanceWeight", weight.rawValue) } }
    /// Index into `sizes`.
    var sizeIndex: Int { didSet { save("appearanceSize", sizeIndex) } }

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        accentHex = RGB(hex: defaults.string(forKey: "appearanceAccent") ?? "") != nil
            ? defaults.string(forKey: "appearanceAccent")! : Self.defaultAccent
        let bg = defaults.string(forKey: "appearanceBackground") ?? ""
        backgroundHex = RGB(hex: bg) != nil ? bg : nil
        font = FontStyle(rawValue: defaults.string(forKey: "appearanceFont") ?? "") ?? .classic
        weight = Weight(rawValue: defaults.string(forKey: "appearanceWeight") ?? "") ?? .regular
        let s = defaults.object(forKey: "appearanceSize") as? Int ?? 2
        sizeIndex = Self.sizes.indices.contains(s) ? s : 2
    }

    private func save(_ key: String, _ value: Any) { defaults.set(value, forKey: key) }

    // MARK: Derived

    var accent: Color { (RGB(hex: accentHex) ?? RGB(hex: Self.defaultAccent)!).color }
    var background: RGB? { backgroundHex.flatMap(RGB.init(hex:)) }
    var isLightBackground: Bool { (background?.luminance ?? 0) > 0.5 }
    var typeSize: DynamicTypeSize { Self.sizes[sizeIndex].size }

    /// Panels over the map: a step off the background toward the text colour.
    var panel: Color {
        guard let bg = background else { return Color(white: 0.09) }
        return bg.mixed(with: isLightBackground ? .black : .white, amount: 0.06).color
    }

    /// Colour scheme: a custom background decides light or dark text; otherwise
    /// the Display setting does.
    func scheme(for mode: DisplayMode) -> ColorScheme? {
        if mode == .system && background == nil { return nil }
        if background != nil { return isLightBackground ? .light : .dark }
        return mode.scheme
    }

    func apply(_ p: Preset) {
        accentHex = p.accent
        backgroundHex = p.background
        font = p.font
    }

    func reset() {
        apply(Self.presets[0])
        weight = .regular
        sizeIndex = 2
    }

    var isDefault: Bool {
        accentHex == Self.defaultAccent && backgroundHex == nil && font == .classic && weight == .regular && sizeIndex == 2
    }
}

/// An sRGB colour with 0–1 channels, stored as "#RRGGBB".
struct RGB: Equatable {
    var r: Double, g: Double, b: Double

    init(r: Double, g: Double, b: Double) {
        self.r = min(max(r, 0), 1); self.g = min(max(g, 0), 1); self.b = min(max(b, 0), 1)
    }

    init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt32(s, radix: 16) else { return nil }
        self.init(r: Double((v >> 16) & 0xFF) / 255, g: Double((v >> 8) & 0xFF) / 255, b: Double(v & 0xFF) / 255)
    }

    init(_ color: Color) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
        self.init(r: Double(r), g: Double(g), b: Double(b))
    }

    var hex: String {
        String(format: "#%02X%02X%02X", Int((r * 255).rounded()), Int((g * 255).rounded()), Int((b * 255).rounded()))
    }

    var color: Color { Color(red: r, green: g, blue: b) }

    /// WCAG relative luminance, 0 (black) to 1 (white).
    var luminance: Double {
        func lin(_ c: Double) -> Double { c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
    }

    func mixed(with other: RGB, amount t: Double) -> RGB {
        RGB(r: r + (other.r - r) * t, g: g + (other.g - g) * t, b: b + (other.b - b) * t)
    }

    static let black = RGB(r: 0, g: 0, b: 0)
    static let white = RGB(r: 1, g: 1, b: 1)
}

/// Paints the chosen background behind a screen's list or scroll view.
struct AppBackground: ViewModifier {
    var look = Appearance.shared
    func body(content: Content) -> some View {
        if let bg = look.background {
            content
                .scrollContentBackground(.hidden)
                .background(bg.color.ignoresSafeArea())
        } else {
            content
        }
    }
}

extension View {
    func appBackground() -> some View { modifier(AppBackground()) }
}
