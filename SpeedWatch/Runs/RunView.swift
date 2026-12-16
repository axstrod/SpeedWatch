import MapKit
import SwiftUI

/// Run mode: heading-up map that zooms with speed, corner-level countdown,
/// persistent "stay on" bar, rally point, bail-outs and regroup. Big targets.
struct RunView: View {
    let run: RunModel
    @State private var showBailOuts = false
    @State private var confirmEnd = false
    @AppStorage(RunModel.apexVoiceKey) private var apexVoice = true
    @State private var position: MapCameraPosition = .userLocation(followsHeading: true, fallback: .automatic)
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Group {
            if run.phase == .finished, let r = run.finished {
                PostRunView(record: r, route: run.route, points: run.points) { run.close(); dismiss() }
            } else {
                live
            }
        }
        .preferredColorScheme(.dark)
    }

    private var live: some View {
        Map(position: $position, interactionModes: []) {
            UserAnnotation()
            if run.points.count > 1 {
                MapPolyline(coordinates: run.points.map { .init(latitude: $0[0], longitude: $0[1]) })
                    .stroke(Theme.accent, style: StrokeStyle(lineWidth: 8, lineCap: .round, lineJoin: .round))
            }
            if let d = run.detour {
                MapPolyline(d).stroke(.cyan, style: StrokeStyle(lineWidth: 6, lineCap: .round, dash: [8, 6]))
            }
            ForEach(run.cues.filter(\.isCorner).prefix(400)) { c in
                Annotation("", coordinate: .init(latitude: c.point[0], longitude: c.point[1]), anchor: .center) {
                    Circle().fill(Color.white.opacity(0.7)).frame(width: 6, height: 6)
                }
            }
            if let r = run.guide?.nextRally, r.point.count == 2 {
                Marker(r.label, systemImage: "person.3.fill",
                       coordinate: .init(latitude: r.point[0], longitude: r.point[1])).tint(Theme.accent)
            }
            ForEach(run.regroupPins) { w in
                Marker(w.name, systemImage: "flag.fill", coordinate: w.coordinate).tint(.green)
            }
        }
        .mapStyle(.standard(elevation: .realistic, emphasis: .muted, pointsOfInterest: .excludingAll))
        .overlay { offlineMap }
        .onChange(of: run.lastFix) { _, l in
            guard let l else { return }
            // Heading-up, zoom out with speed. Set without animation: no recentre fights.
            let dist = min(1600, max(260, 260 + max(0, l.speed) * 28))
            position = .camera(MapCamera(centerCoordinate: l.coordinate, distance: dist,
                                         heading: l.course >= 0 ? l.course : 0, pitch: 50))
        }
        .safeAreaInset(edge: .top) { cueBanner }
        .overlay(alignment: .topTrailing) { apexHUD }
        .safeAreaInset(edge: .bottom) { bottomBar }
        .sheet(isPresented: $showBailOuts) { bailOutSheet.presentationDetents([.medium, .large]) }
        .confirmationDialog("End this run?", isPresented: $confirmEnd, titleVisibility: .visible) {
            Button("End run", role: .destructive) { run.finish() }
        }
        .statusBarHidden()
    }

    // MARK: No signal: the downloaded map takes over

    @ViewBuilder private var offlineMap: some View {
        if !NetworkStatus.shared.isOnline || UserDefaults.standard.bool(forKey: "SWForceOffline"),
           let r = run.route, let pack = OfflinePackStore.shared.pack(for: r), pack.hasMap {
            OfflineRunMap(pack: pack, points: run.points, fix: run.lastFix)
        }
    }

    // MARK: Apex combo + voice toggle

    @ViewBuilder private var apexHUD: some View {
        if ApexStore.shared.isUnlocked {
            VStack(alignment: .trailing, spacing: 6) {
                if run.apex.graded > 0 {
                    VStack(spacing: 0) {
                        Text("x\(run.apex.combo)").font(.system(size: 30, weight: .heavy, design: .rounded))
                            .foregroundStyle(run.apex.voided ? .gray : (run.apex.combo >= 5 ? .orange : .white))
                            .contentTransition(.numericText())
                            .animation(.spring, value: run.apex.combo)
                        Text(run.apex.voided ? "NO SCORE" : "COMBO").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                    }
                    .padding(10)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
                }
                Button { apexVoice.toggle() } label: {
                    Image(systemName: apexVoice ? "speaker.wave.2.fill" : "speaker.slash.fill")
                        .font(.title3).frame(width: 48, height: 48)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .accessibilityLabel(apexVoice ? "Apex voice on" : "Apex voice off")
                .accessibilityIdentifier("apexVoiceRun")
            }
            .padding(.trailing, 12)
            .padding(.top, 190)
        }
    }

    // MARK: Top: next cue + stay on

    private var cueBanner: some View {
        VStack(spacing: 0) {
            if !NetworkStatus.shared.isOnline {
                Label("NO DATA · CALL-OUTS STILL WORK", systemImage: "icloud.slash")
                    .font(.subheadline.weight(.semibold).width(.condensed))
                    .frame(maxWidth: .infinity, minHeight: 30)
                    .background(Color.gray.opacity(0.85))
                    .accessibilityLabel("No data connection. Corner call-outs still work.")
            }
            if run.guide?.frozen == true {
                Label("SIGNAL LOST · HOLDING LAST HEADING", systemImage: "antenna.radiowaves.left.and.right.slash")
                    .font(.headline.width(.condensed))
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(Color.red.opacity(0.85))
            }
            if run.phase == .detour, let t = run.detourTarget {
                Label("MISSED TURN · BACK TO \(t.name.isEmpty ? "THE TURN" : t.name.uppercased())", systemImage: "arrow.uturn.left")
                    .font(.headline.width(.condensed))
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(Color.cyan.opacity(0.85))
                    .foregroundStyle(.black)
            }
            HStack(alignment: .center, spacing: 14) {
                Image(systemName: icon(for: run.guide?.nextCue))
                    .font(.system(size: 44, weight: .bold))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 60)
                VStack(alignment: .leading, spacing: 2) {
                    Text((run.guide?.nextCue?.label ?? "Planning…").uppercased())
                        .font(.system(size: 30, weight: .heavy).width(.condensed))
                        .lineLimit(2).minimumScaleFactor(0.6)
                    if let c = run.guide?.countdown {
                        GeometryReader { g in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.white.opacity(0.15))
                                Capsule().fill(Theme.accent).frame(width: g.size.width * c)
                            }
                        }
                        .frame(height: 12)
                        .accessibilityLabel("Countdown")
                    } else if let d = run.guide?.distanceToNext {
                        Text(RouteProgress.shortDistance(d)).font(Theme.instrument(26, weight: .bold))
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .frame(maxWidth: .infinity)
            .background(Theme.panel)
            Text("STAY ON \((run.guide?.stayOn ?? "").uppercased())")
                .font(.subheadline.weight(.bold).width(.condensed))
                .tracking(1)
                .frame(maxWidth: .infinity, minHeight: 34)
                .background(Theme.accent)
                .foregroundStyle(.black)
                .accessibilityIdentifier("stayOn")
        }
    }

    private func icon(for cue: RunCue?) -> String {
        switch cue?.kind {
        case .corner(let d, let g, _, _):
            if g == 1 { return d == .left ? "arrow.uturn.left" : "arrow.uturn.right" }
            return d == .left ? "arrow.turn.up.left" : "arrow.turn.up.right"
        case .junction(let i, _):
            let l = i.lowercased()
            return l.contains("left") ? "arrow.turn.up.left" : l.contains("right") ? "arrow.turn.up.right" : "arrow.up"
        case .camera: return "camera.fill"
        case .rally: return "person.3.fill"
        case .straight: return "arrow.up.to.line"
        case .finish: return "flag.checkered"
        case nil: return "location.north.fill"
        }
    }

    // MARK: Bottom: speed, rally, actions

    private var bottomBar: some View {
        VStack(spacing: 10) {
            HStack(alignment: .lastTextBaseline) {
                Text(String(format: "%.0f", run.speedMph)).font(Theme.instrument(54, weight: .bold))
                DashLabel("mph")
                Spacer()
                if let r = run.guide?.nextRally, let g = run.guide {
                    VStack(alignment: .trailing, spacing: 0) {
                        Text(RouteProgress.shortDistance(max(0, r.along - g.along))).font(Theme.instrument(18, weight: .bold))
                        DashLabel(r.label)
                    }
                }
            }
            HStack(spacing: 10) {
                bigButton("Bail-outs", "arrow.triangle.branch") { showBailOuts = true }
                bigButton("Regroup here", "flag.fill") { run.regroupHere() }
                bigButton("End", "stop.fill", tint: .red) { confirmEnd = true }
            }
        }
        .padding(14)
        .background(Theme.panel)
    }

    private func bigButton(_ title: String, _ icon: String, tint: Color = Theme.accent, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.headline.width(.condensed))
                .frame(maxWidth: .infinity, minHeight: 56)
                .background(tint.opacity(0.18), in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(tint, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
    }

    private var bailOutSheet: some View {
        NavigationStack {
            List {
                if let b = run.briefing {
                    ForEach(b.bailOuts, id: \.self) { r in
                        Section(r.road) {
                            if let g = r.bail.gasMi { Label(String(format: "Gas about %.0f mi", g), systemImage: "fuelpump") }
                            if let m = r.bail.majorRoad { Label("Out to \(m)", systemImage: "road.lanes") }
                            if let s = r.bail.signalMi { Label(String(format: "Signal about %.0f mi", s), systemImage: "antenna.radiowaves.left.and.right") }
                        }
                    }
                    Section {
                        Label(b.gasWithAir ?? "Gas near the start: unknown", systemImage: "fuelpump.fill")
                        Label("Breakdown or crash: call 911. Tow: AAA 1-800-222-4357", systemImage: "phone")
                    }
                }
            }
            .appBackground()
            .navigationTitle("Bail-outs")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

/// After the run: summary, clean-run score, and a shareable card.
struct PostRunView: View {
    let record: RunRecord
    let route: SavedRoute?
    var points: [[Double]] = []
    var onDone: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    RunCard(record: record)
                        .padding(.horizontal)
                    SmoothnessPanel(record: record, points: points.isEmpty ? record.path : points)
                        .padding(.horizontal)
                    if let prev = GhostComparison.previous(for: record, in: RunStore.shared.records),
                       let ghost = GhostComparison.compare(record, with: prev) {
                        GhostPanel(ghost: ghost).padding(.horizontal)
                    }
                    if let o = AppModel.shared.run.apexOutcome {
                        ApexResultPanel(session: AppModel.shared.run.apex, outcome: o).padding(.horizontal)
                    }
                    if let notes = record.coaching, !notes.isEmpty {
                        CoachPanel(notes: notes).padding(.horizontal)
                    }
                    if let obd = record.obd, !obd.isEmpty {
                        OBDPanel(samples: obd).padding(.horizontal)
                    }
                    NewBadgesPanel(items: Challenges.shared.newlyEarned)
                        .padding(.horizontal)
                    ShareRunButtons(record: record)
                        .padding(.horizontal)
                    Label(Leaderboards.eligibility(record).reason,
                          systemImage: Leaderboards.eligibility(record) == .ok ? "list.number" : "info.circle")
                        .font(.footnote).foregroundStyle(.secondary)
                        .padding(.horizontal)
                    if let msg = Leaderboards.shared.lastPostResult {
                        Text(msg).font(.footnote).foregroundStyle(.secondary)
                    }
                    Text(ShareMedia.disclaimer + " Leaderboards rank smoothness only.")
                        .font(.footnote).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal)
                }
                .padding(.vertical)
            }
            .appBackground()
            .navigationTitle("Run complete")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done", action: onDone) } }
        }
    }
}

/// The summary card (also rendered to an image for sharing).
struct RunCard: View {
    let record: RunRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(record.routeName.uppercased()).font(.title3.weight(.heavy).width(.condensed))
                    Text(record.start.formatted(.dateTime.weekday(.wide).month().day().hour().minute()))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 0) {
                    HStack(alignment: .firstTextBaseline, spacing: 14) {
                        if let s = record.smoothness {
                            VStack(alignment: .trailing, spacing: 0) {
                                Text("\(s)").font(Theme.instrument(40, weight: .bold))
                                DashLabel("Smooth")
                            }
                        }
                        VStack(alignment: .trailing, spacing: 0) {
                            Text("\(record.cleanRunScore)").font(Theme.instrument(40, weight: .bold)).foregroundStyle(Theme.accent)
                            DashLabel("Clean run")
                        }
                    }
                }
            }
            Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 12) {
                GridRow {
                    stat(String(format: "%.1f", record.miles), "miles")
                    stat(Self.time(record.duration), "time")
                    stat(String(format: "%.0f", record.avgMph), "avg mph")
                }
                GridRow {
                    stat("\(record.corners)", "corners")
                    stat("\(record.camerasPassed)", "cameras")
                    stat("\(record.missedTurns)", "missed turns")
                }
                GridRow {
                    stat(String(format: "%.0f", record.maxMph), "top mph")
                    stat("\(record.overLimitAlerts)", "over limit")
                    stat(record.peakBrakeG.map { String(format: "%.2f g", $0) } ?? "--", "hardest brake")
                }
                if let h = record.hardBrakes {
                    GridRow {
                        stat("\(h)", "hard stops")
                        stat(record.smoothness.map { "\($0)" } ?? "--", "smoothness")
                        Color.clear.frame(height: 1)
                    }
                }
            }
            Text("SPEEDWATCH").font(Theme.label(.caption2)).tracking(2).foregroundStyle(.secondary)
        }
        .padding(18)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(Theme.accent.opacity(0.6), lineWidth: 1))
    }

    private func stat(_ v: String, _ l: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(v).font(Theme.instrument(22, weight: .bold))
            DashLabel(l)
        }
    }

    static func time(_ t: TimeInterval) -> String {
        let m = Int(t) / 60, s = Int(t) % 60
        return m >= 60 ? String(format: "%d:%02d:%02d", m / 60, m % 60, s) : String(format: "%d:%02d", m, s)
    }
}


/// Smoothness after a run: overall score, a corner-by-corner map (green is
/// smooth, red is abrupt) and the corners worth working on.
struct SmoothnessPanel: View {
    let record: RunRecord
    let points: [[Double]]
    @State private var selected: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Smoothness", systemImage: "waveform.path.ecg").font(.headline)
                Spacer()
                if let s = record.smoothness {
                    Text("\(s)").font(Theme.instrument(28, weight: .bold)).foregroundStyle(Self.color(s))
                }
            }
            if let scores = record.cornerScores, !scores.isEmpty {
                Map(initialPosition: .automatic, interactionModes: [.pan, .zoom]) {
                    if points.count > 1 {
                        MapPolyline(coordinates: points.map { .init(latitude: $0[0], longitude: $0[1]) })
                            .stroke(.white.opacity(0.5), lineWidth: 4)
                    }
                    ForEach(scores) { c in
                        Annotation("", coordinate: .init(latitude: c.lat, longitude: c.lng)) {
                            Text("\(c.index)")
                                .font(.system(size: 10, weight: .bold)).foregroundStyle(.black)
                                .frame(width: 20, height: 20)
                                .background(Circle().fill(Self.color(c.score)))
                                .overlay(Circle().stroke(selected == c.index ? .white : .clear, lineWidth: 2))
                                .onTapGesture { selected = c.index }
                        }
                        .annotationTitles(.hidden)
                    }
                }
                .mapStyle(.imagery)
                .frame(height: 240)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                if let s = selected, let c = scores.first(where: { $0.index == s }) {
                    Text("Corner \(c.index), \(c.label): \(c.score). \(Self.tip(c.score))").font(.subheadline)
                }
                let worst = scores.sorted { $0.score < $1.score }.prefix(3).filter { $0.score < 80 }
                if !worst.isEmpty {
                    Text("Work on").font(Theme.label(.caption)).foregroundStyle(.secondary)
                    ForEach(worst) { c in
                        HStack {
                            Text("\(c.index)").font(Theme.instrument(15, weight: .bold)).foregroundStyle(Self.color(c.score)).frame(width: 28)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(c.label.capitalized).font(.subheadline.weight(.semibold))
                                Text(Self.tip(c.score)).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text("\(c.score)").font(Theme.instrument(15, weight: .bold))
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { selected = c.index }
                    }
                }
                Text("Scored from the phone's motion sensor: smooth means gentle changes in braking, turning and throttle, not speed. Keep the phone in a mount for honest numbers.")
                    .font(.caption2).foregroundStyle(.secondary)
            } else {
                Text("No smoothness score for this run: it needs motion data from a phone in a mount and at least three corners.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 18))
        .accessibilityIdentifier("smoothnessPanel")
    }

    static func color(_ s: Int) -> Color { s >= 80 ? .green : s >= 60 ? .yellow : s >= 40 ? .orange : .red }

    static func tip(_ s: Int) -> String {
        switch s {
        case 80...: "Smooth: steady in, steady out."
        case 60..<80: "A little abrupt. Finish braking before you turn in."
        case 40..<60: "Choppy. Brake earlier and roll onto the throttle after the apex."
        default: "Abrupt inputs. Slow down more before the corner and keep the wheel still through it."
        }
    }
}
