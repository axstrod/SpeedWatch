import AVKit
import PhotosUI
import SwiftUI

/// "Your preview video" on a road or route page: add, watch, replace or remove it.
struct RoadVideoSection: View {
    let key: String
    let name: String
    @State private var store = RoadVideoStore.shared
    @State private var picking = false
    @State private var browsing = false
    @State private var item: PhotosPickerItem?
    @State private var source: RoadVideoSource?
    @State private var watching: RoadVideo?
    @State private var removing = false
    @State private var problem: String?

    var body: some View {
        Section {
            Group {
                if let v = store.videos[key] {
                    Button { watching = v } label: { RoadVideoCard(video: v) }
                        .buttonStyle(.plain)
                        .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
                        .accessibilityLabel("Watch your video of \(name), \(RoadVideo.clock(v.seconds))")
                        .accessibilityIdentifier("watchRoadVideo")
                    Menu {
                        sources
                        Button("Remove video", systemImage: "trash", role: .destructive) { removing = true }
                    } label: { Label("Replace or remove", systemImage: "ellipsis.circle") }
                        .accessibilityIdentifier("changeRoadVideo")
                } else {
                    Menu { sources } label: { Label("Add your own preview video", systemImage: "video.badge.plus") }
                        .accessibilityIdentifier("addRoadVideo")
                }
            }
            if let problem { Text(problem).font(.footnote).foregroundStyle(.orange) }
        } header: {
            Text("Your preview video")
                .photosPicker(isPresented: $picking, selection: $item, matching: .videos, preferredItemEncoding: .current)
                .fileImporter(isPresented: $browsing, allowedContentTypes: [.movie]) { result in
                    switch result {
                    case .success(let url): source = .file(url)
                    case .failure(let e): problem = RoadVideoImport.message(for: e)
                    }
                }
                .sheet(item: $source) { RoadVideoAddSheet(source: $0, key: key, name: name) }
                .fullScreenCover(item: $watching) { RoadVideoScreen(video: $0) }
                .alert("Remove this video?", isPresented: $removing) {
                    Button("Remove", role: .destructive) { store.delete(key) }
                    Button("Cancel", role: .cancel) {}
                } message: { Text("It's deleted from CurveCrew. The original in Photos or Files stays.") }
                .onChange(of: item) { _, new in
                    guard let new else { return }
                    source = .photos(new)
                    item = nil
                }
                #if DEBUG
                .task {
                    // CI: open a clip as if it came from the Files app.
                    if let p = UserDefaults.standard.string(forKey: "SWRoadVideoFile"), source == nil, store.videos[key] == nil {
                        source = .file(URL(fileURLWithPath: p))
                    }
                }
                #endif
        } footer: {
            Text("Film the road, or use a clip you have. It stays on this phone and only you see it.")
        }
    }

    @ViewBuilder private var sources: some View {
        Button("From Photos", systemImage: "photo.on.rectangle") { problem = nil; picking = true }
        Button("From Files", systemImage: "folder") { problem = nil; browsing = true }
    }
}

enum RoadVideoSource: Identifiable {
    case photos(PhotosPickerItem), file(URL)
    var id: String {
        switch self {
        case .photos(let i): "photos:\(i.itemIdentifier ?? "\(i.hashValue)")"
        case .file(let u): "file:\(u.path)"
        }
    }
}

/// The picture with a play button.
struct RoadVideoCard: View {
    let video: RoadVideo
    @State private var picture: UIImage?

    var body: some View {
        Color.black
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay { if let picture { Image(uiImage: picture).resizable().scaledToFill() } }
            .overlay { Image(systemName: "play.circle.fill").font(.system(size: 54)).foregroundStyle(.white, .black.opacity(0.5)) }
            .overlay(alignment: .bottomLeading) {
                Text(video.caption)
                    .font(.caption.weight(.semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(.black.opacity(0.6), in: .capsule)
                    .padding(8)
            }
            .clipShape(.rect(cornerRadius: 10))
            .contentShape(.rect)
            .task(id: video.file) { picture = RoadVideoStore.shared.thumbnail(video) }
    }
}

/// Gets the picked clip, lets you cut it to the road, and saves a phone-sized copy.
struct RoadVideoAddSheet: View {
    enum Step: Equatable { case loading, cutting(PickedClip), saving(PickedClip), failed(String) }

    let source: RoadVideoSource
    let key: String
    let name: String
    @Environment(\.dismiss) private var dismiss
    @State private var step = Step.loading
    @State private var player: AVPlayer?
    @State private var start = 0.0
    @State private var end = 0.0
    @State private var done = 0.0
    @State private var free = Int64.max
    @State private var note: String?
    @State private var saving: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            Group {
                switch step {
                case .loading:
                    VStack(spacing: 12) {
                        ProgressView().controlSize(.large)
                        Text("Getting your video…").font(.headline)
                        Text("Long clips, or ones stored in iCloud, can take a few minutes.")
                            .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                    .padding(30)
                case .cutting(let clip): cutter(clip)
                case .saving:
                    VStack(spacing: 14) {
                        ProgressView(value: done).frame(maxWidth: 260)
                        Text("Saving your video, \(Int(done * 100))%").font(.headline).monospacedDigit()
                        Text("Keep CurveCrew open until it's done.").font(.footnote).foregroundStyle(.secondary)
                    }
                    .padding(30)
                case .failed(let text):
                    ContentUnavailableView("Couldn't add the video", systemImage: "video.slash", description: Text(text))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .appBackground()
            .navigationTitle(name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { close() } } }
        }
        .interactiveDismissDisabled()
        .task { await load() }
    }

    /// The only way out. Not `onDisappear`: that also runs when the player goes full screen.
    private func close() {
        saving?.cancel()
        player?.pause()
        player = nil
        RoadVideoImport.clearScratch()
        dismiss()
    }

    private func cutter(_ clip: PickedClip) -> some View {
        let plan = clip.plan(start...end)
        let fits = plan.fits(free: free)
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VideoPlayer(player: player)
                    .frame(height: 230)
                    .clipShape(.rect(cornerRadius: 12))
                Text("Keep only the part that shows the road. Move the video to a spot, then tap a button.")
                    .font(.subheadline).foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    cutButton("Start here", time: start, icon: "arrow.right.to.line") {
                        set(start: now, end: end)
                    }
                    .accessibilityIdentifier("roadVideoStart")
                    cutButton("End here", time: end, icon: "arrow.left.to.line") {
                        set(start: start, end: now)
                    }
                    .accessibilityIdentifier("roadVideoEnd")
                }
                HStack {
                    Text("Keeps \(RoadVideo.clock(end - start)) of \(RoadVideo.clock(clip.seconds))").font(.headline)
                    Spacer()
                    if end - start < clip.seconds { Button("Reset") { start = 0; end = clip.seconds; note = nil } }
                }
                Text((plan.keepsOriginal ? "Takes about " : "Saved at up to 1080p. Takes up to about ")
                     + ByteCountFormatter.string(fromByteCount: plan.bytes, countStyle: .file) + " on this phone.")
                    .font(.footnote).foregroundStyle(.secondary)
                if !fits {
                    Label("There isn't enough free space for this. Keep a shorter part, or free up some space.", systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(.orange)
                }
                if let note { Text(note).font(.footnote).foregroundStyle(.orange) }
                Button { save(clip) } label: {
                    Text("Save video").font(.headline).frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent).tint(Theme.accent).foregroundStyle(.black)
                .disabled(!fits)
                .accessibilityIdentifier("saveRoadVideo")
            }
            .padding()
        }
    }

    private func cutButton(_ title: String, time: Double, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Label(title, systemImage: icon).font(.subheadline.weight(.semibold))
                Text(RoadVideo.clock(time)).font(Theme.instrument(13)).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.bordered)
    }

    private var now: Double { player?.currentTime().seconds ?? 0 }

    private func set(start s: Double, end e: Double) {
        guard e - s >= 1 else { note = "The start has to be at least a second before the end."; return }
        start = s; end = e; note = nil
    }

    private func load() async {
        guard step == .loading else { return }
        RoadVideoImport.clearScratch()
        do {
            let url: URL
            switch source {
            case .photos(let item):
                guard let movie = try await item.loadTransferable(type: PickedMovie.self) else { throw PickedClip.Problem.notPlayable }
                url = movie.url
            case .file(let file): url = try await RoadVideoImport.adoptFromFiles(file)
            }
            let clip = try await PickedClip(url: url)
            // Closed while it was loading.
            guard !Task.isCancelled else { try? FileManager.default.removeItem(at: url); return }
            free = RoadVideoImport.freeBytes()
            start = 0; end = clip.seconds
            player = AVPlayer(url: url)
            step = .cutting(clip)
        } catch {
            step = .failed(RoadVideoImport.message(for: error))
        }
    }

    private func save(_ clip: PickedClip) {
        player?.pause()
        let range = start...end
        done = 0
        step = .saving(clip)
        UIApplication.shared.isIdleTimerDisabled = true      // the screen locking would stop it
        saving = Task {
            defer { UIApplication.shared.isIdleTimerDisabled = false }
            do {
                let out = try await RoadVideoImport.export(clip, range: range) { done = $0 }
                let saved = try await PickedClip(url: out)
                let picture = await RoadVideoImport.thumbnail(out, seconds: saved.seconds)
                try Task.checkCancellation()
                try RoadVideoStore.shared.add(out, key: key, name: name, seconds: saved.seconds, thumbnail: picture)
                print("SpeedWatch ROADVIDEO saved \(key) \(Int(saved.seconds)) s \(Int(saved.size.width))x\(Int(saved.size.height))"); fflush(stdout)
                close()
            } catch is CancellationError {
            } catch {
                print("SpeedWatch ROADVIDEO failed \(error)"); fflush(stdout)
                note = RoadVideoImport.message(for: error, saving: true)
                step = .cutting(clip)
            }
        }
    }
}

/// Plays your video full screen, with the system's own controls.
struct RoadVideoScreen: View {
    let video: RoadVideo
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(video.name).font(.headline).lineLimit(1)
                Spacer()
                Button(action: close) {
                    Image(systemName: "xmark.circle.fill").font(.title2).frame(width: 44, height: 44)
                }
                .accessibilityLabel("Close video")
                .accessibilityIdentifier("closeRoadVideo")
            }
            .foregroundStyle(.white)
            .padding(.leading)
            VideoPlayer(player: player).ignoresSafeArea(edges: .bottom)
        }
        .background(.black)
        .onAppear {
            guard player == nil, let url = RoadVideoStore.shared.url(video) else { return }
            player = AVPlayer(url: url)
            player?.play()
        }
    }

    private func close() {
        player?.pause()
        player = nil
        // Gives music back its volume. Does nothing while a voice alert is speaking.
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        dismiss()
    }
}

/// You › Road videos: every video, how much room they take, and a way to delete them.
struct RoadVideosScreen: View {
    @State private var store = RoadVideoStore.shared
    @State private var watching: RoadVideo?

    var body: some View {
        List {
            if store.videos.isEmpty {
                Text("No road videos yet. Open a road or route in Twisties and tap Add your own preview video.")
                    .foregroundStyle(.secondary)
            } else {
                Section {
                    ForEach(store.all) { v in
                        Button { watching = v } label: {
                            Label {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(v.name).font(.headline)
                                    Text(v.caption).font(.caption).foregroundStyle(.secondary)
                                }
                            } icon: { Image(systemName: "play.circle.fill").foregroundStyle(Theme.accent) }
                        }
                        .buttonStyle(.plain)
                    }
                    .onDelete { idx in idx.map { store.all[$0].key }.forEach(store.delete) }
                } footer: {
                    Text("\(ByteCountFormatter.string(fromByteCount: store.totalBytes, countStyle: .file)) in total. Swipe to delete. Videos stay on this phone and aren't in your iCloud backup, so keep the originals.")
                }
            }
        }
        .appBackground()
        .navigationTitle("Road videos")
        .fullScreenCover(item: $watching) { RoadVideoScreen(video: $0) }
    }
}
