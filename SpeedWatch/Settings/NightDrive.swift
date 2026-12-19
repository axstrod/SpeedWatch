import CoreLocation
import MapKit
import Observation
import SwiftUI

/// Night-drive mode: dark, dimmed and shifted to red so your eyes stay
/// adjusted to the dark road. Off, on, or automatic from sunset to sunrise.
@MainActor
@Observable
final class NightDrive {
    static let shared = NightDrive()

    enum Mode: String, CaseIterable, Identifiable {
        case off, on, auto
        var id: Self { self }
        var title: String {
            switch self { case .off: "Off"; case .on: "On"; case .auto: "Sunset to sunrise" }
        }
    }

    var mode: Mode { didSet { UserDefaults.standard.set(mode.rawValue, forKey: "nightDrive") } }
    /// 0...1: how strongly colours shift to red.
    var redness: Double { didSet { UserDefaults.standard.set(redness, forKey: "nightDriveRed") } }
    /// Bumped every minute so "auto" flips at sunset without a relaunch.
    private(set) var clock = Date()
    @ObservationIgnored private var timer: Timer?

    init() {
        mode = Mode(rawValue: UserDefaults.standard.string(forKey: "nightDrive") ?? "") ?? .off
        redness = UserDefaults.standard.object(forKey: "nightDriveRed") as? Double ?? 0.8
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.clock = Date() }
        }
        #if DEBUG
        if let m = UserDefaults.standard.string(forKey: "SWNightDrive").flatMap(Mode.init(rawValue:)) { mode = m }
        #endif
    }

    var isActive: Bool {
        switch mode {
        case .off: false
        case .on: true
        case .auto: Self.isDark(at: clock, near: CLLocationManager().location?.coordinate)
        }
    }

    /// Sun below the horizon (civil twilight counts as light).
    nonisolated static func isDark(at date: Date, near c: CLLocationCoordinate2D?) -> Bool {
        let p = c ?? CLLocationCoordinate2D(latitude: 37.34, longitude: -121.89)   // San José if location is unknown
        return SunCalc.position(at: date, lat: p.latitude, lng: p.longitude).elevation < -6
    }

    /// Multiplier for every colour on screen: white becomes deep red.
    var multiply: Color {
        let g = 1 - 0.85 * redness
        return Color(red: 1, green: g, blue: g * 0.85)
    }

    /// Map look while active: muted standard map, no points of interest.
    static let mapStyle: MapStyle = .standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll)
}

/// Settings row: You > Night drive.
struct NightDriveSettings: View {
    @State private var night = NightDrive.shared

    var body: some View {
        Form {
            Section {
                Picker("Night drive", selection: $night.mode) {
                    ForEach(NightDrive.Mode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.inline)
                .accessibilityIdentifier("nightDriveMode")
            } footer: {
                Text("Darkens the whole app and shifts it to red, which keeps your night vision on dark roads. The map switches to a muted style. \"Sunset to sunrise\" turns it on by itself.")
            }
            Section("How red") {
                Slider(value: $night.redness, in: 0.3...1) { Text("Redness") }
                HStack(spacing: 0) {
                    ForEach([Color.white, Theme.accent, .green, .blue], id: \.self) { c in
                        Rectangle().fill(c).frame(height: 28)
                    }
                }
                .colorMultiply(night.multiply)
                .clipShape(.rect(cornerRadius: 6))
                .accessibilityHidden(true)
            }
            Section {
                Label(night.isActive ? "On right now" : "Off right now", systemImage: night.isActive ? "moon.fill" : "sun.max")
            }
        }
        .appBackground()
        .navigationTitle("Night drive")
    }
}
