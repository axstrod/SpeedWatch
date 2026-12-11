import SwiftUI

/// Post-run: XP, combo, personal best, badges.
struct ApexResultPanel: View {
    let session: ApexSession
    let outcome: ApexProfile.Outcome

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Apex", systemImage: "trophy.fill").font(.headline).foregroundStyle(.orange)
                Spacer()
                if outcome.newBest {
                    Text("NEW PERSONAL BEST").font(.caption.weight(.heavy))
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(.orange, in: Capsule()).foregroundStyle(.black)
                }
            }
            HStack(spacing: 0) {
                stat("+\(session.xp)", "XP")
                stat("x\(session.bestCombo)", "best combo")
                stat(session.voided ? "--" : "\(session.cleanPercent)%", "clean")
            }
            if session.voided {
                Label("A speed alert went off, so this run doesn't count for a best.", systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let l = outcome.levelUp { Label("Level up: \(l)", systemImage: "arrow.up.circle.fill").font(.subheadline.weight(.bold)).foregroundStyle(.green) }
            ForEach(outcome.newBadges, id: \.self) { b in Label("Badge: \(b)", systemImage: "seal.fill").font(.subheadline).foregroundStyle(.yellow) }
            NavigationLink { ApexScreen() } label: {
                Text("Open Apex").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 40)
            }
            .buttonStyle(.bordered).tint(.orange)
        }
        .padding()
        .dashPanel()
    }

    private func stat(_ v: String, _ l: String) -> some View {
        VStack(spacing: 2) {
            Text(v).font(.system(.title2, design: .rounded).weight(.heavy))
            Text(l).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}

/// Apex home: level, XP bar, voice toggle, personal bests, badges, pro tips.
struct ApexScreen: View {
    var store: ApexStore = .shared
    var runs: RunStore = .shared
    @AppStorage(RunModel.apexVoiceKey) private var voice = true
    @AppStorage(ApexSession.resetsComboKey) private var speedResets = true

    private var p: ApexProfile { store.profile }
    private var recentNotes: [CornerCoachNote] { runs.records.prefix(5).flatMap { $0.coaching ?? [] } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                if !store.isUnlocked {
                    Label("Your free Apex runs are used. Premium keeps the coach, combos and bests going.", systemImage: "crown.fill")
                        .font(.subheadline).foregroundStyle(.orange)
                        .padding().frame(maxWidth: .infinity, alignment: .leading).dashPanel()
                } else if !Premium.isActive {
                    Label("Premium preview: \(max(0, ApexStore.trialRuns - p.runs)) free Apex runs left", systemImage: "crown")
                        .font(.footnote).foregroundStyle(.orange)
                }
                Toggle(isOn: $voice) {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Apex voice")
                            Text("Combos, \"New personal best!\" and level-ups out loud. Scoring still runs when it's off.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    } icon: { Image(systemName: "speaker.wave.2.fill") }
                }
                .padding().dashPanel()
                .accessibilityIdentifier("apexVoice")

                Toggle(isOn: $speedResets) {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Speed alert resets combo")
                            Text("Either way, a run with a speed alert earns no XP and can't set a personal best.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    } icon: { Image(systemName: "gauge.with.dots.needle.67percent") }
                }
                .padding().dashPanel()
                .accessibilityIdentifier("apexSpeedResets")

                section("Personal bests") {
                    if p.bests.isEmpty {
                        Text("Finish a run with 8+ corners to set one.").font(.subheadline).foregroundStyle(.secondary)
                    }
                    ForEach(p.bests.sorted { $0.value > $1.value }, id: \.key) { e in
                        HStack {
                            Text(e.key)
                            Spacer()
                            Text("\(e.value)% clean").font(Theme.instrument(15)).foregroundStyle(.orange)
                        }
                    }
                }

                section("Badges") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 10)], spacing: 10) {
                        ForEach(ApexBadge.all) { b in
                            let got = p.badges.contains(b.id)
                            VStack(spacing: 6) {
                                Image(systemName: b.icon).font(.system(size: 28))
                                    .foregroundStyle(got ? .yellow : .secondary)
                                Text(b.name).font(.caption.weight(.semibold)).multilineTextAlignment(.center)
                                Text(b.how).font(.caption2).foregroundStyle(.secondary).multilineTextAlignment(.center).lineLimit(3)
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity, minHeight: 130)
                            .background(got ? Color.yellow.opacity(0.12) : Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 14))
                            .opacity(got ? 1 : 0.6)
                        }
                    }
                }

                section("What the pros would tell you") {
                    ForEach(ProTips.forHabits(recentNotes)) { t in
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: t.icon).font(.title2).foregroundStyle(.orange).frame(width: 34)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(t.title).font(.headline)
                                Text(t.body).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }

                Text("Apex scores technique, never speed. Going faster never earns points, and a run with a speed alert earns no XP or best. Posted limits govern.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding()
        }
        .appBackground()
        .navigationTitle("Apex")
    }

    private var header: some View {
        HStack(spacing: 18) {
            ZStack {
                Circle().stroke(Color.primary.opacity(0.1), lineWidth: 12)
                Circle().trim(from: 0, to: p.levelProgress)
                    .stroke(LinearGradient(colors: [.orange, .yellow], startPoint: .top, endPoint: .bottom),
                            style: StrokeStyle(lineWidth: 12, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                VStack(spacing: 0) {
                    Image(systemName: "trophy.fill").font(.title2).foregroundStyle(.orange)
                    Text(p.level.name.uppercased()).font(.system(.headline, design: .rounded).weight(.heavy))
                }
            }
            .frame(width: 120, height: 120)
            VStack(alignment: .leading, spacing: 4) {
                Text("\(p.xp) XP").font(.system(.title, design: .rounded).weight(.heavy))
                if let n = p.level.next { Text("\(n - p.xp) XP to \(ApexProfile.levels.first { $0.1 == n }?.0 ?? "next")").font(.caption).foregroundStyle(.secondary) }
                Text("\(p.cleanCorners) clean corners · best combo x\(p.bestCombo)").font(.caption).foregroundStyle(.secondary)
                Text("\(p.runs) runs · \(p.perfectRuns) perfect").font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
    }

    private func section<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.title3.bold())
            content()
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .dashPanel()
    }
}

/// Garage / Twisties entry card.
struct ApexCard: View {
    var store: ApexStore = .shared
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "trophy.fill").font(.system(size: 30)).foregroundStyle(.orange)
                .frame(width: 56, height: 56).background(Color.orange.opacity(0.15), in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text("Apex").font(.title3.bold())
                    if !Premium.isActive { Image(systemName: "crown.fill").font(.caption).foregroundStyle(.orange) }
                }
                Text("\(store.profile.level.name) · \(store.profile.xp) XP · \(store.profile.badges.count) badges").font(.subheadline).foregroundStyle(.secondary)
                ProgressView(value: store.profile.levelProgress).tint(.orange)
            }
        }
        .padding(.vertical, 6)
    }
}
