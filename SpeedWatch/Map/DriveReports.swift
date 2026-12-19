import CoreLocation
import MapKit
import SwiftUI

/// Waze-style one-tap reports from the Drive map: "Police ahead" and
/// "Cyclist ahead" (plus crash and hazard). Pinned where you are; police
/// pins clear after ~30 minutes unless others say they're still there.
struct DriveReportButton: View {
    @State private var open = false

    var body: some View {
        Button { open = true } label: {
            Image(systemName: "exclamationmark.bubble.fill")
                .font(.title3)
                .foregroundStyle(.orange)
                .frame(width: 50, height: 50)
                .dashPanel(radius: 25)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Report police, cyclists or a hazard")
        .accessibilityIdentifier("driveReport")
        .sheet(isPresented: $open) {
            DriveReportSheet().presentationDetents([.height(330)])
        }
    }
}

struct DriveReportSheet: View {
    var store: HazardStore = .shared
    @Environment(\.dismiss) private var dismiss
    @State private var locator = OneShotLocation()
    @State private var sending: HazardKind?
    @State private var message: String?

    private let choices: [HazardKind] = [.police, .cyclists, .crash, .debris]

    private func title(_ k: HazardKind) -> String {
        switch k {
        case .police: "Police ahead"
        case .cyclists: "Cyclist ahead"
        case .crash: "Crash"
        default: "Hazard on road"
        }
    }

    var body: some View {
        VStack(spacing: 14) {
            Text("What's ahead?").font(.headline).padding(.top, 18)
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                ForEach(choices) { k in
                    Button { Task { await send(k) } } label: {
                        VStack(spacing: 8) {
                            if sending == k { ProgressView() } else { Image(systemName: k.icon).font(.system(size: 30, weight: .bold)) }
                            Text(title(k)).font(.subheadline.weight(.bold))
                        }
                        .frame(maxWidth: .infinity, minHeight: 92)
                        .background(k.color.opacity(0.22), in: RoundedRectangle(cornerRadius: 16))
                        .overlay(RoundedRectangle(cornerRadius: 16).stroke(k.color, lineWidth: 1.5))
                        .foregroundStyle(k.color)
                    }
                    .buttonStyle(.plain)
                    .disabled(sending != nil)
                    .accessibilityIdentifier("quick-\(k.rawValue)")
                }
            }
            .padding(.horizontal)
            Text(message ?? "Pinned where you are. Passengers, tap away; drivers, keep it to one tap.")
                .font(.caption).foregroundStyle(message == nil ? Color.secondary : Color.orange)
                .multilineTextAlignment(.center).padding(.horizontal)
            Spacer(minLength: 0)
        }
    }

    private func send(_ k: HazardKind) async {
        sending = k; message = nil
        defer { sending = nil }
        guard let here = await locator.fix() else { message = "Couldn't get your location."; return }
        do {
            try await store.quickReport(k, at: here.coordinate)
            dismiss()
        } catch {
            message = MeetsModel.friendly(error)
        }
    }
}

/// Live report pins on the Drive map.
struct DriveReportPins: MapContent {
    let hazards: [RoadHazard]
    var body: some MapContent {
        ForEach(hazards) { h in
            Annotation(h.type.title, coordinate: h.coordinate, anchor: .bottom) {
                DriveReportPin(hazard: h)
            }
            .annotationTitles(.hidden)
        }
    }
}

private struct DriveReportPin: View {
    let hazard: RoadHazard
    @State private var showing = false

    var body: some View {
        Button { showing = true } label: {
            Image(systemName: hazard.type.icon)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(hazard.type.color, in: Circle())
                .overlay(Circle().stroke(.white, lineWidth: 2))
                .shadow(radius: 2)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(hazard.type.title) reported \(MeetStatus.ago(hazard.created_at))")
        .popover(isPresented: $showing) {
            ReportPinCard(hazard: hazard).presentationCompactAdaptation(.popover)
        }
    }
}

private struct ReportPinCard: View {
    let hazard: RoadHazard
    var store: HazardStore = .shared
    @Environment(\.dismiss) private var dismiss
    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(hazard.type.title, systemImage: hazard.type.icon).font(.headline).foregroundStyle(hazard.type.color)
            Text(hazard.summary()).font(.caption).foregroundStyle(.secondary)
            HStack {
                if !hazard.mine {
                    Button("Still there") { Task { await vote(true) } }.buttonStyle(.borderedProminent).tint(hazard.type.color)
                }
                Button(hazard.mine ? "It's cleared" : "Not there") { Task { await vote(false) } }.buttonStyle(.bordered)
            }
            .controlSize(.small)
            if let message { Text(message).font(.caption).foregroundStyle(.orange) }
        }
        .padding()
        .frame(minWidth: 230)
    }

    private func vote(_ still: Bool) async {
        do { try await store.vote(hazard, still: still); dismiss() } catch { message = MeetsModel.friendly(error) }
    }
}
