import SwiftUI

/// You › Appearance: make the app feel like yours. Live preview at the top,
/// one-tap themes, then full-spectrum colour pickers (grid, spectrum and RGB
/// sliders) for the accent and background, and font style, weight and size.
struct AppearanceScreen: View {
    @Bindable var look = Appearance.shared

    var body: some View {
        List {
            Section {
                AppearancePreview()
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
            }

            Section("Themes") {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(Appearance.presets) { p in
                            Button { withAnimation { look.apply(p) } } label: { PresetSwatch(preset: p, selected: isSelected(p)) }
                                .buttonStyle(.plain)
                                .accessibilityLabel("\(p.name) theme")
                                .accessibilityAddTraits(isSelected(p) ? .isSelected : [])
                        }
                    }
                    .padding(.vertical, 6)
                }
            }

            Section {
                ColorPicker(selection: accent, supportsOpacity: false) {
                    Label("Accent colour", systemImage: "paintbrush.pointed")
                }
                .accessibilityIdentifier("accentPicker")
                Toggle(isOn: customBackground) {
                    Label("Custom background", systemImage: "rectangle.fill")
                }
                if look.backgroundHex != nil {
                    ColorPicker(selection: background, supportsOpacity: false) {
                        Label("Background colour", systemImage: "drop")
                    }
                    .accessibilityIdentifier("backgroundPicker")
                }
            } header: {
                Text("Colours")
            } footer: {
                Text("Tap a colour circle, then use Grid, Spectrum or Sliders (red, green, blue, or a hex code) to pick any shade. Text switches between light and dark to stay readable on your background.")
            }

            Section("Font") {
                Picker("Style", selection: $look.font) {
                    ForEach(Appearance.FontStyle.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("fontStyle")
                Picker("Weight", selection: $look.weight) {
                    ForEach(Appearance.Weight.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Text size")
                        Spacer()
                        Text(Appearance.sizes[look.sizeIndex].title).foregroundStyle(.secondary)
                    }
                    HStack {
                        Image(systemName: "textformat.size.smaller")
                        Slider(value: sizeValue, in: 0...Double(Appearance.sizes.count - 1), step: 1)
                            .accessibilityLabel("Text size")
                            .accessibilityValue(Appearance.sizes[look.sizeIndex].title)
                        Image(systemName: "textformat.size.larger")
                    }
                    .foregroundStyle(.secondary)
                }
            }

            Section {
                Button("Reset to the standard look", role: .destructive) { withAnimation { look.reset() } }
                    .disabled(look.isDefault)
            }
        }
        .appBackground()
        .navigationTitle("Appearance")
    }

    private func isSelected(_ p: Appearance.Preset) -> Bool {
        p.accent == look.accentHex && p.background == look.backgroundHex && p.font == look.font
    }

    private var accent: Binding<Color> {
        Binding(get: { look.accent }, set: { look.accentHex = RGB($0).hex })
    }

    private var background: Binding<Color> {
        Binding(get: { look.background?.color ?? Color(white: 0.1) }, set: { look.backgroundHex = RGB($0).hex })
    }

    private var customBackground: Binding<Bool> {
        Binding(get: { look.backgroundHex != nil },
                set: { look.backgroundHex = $0 ? (look.backgroundHex ?? "#2A1D15") : nil })
    }

    private var sizeValue: Binding<Double> {
        Binding(get: { Double(look.sizeIndex) }, set: { look.sizeIndex = Int($0.rounded()) })
    }
}

/// Mini dash showing the current choices.
private struct AppearancePreview: View {
    var look = Appearance.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                DashLabel("Preview")
                Spacer()
                Image(systemName: "house.fill").foregroundStyle(Theme.accent)
            }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("42").font(Theme.instrument(44, weight: .bold))
                Text("mph").font(Theme.label(.subheadline)).foregroundStyle(Theme.dim)
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text("Skyline Blvd").font(.headline)
                    Text("Next: left 3 tightening").font(.footnote).foregroundStyle(.secondary)
                }
            }
            HStack {
                Text("Where to?")
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .dashPanel(radius: 10)
                Spacer()
                Text("Start")
                    .font(.headline)
                    .padding(.horizontal, 22).padding(.vertical, 9)
                    .background(Theme.accent, in: .capsule)
                    .foregroundStyle(RGB(Theme.accent).luminance > 0.5 ? Color.black : Color.white)
            }
        }
        .padding(16)
        .background(look.background?.color ?? Color(white: 0.05), in: .rect(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(Theme.panelStroke))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Preview of the current look")
    }
}

private struct PresetSwatch: View {
    let preset: Appearance.Preset
    let selected: Bool

    var body: some View {
        let bg = preset.background.flatMap(RGB.init(hex:)) ?? RGB(r: 0.07, g: 0.07, b: 0.07)
        let fg: Color = bg.luminance > 0.5 ? .black : .white
        VStack(spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 12).fill(bg.color)
                VStack(spacing: 4) {
                    Text("Aa").font(.system(size: 20, weight: .semibold, design: preset.font.design)).foregroundStyle(fg)
                    Capsule().fill((RGB(hex: preset.accent) ?? .white).color).frame(width: 30, height: 6)
                }
            }
            .frame(width: 70, height: 64)
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(selected ? Theme.accent : Color.primary.opacity(0.15), lineWidth: selected ? 3 : 1))
            Text(preset.name).font(.caption).lineLimit(1).foregroundStyle(.primary)
        }
        .frame(width: 78)
    }
}
