import PhotosUI
import SwiftUI

/// Photo wall for a spot or a road: everyone's photos, reactions, threads.
struct PhotoWallView: View {
    let title: String
    var spotID: String? = nil
    var roadID: String? = nil
    var community: Community = .shared

    @State private var posts: [Post] = []
    @State private var error: String?
    @State private var loading = false
    @State private var composing = false

    var body: some View {
        List {
            if let error {
                Label(error, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.orange)
            }
            if posts.isEmpty && !loading && error == nil {
                ContentUnavailableView("No photos yet", systemImage: "camera",
                                       description: Text("Be the first to post one from here."))
            }
            ForEach(posts) { p in
                NavigationLink { PostThreadView(post: p, community: community) { reload() } } label: {
                    PostCard(post: p, community: community) { reload() }
                }
            }
        }
        .listStyle(.plain)
        .appBackground()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { composing = true } label: { Label("Post a photo", systemImage: "camera.badge.plus") }
                    .accessibilityIdentifier("newPost")
            }
        }
        .overlay { if loading && posts.isEmpty { ProgressView() } }
        .refreshable { await load() }
        .task { await load() }
        .sheet(isPresented: $composing) {
            NewPostSheet(spotID: spotID, roadID: roadID, community: community) { reload() }
        }
    }

    private func reload() { Task { await load() } }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            try await community.ensureSignedIn()
            posts = try await community.posts(spotID: spotID, roadID: roadID)
            error = nil
            print("SpeedWatch COMMUNITY wall \(spotID ?? roadID ?? "") posts=\(posts.count)"); fflush(stdout)
        } catch {
            self.error = "Couldn't load photos: \(error.localizedDescription)"
            print("SpeedWatch COMMUNITY error \(error)"); fflush(stdout)
        }
    }
}

/// One post: photo, author, caption, reactions, comment count, safety menu.
struct PostCard: View {
    let post: Post
    let community: Community
    var changed: () -> Void
    @State private var image: UIImage?
    @State private var reporting = false
    @State private var busy = false

    private var mine: Bool { post.author.uuidString.lowercased() == community.api.session?.userID.lowercased() }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("@\(post.profiles?.handle ?? "driver")").font(.subheadline.weight(.semibold))
                if let car = post.profiles?.car { Text(car).font(.caption).foregroundStyle(.secondary) }
                Spacer()
                Text(post.createdAt, style: .relative).font(.caption2).foregroundStyle(.secondary)
                Menu {
                    if mine {
                        Button("Delete post", role: .destructive) { act { try await community.deletePost(post) } }
                    } else {
                        Button("Report post", systemImage: "flag") { reporting = true }
                        Button("Block @\(post.profiles?.handle ?? "user")", systemImage: "hand.raised", role: .destructive) {
                            act { try await community.block(post.author) }
                        }
                    }
                } label: { Image(systemName: "ellipsis").padding(6) }
                .accessibilityLabel("Post options")
            }
            ZStack {
                Rectangle().fill(.gray.opacity(0.15))
                if let image { Image(uiImage: image).resizable().scaledToFill() } else { ProgressView() }
            }
            .frame(height: 240)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            if post.status != "visible" {
                Label("Waiting for review: only you can see this", systemImage: "hourglass").font(.caption).foregroundStyle(.orange)
            }
            if let c = post.caption, !c.isEmpty { Text(c).font(.subheadline) }
            HStack(spacing: 8) {
                ForEach(post.tally(me: community.api.session?.userID), id: \.emoji) { t in
                    Button { act { try await community.toggleReaction(t.emoji, on: post) } } label: {
                        Text(t.count > 0 ? "\(t.emoji) \(t.count)" : t.emoji)
                            .font(.subheadline)
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(Capsule().fill(t.mine ? Theme.accent.opacity(0.3) : Color.gray.opacity(0.15)))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(t.emoji) \(t.count)\(t.mine ? ", you reacted" : "")")
                }
                Spacer()
                Label("\(post.commentCount)", systemImage: "bubble.left").font(.caption).foregroundStyle(.secondary)
            }
            .disabled(busy)
        }
        .padding(.vertical, 6)
        .task(id: post.photoKey) { image = await community.image(post.photoKey) }
        .confirmationDialog("Why are you reporting this?", isPresented: $reporting, titleVisibility: .visible) {
            ForEach(Community.reportReasons, id: \.self) { r in
                Button(r.capitalized) { act { try await community.report(type: "post", id: post.id, reason: r) } }
            }
        }
    }

    private func act(_ f: @escaping () async throws -> Void) {
        busy = true
        Task { try? await f(); busy = false; changed() }
    }
}

/// A post and its thread of comments.
struct PostThreadView: View {
    @State var post: Post
    let community: Community
    var changed: () -> Void
    @State private var comments: [Comment] = []
    @State private var draft = ""
    @State private var reportingComment: Comment?
    @State private var error: String?
    @State private var needsProfile = false

    var body: some View {
        List {
            PostCard(post: post, community: community) { Task { await refresh() }; changed() }
            Section("Thread") {
                if comments.isEmpty { Text("No comments yet.").foregroundStyle(.secondary) }
                ForEach(comments) { c in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text("@\(c.profiles?.handle ?? "driver")").font(.caption.weight(.semibold))
                            Spacer()
                            Text(c.createdAt, style: .relative).font(.caption2).foregroundStyle(.secondary)
                        }
                        Text(c.body).font(.subheadline)
                    }
                    .swipeActions {
                        if c.author.uuidString.lowercased() == community.api.session?.userID.lowercased() {
                            Button("Delete", role: .destructive) { Task { try? await community.deleteComment(c); await refresh() } }
                        } else {
                            Button("Report") { reportingComment = c }.tint(.orange)
                            Button("Block") { Task { try? await community.block(c.author); await refresh() } }.tint(.red)
                        }
                    }
                }
            }
            if let error { Text(error).font(.footnote).foregroundStyle(.orange) }
        }
        .appBackground()
        .navigationTitle("Thread")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            HStack {
                TextField("Add a comment", text: $draft, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(1...4)
                Button("Send") { Task { await send() } }
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding()
            .background(.bar)
        }
        .task { await refresh() }
        .sheet(isPresented: $needsProfile) { ProfileSetupSheet(community: community) { Task { await send() } } }
        .confirmationDialog("Why are you reporting this comment?", isPresented: Binding(
            get: { reportingComment != nil }, set: { if !$0 { reportingComment = nil } }), titleVisibility: .visible) {
            ForEach(Community.reportReasons, id: \.self) { r in
                Button(r.capitalized) {
                    if let c = reportingComment { Task { try? await community.report(type: "comment", id: c.id, reason: r) } }
                }
            }
        }
    }

    private func refresh() async {
        if let p = try? await community.post(post.id) { post = p }
        comments = (try? await community.comments(on: post)) ?? comments
    }

    private func send() async {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        do {
            try await community.ensureSignedIn()
            guard community.profile != nil else { needsProfile = true; return }
            try await community.addComment(text, to: post)
            draft = ""
            error = nil
            await refresh()
            changed()
        } catch { self.error = error.localizedDescription }
    }
}

/// Pick a photo, add a caption, post.
struct NewPostSheet: View {
    var spotID: String?
    var roadID: String?
    let community: Community
    var posted: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var item: PhotosPickerItem?
    @State private var image: UIImage?
    @State private var caption = ""
    @State private var posting = false
    @State private var error: String?
    @State private var needsProfile = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    PhotosPicker(selection: $item, matching: .images) {
                        if let image {
                            Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 260)
                                .frame(maxWidth: .infinity)
                        } else {
                            Label("Choose a photo", systemImage: "photo.on.rectangle").frame(maxWidth: .infinity, minHeight: 120)
                        }
                    }
                    TextField("Caption (optional)", text: $caption, axis: .vertical).lineLimit(1...4)
                }
                Section {
                    Label("Location and camera details are removed from the photo before upload.", systemImage: "location.slash")
                    Label("Licence plates the phone can read are blurred.", systemImage: "eye.slash")
                    Label("No street racing, no people's faces or addresses without consent.", systemImage: "hand.raised")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                if let error { Text(error).foregroundStyle(.orange) }
            }
            .navigationTitle("New photo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if posting { ProgressView() } else {
                        Button("Post") { Task { await post() } }.disabled(image == nil)
                    }
                }
            }
            .onChange(of: item) { _, new in
                Task {
                    if let data = try? await new?.loadTransferable(type: Data.self) { image = UIImage(data: data) }
                }
            }
            .sheet(isPresented: $needsProfile) { ProfileSetupSheet(community: community) { Task { await post() } } }
        }
    }

    private func post() async {
        guard let image else { return }
        posting = true
        defer { posting = false }
        do {
            try await community.ensureSignedIn()
            guard community.profile != nil else { needsProfile = true; return }
            try await community.createPost(image: image, caption: caption, spotID: spotID, roadID: roadID)
            posted()
            dismiss()
        } catch { self.error = "Couldn't post: \(error.localizedDescription)" }
    }
}

/// Pick a handle (and optionally your car) before your first post.
struct ProfileSetupSheet: View {
    let community: Community
    var done: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var handle = ""
    @State private var car = ""
    @State private var error: String?
    @State private var saving = false
    @State private var agreed = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Handle", text: $handle).textInputAutocapitalization(.never).autocorrectionDisabled()
                    TextField("Your car (optional), e.g. 2019 Miata", text: $car)
                } footer: {
                    if Community.reservedHandle(handle) {
                        Text("That name is reserved. Pick another.").foregroundStyle(.orange)
                    } else {
                        Text("3–20 letters, numbers or _. Shown on your posts. Don't use your real name if you'd rather not.")
                    }
                }
                Section {
                    Toggle("I agree to the community rules", isOn: $agreed)
                        .accessibilityIdentifier("agreeRules")
                    Link("Read the community rules", destination: LegalLinks.terms).font(.footnote)
                } footer: {
                    Text("Zero tolerance for objectionable content or abusive users: no nudity, hate, harassment, threats, street racing or takeovers, or other people's plates, faces or addresses without consent. Reported posts are reviewed and removed, and accounts that break the rules are blocked.")
                }
                if let error { Text(error).foregroundStyle(.orange) }
            }
            .navigationTitle("Pick a handle")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { Task { await save() } }.disabled(!Community.validHandle(handle) || !agreed || saving)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func save() async {
        saving = true
        defer { saving = false }
        do {
            try await community.createProfile(handle: handle, car: car.isEmpty ? nil : String(car.prefix(60)))
            dismiss()
            done()
        } catch {
            self.error = error.localizedDescription.contains("duplicate") ? "That handle is taken."
                : error.localizedDescription.contains("handle_not_reserved") ? "That name is reserved. Pick another." : error.localizedDescription
        }
    }
}

/// You > Account: status, add email, sign out, delete account.
struct AccountView: View {
    var community: Community = .shared
    @State private var email = ""
    @State private var code = ""
    @State private var codeSent = false
    @State private var emailTaken = false
    @State private var message: String?
    @State private var confirmDelete = false
    @State private var working = false
    @State private var pickingHandle = false

    private var session: AuthSession? { community.api.session }

    var body: some View {
        Form {
            Section {
                if let s = session {
                    if let p = community.profile {
                        LabeledContent("Handle", value: "@\(p.handle)")
                    } else {
                        Button("Pick your handle") { pickingHandle = true }
                            .accessibilityIdentifier("pickHandle")
                    }
                    LabeledContent("Sign-in", value: s.isAnonymous ? "This phone only" : (s.email ?? "Email"))
                } else {
                    Text("No account yet. One is made automatically when you post a photo or comment.")
                }
            } footer: {
                if session?.isAnonymous ?? false {
                    Text("Your account lives on this phone. Add an email so you can sign back in on a new phone. Sign in with Apple comes later.")
                }
            }
            if session == nil || session?.isAnonymous == true { emailSection }
            if let message { Text(message).font(.footnote).foregroundStyle(.secondary) }
            if session != nil {
                Section {
                    Button("Sign out") { community.signOut(); codeSent = false; code = ""; message = nil }
                    Button("Delete account", role: .destructive) { confirmDelete = true }
                } footer: {
                    Text("Deleting removes your profile, photos, comments, reactions and reports from the server. Drives and cars stay on this phone.")
                }
            }
        }
        .appBackground()
        .navigationTitle("Account")
        .disabled(working)
        .task { try? await community.api.refreshUser(); try? await community.loadProfile() }
        .sheet(isPresented: $pickingHandle) { ProfileSetupSheet(community: community) {} }
        .alert("This email already has an account", isPresented: $emailTaken) {
            Button("Sign in to it") { sendCode(toExistingAccount: true) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("We'll email you a code to sign in. Anything you posted from this phone's temporary account stays with that one and won't move over. Drives and cars stay on this phone.")
        }
        .confirmationDialog("Delete your account and everything you've posted?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete account", role: .destructive) { run { try await community.deleteAccount(); message = "Account deleted." } }
        }
    }

    private var emailSection: some View {
        Section("Email sign-in") {
            TextField("you@example.com", text: $email)
                .keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
            if codeSent {
                TextField("Code from the email", text: $code).keyboardType(.numberPad).textContentType(.oneTimeCode)
                Button("Verify code") { run { try await community.api.verifyEmailCode(email, code: code); try await community.loadProfile(); codeSent = false; message = "Signed in." } }
                    .disabled(code.filter(\.isNumber).count < 6)
                Button("Use a different email or resend") { codeSent = false; code = ""; message = nil }
            } else {
                Button("Email me a code") { sendCode() }
                    .disabled(!email.contains("@"))
            }
        }
    }

    private func sendCode(toExistingAccount: Bool = false) {
        run {
            do {
                try await community.api.sendEmailCode(email, toExistingAccount: toExistingAccount)
                code = ""; codeSent = true; message = "Check your email for the code."
            } catch SupabaseError.emailTaken {
                message = nil; emailTaken = true
            }
        }
    }

    private func run(_ f: @escaping () async throws -> Void) {
        working = true
        Task {
            do { try await f() } catch { message = error.localizedDescription }
            working = false
        }
    }
}
