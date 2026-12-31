import SwiftUI

/// You › Car screens: the ways CurveCrew shows up in a car, and how to set each one up.
struct CarScreenSettings: View {
    @State private var car = CarScreen.shared

    var body: some View {
        List {
            Section {
                Text("Your speed, the limit, the next turn and cameras show on the CarPlay Dashboard (the split-screen view) while a drive runs. Needs iOS 26 or later and \"Speed on the lock screen\" turned on.")
                step(1, "In the Shortcuts app, open Automation and add a new one.")
                step(2, "Pick CarPlay, then Connects, then Run Immediately.")
                step(3, "Add the CurveCrew action \"Start a drive in the car\".")
                Text("After that the card comes up when you plug in, without opening CurveCrew. It needs Location set to Always.")
                    .font(.footnote).foregroundStyle(.secondary)
            } header: { Text("CarPlay: drive card") }

            Section {
                Text("Shows the closest good road next to the Dashboard. On your iPhone open Settings, General, CarPlay, pick your car, then Widgets, and add CurveCrew.")
            } header: { Text("CarPlay: widget") }

            Section {
                Toggle("Big drive view", isOn: $car.enabled)
                    .accessibilityIdentifier("carScreenToggle")
                Text("Connect the phone to a screen with an HDMI adapter or AirPlay and keep CurveCrew open. The screen shows a large map, speed, turns and cameras. Turn this off to copy your whole phone screen instead.")
                    .font(.footnote).foregroundStyle(.secondary)
                if car.isConnected { Label("Screen connected", systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
            } header: { Text("HDMI or AirPlay screen") } footer: {
                Text("Set everything up while parked. Many car stereos hide HDMI video while the car is moving; leave that protection on.")
            }
        }
        .navigationTitle("Car screens")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func step(_ n: Int, _ text: String) -> some View {
        Label(text, systemImage: "\(n).circle.fill")
    }
}
