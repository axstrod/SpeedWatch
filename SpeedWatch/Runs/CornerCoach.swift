import SwiftUI

/// Cornering coach: reads the GPS speed trace around each corner and says
/// what went right or wrong, in plain words. Slow in, fast out:
/// - finish braking before you turn in (braking past the turn-in point is late)
/// - wait for the apex before you get back on the gas (speed rising well
///   before the apex is early throttle, the classic way to run wide)
/// - no lap times and no speed targets, only technique.
struct CornerCoachNote: Codable, Hashable, Identifiable {
    enum Verdict: String, Codable { case good, lateBrake, earlyThrottle, coasting }
    var index: Int
    var label: String
    var lat: Double
    var lng: Double
    var verdict: Verdict
    /// Lowest speed through the corner (mph), for context.
    var minMph: Double
    var id: Int { index }

    var title: String {
        switch verdict {
        case .good: "Clean: slow in, fast out"
        case .lateBrake: "Braked late, into the corner"
        case .earlyThrottle: "On the gas before the apex"
        case .coasting: "Coasted through: commit to a line"
        }
    }

    var tip: String {
        switch verdict {
        case .good: "Braking done before turn-in, power after the apex. Keep doing that."
        case .lateBrake: "Brake a little earlier and finish before you turn the wheel. Braking while turning unsettles the car."
        case .earlyThrottle: "Wait until you can see the exit before you get back on the gas, or you'll run wide."
        case .coasting: "Pick a steady speed for the corner, then add gentle throttle from the apex."
        }
    }

    var icon: String {
        switch verdict {
        case .good: "checkmark.seal.fill"
        case .lateBrake: "exclamationmark.triangle.fill"
        case .earlyThrottle: "arrow.up.right.circle.fill"
        case .coasting: "minus.circle.fill"
        }
    }

    var color: Color {
        switch verdict {
        case .good: .green
        case .lateBrake: .orange
        case .earlyThrottle: .yellow
        case .coasting: .gray
        }
    }
}

enum CornerCoach {
    /// Metres before the apex where turn-in happens, roughly.
    static let turnIn = 25.0
    /// Deceleration (m/s²) that counts as braking: about 0.12 g.
    static let brakeDecel = 1.2
    /// Speed gain (m/s) before the apex that counts as early throttle: ~2.5 mph.
    static let earlyGain = 1.1

    /// `trace` is [[metres along the route, speed m/s, seconds]] from GPS fixes.
    static func analyze(_ cues: [RunCue], trace: [[Double]]) -> [CornerCoachNote] {
        let t = trace.filter { $0.count >= 3 && $0[1] >= 0 }.sorted { $0[0] < $1[0] }
        guard t.count >= 4 else { return [] }
        var out: [CornerCoachNote] = []
        for (i, c) in cues.filter(\.isCorner).enumerated() {
            guard c.point.count == 2 else { continue }
            let win = t.filter { $0[0] >= c.along - 120 && $0[0] <= c.along + 60 }
            guard win.count >= 4, let minIdx = win.indices.min(by: { win[$0][1] < win[$1][1] }) else { continue }
            let minSpeed = win[minIdx][1]
            guard minSpeed > 2 else { continue }   // stopped or crawling: nothing to coach

            // Braking (decel above threshold) after the turn-in point.
            var lateBrake = false
            var braked = false
            for k in 1..<win.count {
                let dt = win[k][2] - win[k - 1][2]
                guard dt > 0.2, dt < 5 else { continue }
                let decel = (win[k - 1][1] - win[k][1]) / dt
                if decel >= brakeDecel {
                    braked = true
                    if win[k][0] > c.along - turnIn + 5 && win[k][0] <= c.along + 30 { lateBrake = true }
                }
            }
            // Early throttle: the slowest point is well before the apex and speed
            // has already risen by the apex.
            let apexSpeed = win.min(by: { abs($0[0] - c.along) < abs($1[0] - c.along) })?[1] ?? minSpeed
            let early = win[minIdx][0] < c.along - turnIn - 10 && apexSpeed - minSpeed >= earlyGain
            let range = (win.map { $0[1] }.max() ?? 0) - minSpeed
            let verdict: CornerCoachNote.Verdict = lateBrake ? .lateBrake : early ? .earlyThrottle : (!braked && range < 0.8 ? .coasting : .good)
            out.append(.init(index: i + 1, label: c.label, lat: c.point[0], lng: c.point[1], verdict: verdict, minMph: minSpeed * 2.23694))
        }
        return out
    }

    /// One-line takeaway for the whole run: the most common mistake.
    static func headline(_ notes: [CornerCoachNote]) -> String? {
        guard !notes.isEmpty else { return nil }
        let good = notes.filter { $0.verdict == .good }.count
        let late = notes.filter { $0.verdict == .lateBrake }.count
        let early = notes.filter { $0.verdict == .earlyThrottle }.count
        if late == 0 && early == 0 { return "\(good) of \(notes.count) corners clean. Nice and tidy." }
        if late >= early { return "Late braking in \(late) corner\(late == 1 ? "" : "s"). Finish braking before turn-in." }
        return "Early throttle in \(early) corner\(early == 1 ? "" : "s"). Wait for the apex."
    }
}

/// Post-run coaching list.
struct CoachPanel: View {
    let notes: [CornerCoachNote]
    @State private var showAll = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Cornering coach", systemImage: "gauge.with.dots.needle.67percent").font(.headline)
                Spacer()
            }
            if let h = CornerCoach.headline(notes) { Text(h).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent) }
            let worst = notes.filter { $0.verdict != .good }
            ForEach(showAll ? notes : Array(worst.prefix(4))) { n in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: n.icon).foregroundStyle(n.color).frame(width: 22)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Corner \(n.index) · \(n.label) · \(Int(n.minMph.rounded())) mph").font(.caption).foregroundStyle(.secondary)
                        Text(n.title).font(.subheadline.weight(.semibold))
                        Text(n.tip).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if notes.count > min(4, worst.count) {
                Button(showAll ? "Show only what to work on" : "Show all \(notes.count) corners") { showAll.toggle() }.font(.caption)
            }
        }
        .padding()
        .dashPanel()
    }
}

/// Garage > Cornering coach: what your recent runs say, worst habits first.
struct CornerCoachIntro: View {
    var runs: RunStore = .shared

    private var coached: [RunRecord] { runs.records.filter { !($0.coaching ?? []).isEmpty } }

    var body: some View {
        List {
            Section {
                Text("After each run, the coach looks at your speed through every corner: did you finish braking before you turned in, and did you wait for the apex before getting back on the gas? No lap times, no speed targets. Posted limits govern.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            if coached.isEmpty {
                Section {
                    Label("Drive a run from The Twisties and your coaching shows up here.", systemImage: "road.lanes.curved.right")
                }
            } else {
                let all = coached.prefix(10).flatMap { $0.coaching ?? [] }
                Section("Your last \(min(10, coached.count)) runs") {
                    stat("Clean corners", all.filter { $0.verdict == .good }.count, all.count, .green)
                    stat("Late braking", all.filter { $0.verdict == .lateBrake }.count, all.count, .orange)
                    stat("Early throttle", all.filter { $0.verdict == .earlyThrottle }.count, all.count, .yellow)
                }
                ForEach(coached.prefix(10)) { r in
                    Section(r.routeName + " · " + r.start.formatted(date: .abbreviated, time: .shortened)) {
                        CoachPanel(notes: r.coaching ?? []).listRowInsets(EdgeInsets())
                    }
                }
            }
        }
        .appBackground()
        .navigationTitle("Cornering coach")
    }

    private func stat(_ label: String, _ n: Int, _ total: Int, _ color: Color) -> some View {
        HStack {
            Text(label)
            Spacer()
            Text(total > 0 ? "\(n) of \(total) · \(Int((Double(n) / Double(total) * 100).rounded()))%" : "--")
                .font(Theme.instrument(14)).foregroundStyle(color)
        }
    }
}
