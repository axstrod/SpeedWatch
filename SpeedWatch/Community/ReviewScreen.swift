import SwiftUI

/// Admins only: everything reported or waiting for a person, and the feed's
/// off switch. The server checks the account again on every call.
struct ReviewScreen: View {
    @State private var store = ReviewStore.shared
    @State private var pages = 40

    var body: some View {
        List {
            if let p = store.problem { Section { Text(p).foregroundStyle(.orange) } }
            if store.items.isEmpty {
                Section { Label("Nothing waiting", systemImage: "checkmark.circle").foregroundStyle(.secondary) }
            }
            ForEach(store.items) { i in Section { ReviewCard(item: i, store: store) } }
            Section {
                Toggle("Feed is on", isOn: Binding(get: { store.feedOn }, set: { on in Task { await store.setFeed(on: on, pages: pages) } }))
                Stepper("Pages a day: \(pages)", value: $pages, in: 0...2000, step: 20) { editing in
                    if !editing { Task { await store.setFeed(on: store.feedOn, pages: pages) } }
                }
            } header: { Text("Feed") } footer: {
                Text("A page is 10 photos, about 2.5 MB. 40 a day stays inside Supabase's free plan with room for the rest of the app. On the $25 plan, 2,000 is fine.")
            }
        }
        .appBackground()
        .navigationTitle("Review")
        .navigationBarTitleDisplayMode(.inline)
        .task { await store.load(); await store.loadSettings(); pages = store.pagesPerDay }
        .refreshable { await store.load() }
    }
}

private struct ReviewCard: View {
    let item: ReviewItem
    let store: ReviewStore
    @State private var shown = false
    @State private var confirm: ReviewStore.Decision?
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(item.handle ?? "Unknown").font(.headline)
                Spacer()
                let h = item.hoursLeft()
                Text(h > 0 ? "\(h)h left" : "Overdue").font(.caption.weight(.semibold)).foregroundStyle(h > 6 ? Color.secondary : Color.red)
            }
            if item.illegal { legal } else { normal }
        }
        .padding(.vertical, 4)
        .disabled(busy)
        .confirmationDialog(confirm == .ban ? "Ban \(item.handle ?? "this account")?" : "Remove this?",
                            isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }),
                            titleVisibility: .visible, presenting: confirm) { d in
            Button(d == .ban ? "Remove and ban" : "Remove", role: .destructive) { decide(d) }
        } message: { d in
            Text(d == .ban ? "Everything they posted is hidden and they can't post again. This can't be undone from the app." : "It's deleted for good.")
        }
    }

    @ViewBuilder private var normal: some View {
        Text(why).font(.subheadline.weight(.semibold))
        if let note = item.note { Text(note).font(.subheadline).foregroundStyle(.secondary) }
        if let b = item.body, !b.isEmpty { Text(verbatim: b).font(.subheadline) }
        if let key = item.photoKey {
            FeedImage(key: key, ratio: 1.3)
                .blur(radius: shown ? 0 : 28).clipped()
                .overlay { if !shown { Text("Tap to show photo").font(.subheadline.weight(.semibold)) } }
                .onTapGesture { shown.toggle() }
                .accessibilityLabel(shown ? "Photo" : "Hidden photo, tap to show")
        }
        Text(item.status == "visible" ? "Others can see it now." : "Hidden from everyone until you decide.")
            .font(.caption).foregroundStyle(.secondary)
        HStack {
            Button { decide(.keep) } label: { Text(item.status == "pending" ? "Post it" : "Keep").frame(maxWidth: .infinity) }
                .buttonStyle(.bordered).accessibilityIdentifier("reviewKeep")
            Button { confirm = .remove } label: { Text("Remove").frame(maxWidth: .infinity) }
                .buttonStyle(.borderedProminent).tint(.red).accessibilityIdentifier("reviewRemove")
        }
        Button("Remove and ban account", role: .destructive) { confirm = .ban }.font(.subheadline).buttonStyle(.borderless)
    }

    /// The photo is never shown here. US law requires a report once we know.
    @ViewBuilder private var legal: some View {
        Text("Possible sexual image of a minor").font(.subheadline.weight(.semibold)).foregroundStyle(.red)
        Text("Nobody can see it, and the file is kept as evidence. US law requires reporting it to NCMEC as soon as you reasonably can. Don't try to view, save or send the photo. In the report, give the account name, the date and this number:")
            .font(.subheadline)
        Text(item.target.uuidString.lowercased()).font(.caption.monospaced()).textSelection(.enabled)
        Link("Open report.cybertip.org", destination: URL(string: "https://report.cybertip.org")!).font(.subheadline.weight(.semibold))
        Button("I reported it. Ban the account", role: .destructive) { confirm = .ban }.buttonStyle(.bordered)
    }

    private var why: String {
        guard !item.reasons.isEmpty else { return item.type == "post" ? "Photo waiting to be posted" : "Waiting" }
        let what = item.type == "post" ? "Photo" : item.type.replacingOccurrences(of: "_", with: " ").capitalized
        return "\(what) reported by \(item.reporters): \(item.reasons.map { reportTitle($0).lowercased() }.joined(separator: ", "))"
    }

    private func decide(_ d: ReviewStore.Decision) {
        busy = true
        Task { await store.decide(item, d); busy = false }
    }
}
