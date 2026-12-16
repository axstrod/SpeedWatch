import MapKit
import SwiftUI

/// Route card before a run: distance, corners, both difficulty axes, cameras
/// by leg, hazards, rally points, bail-outs, last signal, gas. Hold to arm.
struct BriefingView: View {
    let route: SavedRoute
    var run: RunModel = AppModel.shared.run
    var routes: RouteStore = .shared
    @State private var arming = false
    @State private var showRun = false
    @State private var editing: SavedRoute?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text(route.kind.title.uppercased()).font(Theme.label(.caption)).foregroundStyle(Theme.accent)
                    Text(route.blurb)
                    Text("Spirited driving, not racing. Conditions change; posted limits govern.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            if let b = run.briefing, run.route?.id == route.id {
                card(b)
            } else if let e = run.errorText {
                Label(e, systemImage: "wifi.slash").foregroundStyle(.secondary)
                Button("Try again") { Task { await run.prepare(route) } }
            } else {
                HStack { ProgressView(); Text("Planning the route…").foregroundStyle(.secondary) }
            }
            OfflinePackRow(route: route)
            LeaderboardSection(route: route)
            Section("Stops") {
                ForEach(Array(route.waypoints.enumerated()), id: \.element.id) { i, w in
                    Label(w.name, systemImage: i == 0 ? "flag" : (w.isRally ? "person.3" : "mappin"))
                }
            }
            Section {
                Button {
                    let copy = routes.copy(route)
                    editing = copy
                } label: { Label(route.templateID != nil && !routes.records.contains(where: { $0.id == route.id }) ? "Copy to my routes and edit" : "Duplicate and edit", systemImage: "doc.on.doc") }
            }
        }
        .appBackground()
        .navigationTitle(route.name)
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) { armButton }
        .task { if run.route?.id != route.id || run.briefing == nil { await run.prepare(route) } }
        .fullScreenCover(isPresented: $showRun) { RunView(run: run) }
        .sheet(item: $editing) { r in NavigationStack { RouteEditor(route: r) } }
        #if DEBUG
        .task {
            if UserDefaults.standard.bool(forKey: "SWRunAuto") {
                for _ in 0..<60 where run.phase != .briefing { try? await Task.sleep(for: .milliseconds(500)) }
                run.start(); showRun = true
            }
        }
        #endif
    }

    @ViewBuilder
    private func card(_ b: Briefing) -> some View {
        Section {
            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 10) {
                GridRow {
                    stat(String(format: "%.1f", b.distanceM / 1609.344), "miles")
                    stat("\(b.minutes)", "min")
                    stat("\(b.corners)", "corners")
                }
                GridRow {
                    ScoreMeter(label: "Technical", value: b.technical)
                    ScoreMeter(label: "Car", value: b.punishment)
                    stat(b.clearance.title, "clearance")
                }
            }
            .padding(.vertical, 4)
        }
        Section("Cameras on route") {
            if b.camerasByLeg.isEmpty {
                Text("No speed camera sites on this route.").foregroundStyle(.secondary)
            } else {
                ForEach(b.camerasByLeg, id: \.leg) { leg in
                    LabeledContent(leg.leg, value: leg.cameras.joined(separator: ", "))
                }
            }
        }
        if !b.hazards.isEmpty {
            Section("Hazards") {
                Text(b.hazards.joined(separator: " · ")).font(.subheadline)
                Text("Seeded Dec 8, unverified. Reports will keep these current.").font(.caption2).foregroundStyle(.secondary)
            }
        }
        Section("Rally points") {
            ForEach(b.rallyPoints) { w in Label(w.name, systemImage: "person.3") }
        }
        Section("Bail-outs and signal") {
            ForEach(b.bailOuts, id: \.road) { r in
                LabeledContent(r.road) {
                    Text([r.bail.gasMi.map { String(format: "gas %.0f mi", $0) }, r.bail.majorRoad.map { "out to \($0)" },
                          r.bail.signalMi.map { String(format: "signal %.0f mi", $0) }].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption).multilineTextAlignment(.trailing)
                }
            }
            Label(b.lastSignal, systemImage: "antenna.radiowaves.left.and.right")
            Label(b.gasWithAir ?? "Looking for gas near the start…", systemImage: "fuelpump")
        }
    }

    /// Hold for a second to arm, so a pocket tap can't launch a run.
    private var armButton: some View {
        VStack(spacing: 6) {
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.panel)
                Capsule().fill(Theme.accent)
                    .frame(maxWidth: arming ? .infinity : 0)
                    .animation(arming ? .linear(duration: 1.0) : .easeOut(duration: 0.2), value: arming)
                Text(arming ? "KEEP HOLDING" : "HOLD TO ARM")
                    .font(.headline.width(.condensed))
                    .foregroundStyle(arming ? .black : .primary)
                    .frame(maxWidth: .infinity)
            }
            .frame(height: 60)
            .overlay(Capsule().stroke(Theme.accent, lineWidth: 1.5))
            .contentShape(Capsule())
            .onLongPressGesture(minimumDuration: 1.0, perform: {
                arming = false
                CrashDetector.shared.beforeDrive { run.start(); showRun = true }
            }, onPressingChanged: { arming = $0 })
            .disabled(run.phase != .briefing)
            .opacity(run.phase == .briefing ? 1 : 0.4)
            .accessibilityLabel("Start run")
            .accessibilityHint("Press and hold to arm the run")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { CrashDetector.shared.beforeDrive { run.start(); showRun = true } }
            .accessibilityIdentifier("armRun")
            Text("Free runs used: \(min(RunModel.completedRuns, 3)) of 3").font(.caption2).foregroundStyle(.secondary)
        }
        .padding(.horizontal)
        .padding(.bottom, 8)
        .background(.bar)
    }

    private func stat(_ v: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(v).font(Theme.instrument(18, weight: .bold))
            DashLabel(label)
        }
    }
}

/// Rename a route, reorder or remove stops (drag to reorder), mark rally points.
struct RouteEditor: View {
    @State var route: SavedRoute
    var routes: RouteStore = .shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            Section("Name") { TextField("Name", text: $route.name) }
            Section {
                Picker("Type", selection: $route.kind) {
                    Text("Out and back").tag(SavedRoute.Kind.outAndBack)
                    Text("Loop").tag(SavedRoute.Kind.loop)
                    Text("One way").tag(SavedRoute.Kind.oneWay)
                }
            }
            Section {
                ForEach($route.waypoints) { $w in
                    HStack {
                        TextField("Stop", text: $w.name)
                        Toggle("Rally", isOn: $w.isRally).labelsHidden()
                        Image(systemName: "person.3").foregroundStyle(w.isRally ? Theme.accent : .secondary)
                    }
                }
                .onMove { route.waypoints.move(fromOffsets: $0, toOffset: $1) }
                .onDelete { if route.waypoints.count - $0.count >= 2 { route.waypoints.remove(atOffsets: $0) } }
                Button("Make it a loop back to the start") {
                    if let s = route.waypoints.first { var w = s; w.id = UUID(); route.waypoints.append(w); route.kind = .loop }
                }
            } header: { Text("Stops") } footer: {
                Text("Drag to reorder. The rally toggle marks a regroup point.")
            }
        }
        .environment(\.editMode, .constant(.active))
        .appBackground()
        .navigationTitle("Edit route")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button("Save") { routes.upsert(route); dismiss() } }
        }
    }
}
