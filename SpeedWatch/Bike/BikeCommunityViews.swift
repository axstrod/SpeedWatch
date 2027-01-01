import SwiftUI
import UniformTypeIdentifiers

/// The community box on a trail page: rating, latest conditions, and the riders' thread
/// (reviews and trail updates). Replaces outside review links.
struct TrailCommunitySection: View {
    let trail: BikeTrail
    @State private var bc = BikeCommunity.shared
    @State private var posts: [TrailPost] = []
    @State private var loaded = false
    @State private var error: String?
    @State private var composing: String?          // "review" or "update"
    @State private var reporting: TrailPost?

    private var summary: TrailSummary? { bc.summaries[trail.id] }

    var body: some View {
        Section {
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    if let s = summary, let avg = s.avgRating {
                        Label(String(format: "%.1f", avg), systemImage: "star.fill").font(.title3.weight(.bold)).foregroundStyle(.yellow)
                        Text("\(s.reviews) rider review\(s.reviews == 1 ? "" : "s")").font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text("No reviews yet").font(.subheadline.weight(.semibold))
                        Text("Be the first after your ride.").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if let c = summary?.lastCondition.flatMap(TrailCondition.init(rawValue:)) {
                    VStack(alignment: .trailing, spacing: 2) {
                        Label(c.title, systemImage: c.icon).font(.subheadline.weight(.semibold))
                        if let at = summary?.conditionAt { Text(at, style: .relative).font(.caption2).foregroundStyle(.secondary) + Text(" ago").font(.caption2).foregroundStyle(.secondary) }
                    }
                } else {
                    Text("No condition reports this week").font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
                }
            }
            HStack {
                Button { composing = "update" } label: { Label("Trail update", systemImage: "exclamationmark.bubble.fill") }
                    .buttonStyle(.bordered).accessibilityIdentifier("trailUpdate")
                Spacer()
                Button { composing = "review" } label: { Label("Review", systemImage: "star.bubble.fill") }
                    .buttonStyle(.bordered).accessibilityIdentifier("trailReview")
            }
            if !loaded {
                ProgressView().frame(maxWidth: .infinity)
            } else if posts.isEmpty {
                Text(error ?? "No posts yet. Ride it and tell everyone how it's running.").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(posts) { p in
                TrailPostRow(post: p)
                    .contextMenu {
                        if bc.isMine(p) {
                            Button("Delete", role: .destructive) { Task { try? await bc.delete(p); await load() } }
                        } else {
                            Button("Report", systemImage: "flag") { reporting = p }
                            Button("Block @\(p.profiles?.handle ?? "rider")", systemImage: "hand.raised") {
                                Task { try? await bc.community.block(p.author); await load() }
                            }
                        }
                    }
            }
        } header: {
            Text("Riders: reviews and trail conditions")
        } footer: {
            Text("Posted by riders in the app. Long-press a post to report or block.")
        }
        .task { await load() }
        .sheet(item: Binding(get: { composing.map { ComposeKind(kind: $0) } }, set: { composing = $0?.kind })) { c in
            TrailPostSheet(trails: [trail], kind: c.kind, ride: nil) { Task { await load() } }
        }
        .confirmationDialog("Why are you reporting this?", isPresented: Binding(get: { reporting != nil }, set: { if !$0 { reporting = nil } }),
                            titleVisibility: .visible) {
            ForEach(Community.reportReasons, id: \.self) { r in
                Button(r.capitalized) {
                    if let p = reporting { Task { try? await bc.community.report(type: "trail_post", id: p.id, reason: r) } }
                }
            }
        }
    }

    private func load() async {
        do { posts = try await bc.posts(trail: trail.id); error = nil } catch { self.error = "Couldn't load posts: \(error.localizedDescription)" }
        await bc.refreshSummaries()
        loaded = true
    }
}

private struct ComposeKind: Identifiable { var kind: String; var id: String { kind } }

struct TrailPostRow: View {
    let post: TrailPost
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                HandleMenu(handle: post.profiles?.handle ?? "rider", user: post.author) { Text("@\(post.profiles?.handle ?? "rider")").font(.caption.weight(.semibold)) }
                if post.kind == "review", let r = post.rating {
                    Text(String(repeating: "★", count: r) + String(repeating: "☆", count: 5 - r)).font(.caption).foregroundStyle(.yellow)
                }
                if post.rideID != nil { Image(systemName: "point.topleft.down.to.point.bottomright.curvepath").font(.caption2).foregroundStyle(.secondary) }
                Spacer()
                Text(post.createdAt, style: .relative).font(.caption2).foregroundStyle(.secondary)
            }
            if let c = post.condition.flatMap(TrailCondition.init(rawValue:)) {
                Label(c.title, systemImage: c.icon).font(.caption.weight(.semibold)).foregroundStyle(.orange)
            }
            if let b = post.body, !b.isEmpty { Text(b).font(.subheadline) }
        }
        .padding(.vertical, 2)
    }
}

/// Write a review (stars) or a trail update (conditions) for one or more trails.
struct TrailPostSheet: View {
    let trails: [BikeTrail]
    let kind: String
    let ride: BikeRide?
    var done: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var bc = BikeCommunity.shared
    @State private var rating = 0
    @State private var condition: TrailCondition?
    @State private var text = ""
    @State private var busy = false
    @State private var error: String?
    @State private var needsProfile = false

    var body: some View {
        NavigationStack {
            Form {
                Section { Text(trails.map(\.name).joined(separator: ", ")).font(.headline) }
                if kind == "review" {
                    Section("Rating") { StarPicker(rating: $rating) }
                }
                Section("Conditions") { ConditionPicker(condition: $condition) }
                Section(kind == "review" ? "Your review" : "What's it like right now?") {
                    TextField(kind == "review" ? "Flow, jumps, what to watch for…" : "Downed tree after the 2nd jump, tacky up top…", text: $text, axis: .vertical)
                        .lineLimit(3...8)
                }
                if let error { Text(error).foregroundStyle(.red).font(.caption) }
            }
            .navigationTitle(kind == "review" ? "Review" : "Trail update")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Post") { Task { await submit() } }
                        .disabled(busy || (kind == "review" ? rating == 0 : (condition == nil && text.trimmingCharacters(in: .whitespaces).isEmpty)))
                }
            }
            .sheet(isPresented: $needsProfile) { ProfileSetupSheet(community: bc.community) { Task { await submit() } } }
        }
    }

    private func submit() async {
        busy = true; defer { busy = false }
        do {
            try await bc.community.ensureSignedIn()
            guard bc.community.profile != nil else { needsProfile = true; return }
            for t in trails {
                try await bc.post(trail: t.id, kind: kind, rating: kind == "review" ? rating : nil, condition: condition, body: text, ride: ride?.uploadedID)
            }
            done(); dismiss()
        } catch { self.error = error.localizedDescription }
    }
}

struct StarPicker: View {
    @Binding var rating: Int
    var body: some View {
        HStack(spacing: 10) {
            ForEach(1...5, id: \.self) { i in
                Button { rating = i } label: {
                    Image(systemName: i <= rating ? "star.fill" : "star").font(.title2).foregroundStyle(.yellow)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(i) star\(i == 1 ? "" : "s")")
            }
        }
    }
}

struct ConditionPicker: View {
    @Binding var condition: TrailCondition?
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 8)], spacing: 8) {
            ForEach(TrailCondition.allCases) { c in
                Button { condition = condition == c ? nil : c } label: {
                    Label(c.title, systemImage: c.icon).font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 34)
                        .background(condition == c ? Color.orange.opacity(0.35) : Color.secondary.opacity(0.15), in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
            }
        }
    }
}

// MARK: - After a ride: the review popup

/// Shown automatically when a recorded or imported ride finishes.
struct RideReviewSheet: View {
    let ride: BikeRide
    @Environment(\.dismiss) private var dismiss
    @State private var bc = BikeCommunity.shared
    @State private var share = true
    @State private var ratings: [String: Int] = [:]
    @State private var condition: TrailCondition?
    @State private var text = ""
    @State private var busy = false
    @State private var error: String?
    @State private var needsProfile = false

    private var trails: [BikeTrail] { ride.trailIDs.compactMap(RideTrails.find) }
    /// Tracks can only be shared around UCSC for now; reviews work everywhere.
    private var canShare: Bool { BikeRideMath.shareable(ride.points).count > 1 }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Distance", value: String(format: "%.2f mi", ride.distanceM / 1609.34))
                    if ride.durationS > 0 { LabeledContent("Time", value: Duration.seconds(ride.durationS).formatted(.time(pattern: .hourMinuteSecond))) }
                    if ride.gainFt > 0 { LabeledContent("Climb", value: "\(ride.gainFt) ft") }
                } header: { Text("Nice ride!") }
                if trails.isEmpty {
                    Section { Text("This ride didn't follow any mapped trail closely enough to review one.").font(.caption).foregroundStyle(.secondary) }
                } else {
                    Section {
                        ForEach(trails) { t in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack { Text(BikePass.shared.name(t)).font(.subheadline.weight(.semibold)); Spacer(); AccessBadge(access: t.access, compact: true) }
                                StarPicker(rating: Binding(get: { ratings[t.id] ?? 0 }, set: { ratings[t.id] = $0 }))
                            }
                        }
                    } header: { Text("Rate the trails you rode") } footer: { Text("Skip any you don't want to rate.") }
                    Section("How were the trails?") { ConditionPicker(condition: $condition) }
                    Section("Anything riders should know?") {
                        TextField("Optional", text: $text, axis: .vertical).lineLimit(2...6)
                    }
                    if canShare {
                        Section {
                            Toggle("Share this ride with riders", isOn: $share)
                        } footer: {
                            Text("Only the part inside the trail area is shared, and the first and last 1,000 ft are cut off so nobody can see where you started or parked.")
                        }
                    }
                }
                if let error { Text(error).foregroundStyle(.red).font(.caption) }
            }
            .navigationTitle("Ride review")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Not now") { dismiss() } }
                if !trails.isEmpty {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Post") { Task { await submit() } }.disabled(busy).accessibilityIdentifier("ridePost")
                    }
                }
            }
            .sheet(isPresented: $needsProfile) { ProfileSetupSheet(community: bc.community) { Task { await submit() } } }
        }
        .accessibilityIdentifier("rideReview")
    }

    private func submit() async {
        busy = true; defer { busy = false }
        do {
            try await bc.community.ensureSignedIn()
            guard bc.community.profile != nil else { needsProfile = true; return }
            var rideID = ride.uploadedID
            if share, canShare, rideID == nil { rideID = try await bc.upload(ride) }
            for t in trails {
                let r = ratings[t.id] ?? 0
                guard r > 0 || condition != nil || !text.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
                try await bc.post(trail: t.id, kind: r > 0 ? "review" : "update", rating: r > 0 ? r : nil,
                                  condition: condition, body: text, ride: rideID)
            }
            await bc.refreshSummaries()
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}

// MARK: - Record / import controls on the Bike map

struct BikeRideControls: View {
    @State private var rec = BikeRecorder.shared
    @State private var importing = false
    @State private var importError: String?
    @State private var now = Date()
    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        HStack(spacing: 8) {
            if rec.isRecording {
                VStack(alignment: .leading, spacing: 0) {
                    Text(Duration.seconds(now.timeIntervalSince(rec.startedAt ?? now)).formatted(.time(pattern: .hourMinuteSecond)))
                        .font(.headline.monospacedDigit())
                    Text(String(format: "%.2f mi", rec.distanceM / 1609.34)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                BikeCoachBadge()
                BikeCoachQuickToggles()
                Button { rec.stop() } label: { Label("Stop", systemImage: "stop.fill").font(.subheadline.weight(.bold)) }
                    .buttonStyle(.borderedProminent).tint(.red).accessibilityIdentifier("rideStop")
            } else {
                Button { rec.start() } label: { Label("Record ride", systemImage: "record.circle").font(.subheadline.weight(.bold)) }
                    .buttonStyle(.borderedProminent).tint(.orange).accessibilityIdentifier("rideRecord")
                BikeCoachQuickToggles()
                Button { importing = true } label: { Label("Upload GPX", systemImage: "square.and.arrow.down").font(.subheadline.weight(.semibold)) }
                    .buttonStyle(.bordered).accessibilityIdentifier("rideImport")
            }
        }
        .padding(8)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
        .onReceive(tick) { now = $0 }
        .fileImporter(isPresented: $importing, allowedContentTypes: [UTType(filenameExtension: "gpx") ?? .xml, .xml]) { result in
            guard case .success(let url) = result else { return }
            let ok = url.startAccessingSecurityScopedResource()
            defer { if ok { url.stopAccessingSecurityScopedResource() } }
            if let data = try? Data(contentsOf: url), rec.importGPX(data) { importError = nil } else { importError = "That file has no GPS track." }
        }
        .alert("Couldn't import", isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
            Button("OK") {}
        } message: { Text(importError ?? "") }
    }
}
