import CoreLocation
import MapKit
import Observation
import SwiftUI

/// Live hazards drivers report from a road. Time-limited on the server
/// (2 h, closures 6 h); "still there" extends, two "gone" votes clear.
enum HazardKind: String, CaseIterable, Identifiable, Codable {
    case gravel, wet, debris, cyclists, closed, crash, animal, police, other
    var id: Self { self }

    var title: String {
        switch self {
        case .gravel: "Gravel / sand"
        case .wet: "Wet or oily"
        case .debris: "Debris / rocks"
        case .cyclists: "Cyclists / group ride"
        case .closed: "Road closed"
        case .crash: "Crash"
        case .animal: "Animal on road"
        case .police: "Police"
        case .other: "Other"
        }
    }

    var icon: String {
        switch self {
        case .gravel: "circle.dotted"
        case .wet: "drop.fill"
        case .debris: "mountain.2"
        case .cyclists: "bicycle"
        case .closed: "xmark.octagon.fill"
        case .crash: "car.side.rear.and.collision.and.car.side.front"
        case .animal: "pawprint.fill"
        case .police: "light.beacon.max.fill"
        case .other: "exclamationmark.triangle.fill"
        }
    }

    var color: Color {
        switch self {
        case .closed, .crash: .red
        case .police: .blue
        case .cyclists: .green
        default: .orange
        }
    }
}

struct RoadHazard: Codable, Identifiable, Hashable {
    var id: UUID
    var road_id: String
    var kind: String
    var lat: Double
    var lng: Double
    var note: String?
    var created_at: Date
    var expires_at: Date
    var still: Int
    var mine: Bool

    var type: HazardKind { HazardKind(rawValue: kind) ?? .other }
    var coordinate: CLLocationCoordinate2D { .init(latitude: lat, longitude: lng) }

    /// "Gravel / sand · 12 min ago · 2 say still there"
    func summary(now: Date = Date()) -> String {
        var s = "\(MeetStatus.ago(created_at, now: now))"
        if still > 0 { s += " · \(still) say still there" }
        return s
    }
}

@MainActor
@Observable
final class HazardStore {
    static let shared = HazardStore()
    private(set) var hazards: [RoadHazard] = []
    private(set) var problem: String?
    let community: Community
    init(community: Community = .shared) { self.community = community }

    func hazards(on road: String) -> [RoadHazard] { hazards.filter { $0.road_id == road } }

    /// Loads live hazards on every road (small list; one call).
    func load() async {
        do {
            try await community.ensureSignedIn()
            let d = try await community.api.rest("rpc/live_hazards", method: "POST", json: ["p_road": NSNull()])
            hazards = try Community.decoder.decode([RoadHazard].self, from: d)
            #if DEBUG
            hazards += testHazards
            #endif
            problem = nil
        } catch {
            problem = MeetsModel.friendly(error)
        }
    }

    func report(_ kind: HazardKind, road: String, at c: CLLocationCoordinate2D, note: String) async throws {
        try await community.ensureSignedIn()
        var body: [String: Any] = ["p_road": road, "p_kind": kind.rawValue, "p_lat": c.latitude, "p_lng": c.longitude]
        let n = note.trimmingCharacters(in: .whitespacesAndNewlines)
        if !n.isEmpty { body["p_note"] = String(n.prefix(140)) }
        _ = try await community.api.rest("rpc/report_hazard", method: "POST", json: body)
        await load()
    }

    /// Road id for one-tap reports from the Drive map (any road).
    nonisolated static let driveRoad = "drive"

    /// One-tap "Police ahead" / "Cyclist ahead" from the Drive map, pinned where you are.
    func quickReport(_ kind: HazardKind, at c: CLLocationCoordinate2D) async throws {
        try await report(kind, road: Self.driveRoad, at: c, note: "")
    }

    #if DEBUG
    /// CI: a fake report so the spoken heads-up can be checked without a backend.
    @ObservationIgnored private var testHazards: [RoadHazard] = []
    func injectForTesting(_ h: RoadHazard) { testHazards.append(h); hazards.append(h) }
    #endif

    func vote(_ h: RoadHazard, still: Bool) async throws {
        _ = try await community.api.rest("rpc/vote_hazard", method: "POST", json: ["p_hazard": h.id.uuidString, "p_vote": still ? "still" : "gone"])
        await load()
    }

    /// You can report only when you're on the road: within this many metres of its line.
    nonisolated static let onRoadTolerance = 80.0

    /// Shortest distance in metres from `p` to the polyline.
    nonisolated static func distance(from p: CLLocationCoordinate2D, to line: [CLLocationCoordinate2D]) -> Double {
        guard let first = line.first else { return .infinity }
        guard line.count > 1 else { return CLLocation(latitude: p.latitude, longitude: p.longitude).distance(from: CLLocation(latitude: first.latitude, longitude: first.longitude)) }
        let proj = LocalProjection(origin: p)
        var best = Double.infinity
        var prev = proj.meters(first)
        for c in line.dropFirst() {
            let cur = proj.meters(c)
            best = min(best, LocalProjection.distanceFromOrigin(toSegment: prev, cur))
            prev = cur
        }
        return best
    }

    nonisolated static func isOnRoad(_ p: CLLocationCoordinate2D?, line: [CLLocationCoordinate2D]) -> Bool {
        guard let p else { return false }
        return distance(from: p, to: line) <= onRoadTolerance
    }

    /// Hazards ahead within `metres` of a position along a line (for spoken warnings).
    nonisolated static func ahead(_ hazards: [RoadHazard], near p: CLLocationCoordinate2D, within metres: Double) -> [RoadHazard] {
        let here = CLLocation(latitude: p.latitude, longitude: p.longitude)
        return hazards.filter { here.distance(from: CLLocation(latitude: $0.lat, longitude: $0.lng)) <= metres }
    }
}

/// Road detail section: live reports plus "Report a hazard" (only on the road).
struct HazardSection: View {
    let road: Road
    var store: HazardStore = .shared
    @State private var here: CLLocation?
    @State private var locator = OneShotLocation()
    @State private var reporting = false
    @State private var message: String?

    private var line: [CLLocationCoordinate2D] { road.geometry?.coordinates ?? [] }
    private var onRoad: Bool { HazardStore.isOnRoad(here?.coordinate, line: line) }

    var body: some View {
        Section {
            let list = store.hazards(on: road.id)
            if list.isEmpty {
                Text(store.problem ?? "No hazards reported in the last few hours.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            ForEach(list) { h in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Label(h.type.title, systemImage: h.type.icon).foregroundStyle(h.type.color).font(.headline)
                        Spacer()
                        Text(h.summary()).font(.caption).foregroundStyle(.secondary)
                    }
                    if let n = h.note { Text(n).font(.subheadline) }
                    HStack {
                        if !h.mine {
                            Button("Still there") { Task { await vote(h, true) } }.buttonStyle(.bordered).controlSize(.small)
                        }
                        Button(h.mine ? "It's cleared" : "It's gone") { Task { await vote(h, false) } }.buttonStyle(.bordered).controlSize(.small)
                        Spacer()
                        if !h.mine {
                            Menu {
                                ForEach(Community.reportReasons, id: \.self) { r in
                                    Button(r.capitalized) { Task { try? await store.community.report(type: "hazard", id: h.id, reason: r); message = "Thanks, reported." } }
                                }
                            } label: { Image(systemName: "flag").foregroundStyle(.secondary) }
                        }
                    }
                }
                .padding(.vertical, 2)
            }
            Button { reporting = true } label: {
                Label("Report a hazard", systemImage: "exclamationmark.bubble.fill")
            }
            .disabled(!onRoad)
            .accessibilityIdentifier("reportHazard")
            if !onRoad {
                Text(here == nil ? "Reports open when you're on this road." : "You can report when you're on this road. Pull over first.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let message { Text(message).font(.footnote).foregroundStyle(.orange) }
        } header: {
            Text("Hazards reported now")
        } footer: {
            Text("From drivers on the road. Reports clear on their own after a couple of hours. Nobody sees who reported.")
        }
        .task {
            await store.load()
            here = await locator.fix()
        }
        .sheet(isPresented: $reporting) {
            ReportHazardSheet(road: road, store: store, at: here?.coordinate ?? road.start ?? CLLocationCoordinate2D())
        }
    }

    private func vote(_ h: RoadHazard, _ still: Bool) async {
        do { try await store.vote(h, still: still); message = nil } catch { message = MeetsModel.friendly(error) }
    }
}

struct ReportHazardSheet: View {
    let road: Road
    var store: HazardStore
    let at: CLLocationCoordinate2D
    @Environment(\.dismiss) private var dismiss
    @State private var kind: HazardKind?
    @State private var note = ""
    @State private var sending = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("What's on \(road.name)?") {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                        ForEach(HazardKind.allCases) { k in
                            Button { kind = k } label: {
                                VStack(spacing: 6) {
                                    Image(systemName: k.icon).font(.title2)
                                    Text(k.title).font(.caption.weight(.semibold)).multilineTextAlignment(.center)
                                }
                                .frame(maxWidth: .infinity, minHeight: 70)
                                .background(kind == k ? k.color.opacity(0.3) : Theme.panel, in: RoundedRectangle(cornerRadius: 12))
                                .overlay(RoundedRectangle(cornerRadius: 12).stroke(kind == k ? k.color : Theme.panelStroke, lineWidth: kind == k ? 2 : 1))
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(k.color)
                            .accessibilityIdentifier("hazard-\(k.rawValue)")
                        }
                    }
                    .padding(.vertical, 4)
                    TextField("Where exactly? e.g. hairpin after the bridge (optional)", text: $note)
                }
                Section {
                    Label("Pinned where you are now. Pull over before you report.", systemImage: "mappin.and.ellipse")
                }
                .font(.caption).foregroundStyle(.secondary)
                if let error { Text(error).foregroundStyle(.orange) }
            }
            .navigationTitle("Report a hazard")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if sending { ProgressView() } else {
                        Button("Send") { Task { await send() } }.disabled(kind == nil)
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func send() async {
        guard let kind else { return }
        sending = true; defer { sending = false }
        do { try await store.report(kind, road: road.id, at: at, note: note); dismiss() }
        catch { self.error = MeetsModel.friendly(error) }
    }
}
