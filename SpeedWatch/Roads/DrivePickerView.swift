import CoreLocation
import MapKit
import SwiftUI

/// Premium: "What kind of drive?" Pick a mood, get roads near you that fit,
/// ranked from measured corner data, with named pull-offs.
struct DrivePickerView: View {
    var catalog: DriveCatalog = .shared
    var origin: CLLocationCoordinate2D
    var onRoute: (CLLocationCoordinate2D, String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var path: [DriveType] = []
    @AppStorage(MyScenes.key) private var scenesRaw = ""

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Choose the kind of driving you want. Every road here was traced and its corners measured. Spirited driving, not racing: posted limits govern.")
                        .font(.footnote).foregroundStyle(.secondary)
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                        let mine = MyScenes.parse(scenesRaw)
                        let forYou = MyScenes.suggested(mine)
                        ForEach(MyScenes.driveOrder(mine)) { t in
                            NavigationLink(value: t) { TypeCard(type: t, example: example(t), forYou: forYou.contains(t)) }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("driveType-\(t.rawValue)")
                        }
                    }
                    if !Premium.isActive {
                        Label(Premium.trialLeft > 0 ? "Premium preview: \(Premium.trialLeft) of \(Premium.trialPicks) free picks left" : "Free picks used. Premium shows every match.",
                              systemImage: "crown")
                            .font(.footnote).foregroundStyle(Theme.accent)
                    }
                }
                .padding()
            }
            .appBackground()
            .navigationTitle("What kind of drive?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .navigationDestination(for: DriveType.self) { t in
                DriveResults(catalog: catalog, type: t, origin: origin) { c, n in dismiss(); onRoute(c, n) }
            }
        }
        .onAppear { catalog.loadIfNeeded() }
        #if DEBUG
        .task {
            if let t = UserDefaults.standard.string(forKey: "SWDriveType").flatMap(DriveType.init(rawValue:)), path.isEmpty {
                catalog.loadIfNeeded(); path = [t]
            }
        }
        #endif
    }

    private func example(_ t: DriveType) -> String? {
        catalog.loadIfNeeded()
        return catalog.recommendations(t, from: origin, maxMi: nil).first?.name
    }
}

private struct TypeCard: View {
    let type: DriveType
    let example: String?
    var forYou = false
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: type.icon).font(.title2).foregroundStyle(Theme.accent)
                Spacer()
                if forYou {
                    Text("FOR YOUR SCENE").font(Theme.instrument(9, weight: .bold))
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background(Theme.accent.opacity(0.25), in: Capsule())
                        .foregroundStyle(Theme.accent)
                }
            }
            Text(type.title).font(.headline).multilineTextAlignment(.leading)
            Text(type.blurb).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            if let example { Text("e.g. \(example)").font(.caption2.weight(.semibold)).foregroundStyle(Theme.accent).lineLimit(1) }
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 170, alignment: .topLeading)
        .dashPanel(radius: 14)
        .accessibilityElement(children: .combine)
    }
}

/// Matches for one drive type.
struct DriveResults: View {
    let catalog: DriveCatalog
    let type: DriveType
    let origin: CLLocationCoordinate2D
    let onRoute: (CLLocationCoordinate2D, String) -> Void
    @AppStorage("drivePickerRadius") private var radius = 30.0
    @State private var focus: DriveEntry?
    @State private var unlocked = Premium.unlocked
    @State private var counted = false
    @State private var position: MapCameraPosition = .automatic

    private var results: [DriveEntry] { catalog.recommendations(type, from: origin, maxMi: radius) }

    var body: some View {
        List {
            Section {
                Map(position: $position) {
                    UserAnnotation()
                    ForEach(Array(results.enumerated()), id: \.element.id) { i, d in
                        let line = catalog.line(d)
                        if line.count > 1 {
                            MapPolyline(coordinates: line)
                                .stroke((focus == nil || focus == d) ? Theme.accent : Color.gray.opacity(0.5),
                                        style: StrokeStyle(lineWidth: focus == d ? 6 : 4, lineCap: .round))
                        }
                        if unlocked || i == 0 {
                            ForEach(d.pullouts) { p in
                                Marker(p.name, systemImage: "parkingsign", coordinate: p.coordinate).tint(.blue)
                            }
                        }
                    }
                }
                .mapStyle(.standard(elevation: .realistic, emphasis: .muted, pointsOfInterest: .excludingAll))
                .frame(height: 230)
                .listRowInsets(EdgeInsets())
                Picker("Within", selection: $radius) {
                    Text("10 mi").tag(10.0); Text("20 mi").tag(20.0); Text("30 mi").tag(30.0); Text("Any").tag(500.0)
                }
                .pickerStyle(.segmented)
            } footer: {
                Text(type.blurb)
            }

            if results.isEmpty {
                Text("Nothing of this kind within \(Int(radius)) miles. Try a wider radius.").foregroundStyle(.secondary)
            }
            ForEach(Array(results.enumerated()), id: \.element.id) { i, d in
                Section {
                    if unlocked || i == 0 {
                        DriveCard(entry: d, shape: catalog.stats[d.id], distanceMi: catalog.distanceMi(d, from: origin),
                                  rank: i + 1, onFocus: { focus = d; frame(d) },
                                  onRoute: { c, n in onRoute(c, n) }, start: catalog.start(d), line: catalog.line(d))
                    } else {
                        LockedRow(name: d.name)
                    }
                }
            }
            if !unlocked && results.count > 1 {
                Section {
                    Label("Premium shows all \(results.count) matches with pull-offs and routing.", systemImage: "crown.fill")
                        .foregroundStyle(Theme.accent)
                    Text("Turn on Premium preview in You › Settings to try it. Purchases arrive with accounts.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            Section {
                Text("Measured from Apple Maps road lines on \(catalog.asOf). Corner grades: 1 is a hairpin, 6 is a gentle sweeper. Road width, surface and closures are not measured; check conditions before you go.")
                    .font(.caption).foregroundStyle(.secondary)
                if !catalog.unverified.isEmpty {
                    Text("Not traced yet, so not recommended: " + catalog.unverified.map { "\($0.name) (\($0.segment))" }.joined(separator: ", ") + ".")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .appBackground()
        .navigationTitle(type.title)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if !counted { counted = true; Premium.usePick() }
        }
    }

    private func frame(_ d: DriveEntry) {
        let line = catalog.line(d)
        guard !line.isEmpty else { return }
        let lats = line.map(\.latitude), lngs = line.map(\.longitude)
        let span = MKCoordinateSpan(latitudeDelta: max(0.02, (lats.max()! - lats.min()!) * 1.4),
                                    longitudeDelta: max(0.02, (lngs.max()! - lngs.min()!) * 1.4))
        withAnimation {
            position = .region(MKCoordinateRegion(center: .init(latitude: (lats.max()! + lats.min()!) / 2,
                                                                longitude: (lngs.max()! + lngs.min()!) / 2), span: span))
        }
    }
}

private struct LockedRow: View {
    let name: String
    var body: some View {
        HStack {
            Image(systemName: "lock.fill").foregroundStyle(Theme.accent)
            Text(name).font(.headline).redacted(reason: .placeholder)
            Spacer()
            Text("Premium").font(.caption.weight(.semibold)).foregroundStyle(Theme.accent)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Locked premium match")
    }
}

/// One recommendation: what it is, measured shape, cautions, pull-offs.
struct DriveCard: View {
    let entry: DriveEntry
    let shape: DriveShape?
    let distanceMi: Double?
    let rank: Int
    let onFocus: () -> Void
    let onRoute: (CLLocationCoordinate2D, String) -> Void
    let start: CLLocationCoordinate2D?
    var line: [CLLocationCoordinate2D] = []
    @State private var showConditions = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button(action: onFocus) {
                HStack(alignment: .firstTextBaseline) {
                    Text("\(rank)").font(Theme.instrument(18, weight: .bold)).foregroundStyle(Theme.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.name).font(.headline).foregroundStyle(.primary)
                        Text(entry.segment).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let distanceMi { Text(String(format: "%.0f mi away", distanceMi)).font(Theme.instrument(11)).foregroundStyle(.secondary) }
                }
            }
            .buttonStyle(.plain)
            if let s = shape {
                HStack(spacing: 14) {
                    stat(String(format: "%.1f", s.lengthMi), "mi")
                    stat(String(format: "%.0f", s.cornersPerMile), "crn/mi")
                    stat(s.tightestRadiusFt.map { String(format: "%.0f", $0) } ?? "--", "tightest ft")
                    stat(s.climbFt.map { String(format: "%.0f", $0) } ?? "--", "climb ft")
                }
            } else {
                Label("Not traced yet: shape unverified", systemImage: "questionmark.circle").font(.caption).foregroundStyle(.secondary)
            }
            if entry.verified == "partial" {
                Label("Only part of this road was traced; numbers cover that part", systemImage: "exclamationmark.circle")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Text(entry.notes).font(.subheadline)
            if !entry.cautions.isEmpty {
                Text(entry.cautions.joined(separator: " · ")).font(.caption).foregroundStyle(.orange)
            }
            if !line.isEmpty {
                DisclosureGroup(isExpanded: $showConditions) {
                    ConditionsCard(line: line, isStateHighway: entry.name.contains("(CA-") || entry.name.hasPrefix("Highway"))
                        .padding(.top, 4)
                } label: {
                    Label("Is it good right now?", systemImage: "cloud.sun")
                        .font(.subheadline.weight(.semibold))
                }
                .accessibilityIdentifier("driveConditions")
            }
            ForEach(entry.pullouts) { p in
                Button { onRoute(p.coordinate, p.name) } label: {
                    Label { Text(p.name).font(.subheadline.weight(.semibold)) + Text(p.note.map { "  \($0)" } ?? "").font(.caption).foregroundColor(.secondary) }
                    icon: { Image(systemName: "parkingsign.circle.fill") }
                }
                .accessibilityHint("Routes to this pull-off")
            }
            if let start {
                Button { onRoute(start, "\(entry.name) start") } label: {
                    Label("Route to the start", systemImage: "arrow.triangle.turn.up.right.diamond.fill")
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(.vertical, 4)
    }

    private func stat(_ v: String, _ unit: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(v).font(Theme.instrument(15, weight: .bold))
            DashLabel(unit)
        }
    }
}
