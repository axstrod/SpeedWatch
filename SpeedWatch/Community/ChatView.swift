import SwiftUI

/// Messages with one friend, or the group chat of the convoy you're in.
struct ChatView: View {
    let chat: Chat
    @State private var people = PeopleStore.shared
    @State private var messages: [ChatMessage] = []
    @State private var loaded = false
    @State private var older = true
    @State private var draft = ""
    @State private var sending = false
    @State private var problem: String?
    @State private var reporting: ChatMessage?
    @State private var joining: String?
    @State private var passenger = false
    @State private var moving = false
    @FocusState private var typing: Bool

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 6) {
                    if loaded, older, messages.count >= 50 {
                        Button("Show older") { Task { await loadOlder() } }.font(.subheadline).padding(8)
                    }
                    if loaded, messages.isEmpty, problem == nil {
                        Text(chat.isConvoy ? "Everyone in the convoy sees what's written here. The chat closes when the convoy ends."
                             : "Say hi to \(chat.title).")
                            .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(40)
                    }
                    ForEach(Array(messages.enumerated()), id: \.element.id) { i, m in
                        bubble(m, first: i == 0 || messages[i - 1].author != m.author).id(m.id)
                    }
                }
                .padding(12)
            }
            .defaultScrollAnchor(.bottom)
            .onChange(of: messages.last?.id) { _, id in if let id { withAnimation { proxy.scrollTo(id, anchor: .bottom) } } }
        }
        .overlay { if !loaded { ProgressView() } }
        .appBackground()
        .navigationTitle(chat.title)
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) { VStack(spacing: 0) { if let problem { note(problem) }; composer } }
        .task {
            while !Task.isCancelled {
                await refresh()
                moving = (AppModel.shared.trip.location.fix?.speed ?? 0) > 4      // about 9 mph
                try? await Task.sleep(for: .seconds(4))
            }
        }
        .sheet(isPresented: Binding(get: { joining != nil }, set: { if !$0 { joining = nil } })) {
            if let joining { JoinConvoySheet(door: .code(joining)) }
        }
        .confirmationDialog("What's wrong with this message?", isPresented: Binding(get: { reporting != nil }, set: { if !$0 { reporting = nil } }),
                            titleVisibility: .visible, presenting: reporting) { m in
            ForEach(Community.reportReasons, id: \.self) { r in
                Button(reportTitle(r)) {
                    act {
                        try await people.community.report(type: "message", id: m.id, reason: r)
                        messages.removeAll { $0.id == m.id }
                        hidden.insert(m.id)
                        problem = "Reported. We read this one message, not the rest of the chat."
                    }
                }
            }
        } message: { m in Text("Someone at CurveCrew reads this message. We don't tell \(m.handle).") }
    }

    @State private var hidden: Set<UUID> = []

    private func bubble(_ m: ChatMessage, first: Bool) -> some View {
        let mine = PeopleStore.isDemo ? m.handle == "you" : people.isMe(m.author)
        return VStack(alignment: mine ? .trailing : .leading, spacing: 2) {
            if first && !mine && chat.isConvoy {
                HandleMenu(handle: m.handle, user: m.author) { Text(m.handle).font(.caption.weight(.semibold)).foregroundStyle(.secondary) }.padding(.top, 6)
            }
            VStack(alignment: .leading, spacing: 8) {
                // Plain text on purpose: web links in messages aren't tappable.
                Text(verbatim: m.body).font(.body)
                if let code = m.convoyCode {
                    Button { joining = code } label: { Label(mine ? "Open the convoy" : "Join the convoy", systemImage: "car.2.fill") }
                        .buttonStyle(.borderedProminent)
                }
            }
            .padding(.horizontal, 13).padding(.vertical, 9)
            .background(mine ? Theme.accent.opacity(0.28) : Theme.panel, in: .rect(cornerRadius: 17))
            .contextMenu {
                if mine {
                    Button("Unsend", systemImage: "trash", role: .destructive) {
                        act { try await people.unsend(m); messages.removeAll { $0.id == m.id }; hidden.insert(m.id) }
                    }
                } else {
                    Button("Report message", systemImage: "flag") { reporting = m }
                    Button("Block \(m.handle)", systemImage: "hand.raised", role: .destructive) {
                        act { try await people.block(m.author); messages.removeAll { $0.author == m.author } }
                    }
                }
            }
            if m.id == messages.last?.id { Text(feedAge(m.createdAt)).font(.caption2).foregroundStyle(.secondary) }
        }
        .frame(maxWidth: 290, alignment: mine ? .trailing : .leading)
        .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
    }

    private func note(_ t: String) -> some View {
        Text(t).font(.footnote).foregroundStyle(.orange).padding(.horizontal, 16).padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading).background(.bar)
    }

    @ViewBuilder private var composer: some View {
        if moving && !passenger {
            HStack {
                Label("Typing is off while you're moving", systemImage: "steeringwheel").font(.subheadline)
                Spacer()
                Button("I'm a passenger") { passenger = true }.font(.subheadline)
            }
            .padding(14).background(.bar)
        } else {
            HStack(alignment: .bottom, spacing: 10) {
                TextField("Message", text: $draft, axis: .vertical).lineLimit(1...5).focused($typing).accessibilityIdentifier("messageField")
                Button("Send") { Task { await send() } }.fontWeight(.semibold)
                    .disabled(sending || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.horizontal, 16).padding(.vertical, 11)
            .background(Theme.panel, in: .rect(cornerRadius: 22))
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(.bar)
        }
    }

    private func refresh() async {
        do {
            let page = try await people.messages(chat)
            // What was unsent or hidden inside this page goes away here too.
            let start = page.last?.createdAt ?? .distantFuture
            messages = PeopleStore.merged(page.isEmpty ? [] : messages.filter { $0.createdAt < start }, page).filter { !hidden.contains($0.id) }
            if !loaded { older = page.count == 50 }
            if chat.isConvoy { ConvoySession.shared.chatRead(messages.last?.createdAt) }
            loaded = true
            if problem == Self.offline { problem = nil }
        } catch is CancellationError {
        } catch let e as URLError {
            if e.code != .cancelled { problem = Self.offline; loaded = true }
        } catch { problem = feedProblem(error); loaded = true }
    }
    private static let offline = "You're offline. Messages show up when you have signal."

    private func loadOlder() async {
        guard let first = messages.first, let page = try? await people.messages(chat, before: first.createdAt) else { return }
        messages = PeopleStore.merged(messages, page)
        older = page.count == 50
    }

    private func send() async {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !sending else { return }
        sending = true; defer { sending = false }
        do { try await people.send(text, to: chat); draft = ""; problem = nil; await refresh() }
        catch { problem = feedProblem(error) }
    }

    private func act(_ f: @escaping () async throws -> Void) {
        Task { do { try await f() } catch { problem = feedProblem(error) } }
    }
}
