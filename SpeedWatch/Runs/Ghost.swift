import SwiftUI

/// Ghost of your last run: the same route compared corner by corner with the
/// previous run, on smoothness (not time: this isn't a lap timer).
struct GhostComparison: Equatable {
    struct Corner: Equatable, Identifiable {
        var index: Int
        var label: String
        var now: Int
        var before: Int
        var delta: Int { now - before }
        var id: Int { index }
    }

    static let threshold = 5        // points of change that count as smoother/rougher

    var previousDate: Date
    var corners: [Corner]
    var smoothnessDelta: Int?
    var hardBrakesDelta: Int?
    var cleanRunDelta: Int

    var smoother: [Corner] { corners.filter { $0.delta >= Self.threshold } }
    var rougher: [Corner] { corners.filter { $0.delta <= -Self.threshold } }

    /// The run to compare against: the latest earlier run of the same route.
    static func previous(for run: RunRecord, in runs: [RunRecord]) -> RunRecord? {
        runs.filter { r in
            r.id != run.id && r.start < run.start &&
                (run.templateID.map { r.templateID == $0 } ?? (r.templateID == nil && r.routeName == run.routeName))
        }
        .max { $0.start < $1.start }
    }

    /// Matches corners by position along the route (within 40 m); nil if
    /// neither run has corner scores.
    static func compare(_ now: RunRecord, with before: RunRecord) -> GhostComparison? {
        let a = now.cornerScores ?? [], b = before.cornerScores ?? []
        guard !a.isEmpty, !b.isEmpty else { return nil }
        let pairs: [Corner] = a.compactMap { c in
            guard let m = b.min(by: { abs($0.along - c.along) < abs($1.along - c.along) }),
                  abs(m.along - c.along) <= 40 else { return nil }
            return Corner(index: c.index, label: c.label, now: c.score, before: m.score)
        }
        guard !pairs.isEmpty else { return nil }
        let smooth = both(now.smoothness, before.smoothness).map { $0 - $1 }
        let brakes = both(now.hardBrakes, before.hardBrakes).map { $0 - $1 }
        return GhostComparison(previousDate: before.start, corners: pairs, smoothnessDelta: smooth,
                               hardBrakesDelta: brakes, cleanRunDelta: now.cleanRunScore - before.cleanRunScore)
    }

    /// Spoken at the finish: "Smoother than last time on 7 of 10 corners."
    var spokenSummary: String {
        let s = smoother.count, r = rougher.count, n = corners.count
        if s == 0 && r == 0 { return "Same as last time on every corner." }
        if s >= r { return "Smoother than last time on \(s) of \(n) corners." }
        return "Rougher than last time on \(r) of \(n) corners. Worst: \(rougher.min { $0.delta < $1.delta }!.label)."
    }
}

private func both(_ a: Int?, _ b: Int?) -> (Int, Int)? {
    guard let a, let b else { return nil }
    return (a, b)
}

/// Post-run panel: you vs your ghost.
struct GhostPanel: View {
    let ghost: GhostComparison

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Vs your last run", systemImage: "person.2.wave.2.fill").font(.headline)
                Spacer()
                Text(ghost.previousDate, format: .dateTime.month(.abbreviated).day())
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack(spacing: 10) {
                stat("Smoother", "\(ghost.smoother.count)", .green)
                stat("Rougher", "\(ghost.rougher.count)", .orange)
                if let d = ghost.smoothnessDelta { stat("Smoothness", signed(d), d >= 0 ? .green : .orange) }
                if let b = ghost.hardBrakesDelta { stat("Hard stops", signed(b), b <= 0 ? .green : .orange) }
            }
            Text(ghost.spokenSummary).font(.subheadline)
            ForEach(ghost.corners.filter { abs($0.delta) >= GhostComparison.threshold }
                .sorted { abs($0.delta) > abs($1.delta) }.prefix(6)) { c in
                HStack {
                    Text("\(c.index)").font(Theme.instrument(15, weight: .bold)).frame(width: 28)
                    Text(c.label.capitalized).font(.subheadline)
                    Spacer()
                    Text("\(c.before) → \(c.now)").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    Image(systemName: c.delta > 0 ? "arrow.up.circle.fill" : "arrow.down.circle.fill")
                        .foregroundStyle(c.delta > 0 ? .green : .orange)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(14)
        .dashPanel(radius: 14)
        .accessibilityIdentifier("ghostPanel")
    }

    private func signed(_ v: Int) -> String { v > 0 ? "+\(v)" : "\(v)" }

    private func stat(_ title: String, _ value: String, _ c: Color) -> some View {
        VStack(spacing: 2) {
            Text(value).font(Theme.instrument(20, weight: .bold)).foregroundStyle(c)
            Text(title).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}
