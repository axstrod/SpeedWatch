import AuthenticationServices
import SwiftUI

/// Free car models from Sketchfab. Anyone can search; to download, people log in on Sketchfab's own
/// page with their own account, as Sketchfab's rules ask. Nothing goes through CurveCrew's servers.
/// https://sketchfab.com/developers/download-api/guidelines
enum Sketchfab {
    /// The public app ID Sketchfab gives when it registers CurveCrew. Not a secret. While it's empty
    /// the Garage keeps the button that opens Sketchfab's website.
    static let clientID = ""
    /// This page on our site hands the login back to the app, because Sketchfab only returns to https pages.
    static let returnPage = "https://curvecrew.com/sketchfab"
    static let returnScheme = "curvecrew-sketchfab"

    static var isOn: Bool { !clientID.isEmpty || isDemo || testPage != nil }
    /// Screen tests: a page on the Mac that answers like our return page does after a login.
    static var testPage: String? {
        #if DEBUG
        UserDefaults.standard.string(forKey: "SWSketchfabPage")
        #else
        nil
        #endif
    }
    /// Screen tests: real search, but no login, and the sample car instead of the download.
    static var isDemo: Bool {
        #if DEBUG
        UserDefaults.standard.string(forKey: "SWModelDemo") == "find"
        #else
        false
        #endif
    }

    enum Problem: Error, Equatable {
        case offline, busy, loggedOut, loginFailed, gone, tooBig, other
        var message: String {
            switch self {
            case .offline: "You're offline, or Sketchfab can't be reached. Check your connection and try again."
            case .busy: "Sketchfab is busy. Wait a minute and try again."
            case .loggedOut: "Your Sketchfab login ran out. Log in again to download."
            case .loginFailed: "The Sketchfab login didn't finish. Try again."
            case .gone: "This model can't be downloaded any more. Pick another one."
            case .tooBig: GLBFile.Problem.tooBig.message
            case .other: "Sketchfab sent something CurveCrew couldn't read. Try again later."
            }
        }
    }

    // MARK: Search

    struct Model: Decodable, Identifiable, Equatable {
        struct User: Decodable, Equatable { var username: String; var displayName: String? }
        struct Picture: Decodable, Equatable { var url: String; var width: Int }
        struct Pictures: Decodable, Equatable { var images: [Picture] }
        struct License: Decodable, Equatable { var label: String? }
        struct Archive: Decodable, Equatable { var size: Int?; var faceCount: Int? }
        struct Archives: Decodable, Equatable { var glb: Archive? }
        struct Tag: Decodable, Equatable { var name: String }
        var uid, name, viewerUrl: String
        var user: User
        var license: License?
        var thumbnails: Pictures?
        var archives: Archives?
        var tags: [Tag]?
        var isAgeRestricted: Bool?
        var id: String { uid }

        var author: String { user.displayName.flatMap { $0.isEmpty ? nil : $0 } ?? user.username }
        var page: URL? { URL(string: viewerUrl).flatMap { Sketchfab.isPage($0) ? $0 : nil } }
        var megabytes: Int { max(1, (archives?.glb?.size ?? 0) / 1_000_000) }
        /// The smallest picture that still looks sharp in the list.
        var picture: URL? {
            let all = (thumbnails?.images ?? []).sorted { $0.width < $1.width }
            guard let u = (all.first { $0.width >= 480 } ?? all.last).flatMap({ URL(string: $0.url) }), u.scheme == "https" else { return nil }
            return u
        }
        /// Fits the phone, free to use with credit, and not openly taken from a video game.
        var isUsable: Bool {
            guard let g = archives?.glb, let size = g.size, size > 0, size <= 120_000_000, (g.faceCount ?? 0) <= 1_500_000,
                  license?.label == "CC Attribution", isAgeRestricted != true, page != nil else { return false }
            let words = Set(([name] + (tags ?? []).map(\.name)).joined(separator: " ").lowercased()
                .split { !$0.isLetter && !$0.isNumber }.map(String.init))
            return words.isDisjoint(with: Self.games)
        }
        private static let games: Set<String> = ["nfs", "needforspeed", "forza", "forzahorizon", "gta", "gtav", "gta5", "gtasa", "granturismo",
                                                 "assettocorsa", "beamng", "csr2", "asphalt8", "asphalt9", "ripped", "gamerip"]
    }
    struct Page: Equatable { var models: [Model]; var next: String? }

    static func searchURL(_ words: String, cursor: String? = nil) -> URL {
        var c = URLComponents(string: "https://api.sketchfab.com/v3/search")!
        let w = words.trimmingCharacters(in: .whitespacesAndNewlines)
        c.queryItems = [.init(name: "type", value: "models"), .init(name: "downloadable", value: "true"),
                        .init(name: "categories", value: "cars-vehicles"), .init(name: "license", value: "by"),
                        .init(name: "max_face_count", value: "1500000"), .init(name: "count", value: "24"),
                        .init(name: "q", value: w.isEmpty ? "car" : w)] + (cursor.map { [.init(name: "cursor", value: $0)] } ?? [])
        return c.url!
    }
    static func page(from data: Data) throws -> Page {
        /// One odd model shouldn't empty the whole list.
        struct Maybe: Decodable { var model: Model?; init(from d: Decoder) throws { model = try? Model(from: d) } }
        struct Cursors: Decodable { var next: String? }
        struct Answer: Decodable { var results: [Maybe]; var cursors: Cursors? }
        guard let a = try? JSONDecoder().decode(Answer.self, from: data) else { throw Problem.other }
        return Page(models: a.results.compactMap(\.model).filter(\.isUsable), next: a.cursors?.next)
    }
    static func search(_ words: String, cursor: String? = nil) async throws -> Page {
        try page(from: await get(URLRequest(url: searchURL(words, cursor: cursor), timeoutInterval: 30)))
    }

    private static func get(_ r: URLRequest) async throws -> Data {
        let (data, answer): (Data, URLResponse)
        do { (data, answer) = try await URLSession.shared.data(for: r) }
        catch let e as URLError where e.code == .cancelled { throw CancellationError() }
        catch is CancellationError { throw CancellationError() }
        catch { throw Problem.offline }
        try check((answer as? HTTPURLResponse)?.statusCode ?? 0)
        return data
    }
    static func check(_ code: Int) throws {
        switch code {
        case 200..<300: return
        case 401: throw Problem.loggedOut
        case 400, 403, 404: throw Problem.gone
        case 429, 500...: throw Problem.busy
        default: throw Problem.other
        }
    }

    static func isPage(_ u: URL) -> Bool { u.scheme == "https" && ["sketchfab.com", "www.sketchfab.com"].contains(u.host() ?? "") }

    // MARK: Login

    struct Login: Codable, Equatable { var token: String; var ends: Date }
    private static let account = "sketchfab"
    /// The saved login, if it still has an hour left. Kept in this phone's Keychain.
    static var login: Login? {
        guard let d = Keychain.load(account), let l = try? JSONDecoder().decode(Login.self, from: d),
              l.ends.timeIntervalSinceNow > 3600 else { return nil }
        return l
    }
    static func keep(_ l: Login?) {
        guard let l, let d = try? JSONEncoder().encode(l) else { Keychain.delete(account); return }
        Keychain.save(d, account)
    }

    static func loginURL(state: String) -> URL {
        if let testPage, let u = URL(string: testPage + "#access_token=not-a-real-login&token_type=Bearer&expires_in=2592000&state=" + state) { return u }
        var c = URLComponents(string: "https://sketchfab.com/oauth2/authorize/")!
        c.queryItems = [.init(name: "response_type", value: "token"), .init(name: "client_id", value: clientID),
                        .init(name: "redirect_uri", value: returnPage), .init(name: "state", value: state),
                        .init(name: "approval_prompt", value: "auto")]
        return c.url!
    }
    /// Reads the login out of the address Sketchfab came back with. `state` proves it answers our own request.
    static func login(from url: URL, state: String, now: Date = Date()) throws -> Login {
        var c = URLComponents(); c.percentEncodedQuery = url.fragment(percentEncoded: true)
        let all = c.queryItems ?? []
        func v(_ k: String) -> String? { all.first { $0.name == k }?.value }
        guard url.scheme == returnScheme, v("state") == state, let t = v("access_token"), !t.isEmpty else { throw Problem.loginFailed }
        let lasts = v("expires_in").flatMap(Double.init) ?? 2_592_000   // they say one month
        return Login(token: t, ends: now.addingTimeInterval(min(max(lasts, 0), 31_536_000)))
    }

    // MARK: Download

    static func downloadRequest(_ uid: String, token: String) -> URLRequest {
        var r = URLRequest(url: URL(string: "https://api.sketchfab.com/v3/models")!.appending(path: uid).appending(path: "download"), timeoutInterval: 30)
        r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        r.cachePolicy = .reloadIgnoringLocalCacheData
        return r
    }
    /// The short-lived address of the .glb file.
    static func fileURL(from data: Data) throws -> URL {
        struct File: Decodable { var url: String; var size: Int? }
        struct Answer: Decodable { var glb: File? }
        guard let a = try? JSONDecoder().decode(Answer.self, from: data) else { throw Problem.other }
        guard let f = a.glb, let u = URL(string: f.url), u.scheme == "https" else { throw Problem.gone }
        if let s = f.size, s > 120_000_000 { throw Problem.tooBig }
        return u
    }
    /// Downloads a model to a temporary file. The login only goes to Sketchfab's own address, not to the file's.
    static func download(_ m: Model, token: String, progress: @escaping @MainActor (Double) -> Void) async throws -> URL {
        let from = try fileURL(from: await get(downloadRequest(m.uid, token: token)))
        let spot = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).glb")
        let (got, answer): (URL, URLResponse)
        do { (got, answer) = try await URLSession.shared.download(for: URLRequest(url: from), delegate: Watcher(progress)) }
        catch let e as URLError where e.code == .cancelled { throw CancellationError() }
        catch is CancellationError { throw CancellationError() }
        catch { throw Problem.offline }
        do {
            let code = (answer as? HTTPURLResponse)?.statusCode ?? 0
            guard (200..<300).contains(code) else { throw Problem.busy }
            try FileManager.default.moveItem(at: got, to: spot)
        } catch { try? FileManager.default.removeItem(at: got); throw error as? Problem ?? .other }
        return spot
    }

    private final class Watcher: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        private let tell: @MainActor (Double) -> Void
        private var watch: NSKeyValueObservation?
        init(_ t: @escaping @MainActor (Double) -> Void) { tell = t }
        func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
            let tell = tell
            watch = task.progress.observe(\.fractionCompleted) { p, _ in
                let f = p.fractionCompleted
                Task { @MainActor in tell(f) }
            }
        }
    }
}

/// Opens Sketchfab's login page in Apple's sign-in window, so CurveCrew never sees the password.
@MainActor
final class SketchfabLogin: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?

    /// The new login, or nil if the person closed the window.
    func start() async throws -> Sketchfab.Login? {
        let state = UUID().uuidString
        let back: URL? = try await withCheckedThrowingContinuation { done in
            let s = ASWebAuthenticationSession(url: Sketchfab.loginURL(state: state), callbackURLScheme: Sketchfab.returnScheme) { url, error in
                if let url { done.resume(returning: url) }
                else if (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin { done.resume(returning: nil) }
                else { done.resume(throwing: Sketchfab.Problem.loginFailed) }
            }
            s.presentationContextProvider = self
            session = s
            s.start()   // if it can't start, it calls back with an error
        }
        session = nil
        guard let back else { return nil }
        let l = try Sketchfab.login(from: back, state: state)
        Sketchfab.keep(l)
        return l
    }
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? ASPresentationAnchor()
    }
}

/// Search Sketchfab and put a car straight into the Garage.
struct CarModelFindScreen: View {
    @State private var words: String
    /// Gets the downloaded file and the model it came from.
    let onPick: (URL, Sketchfab.Model) -> Void

    @State private var models: [Sketchfab.Model] = []
    @State private var next: String?
    @State private var searched: String?
    @State private var searching = false
    @State private var searchProblem: String?
    @State private var chosen: Sketchfab.Model?
    @State private var getting: Sketchfab.Model?
    @State private var progress = 0.0
    @State private var work: Task<Void, Never>?
    @State private var problem: String?
    @State private var loggedIn = Sketchfab.login != nil
    @State private var loginWindow = SketchfabLogin()
    @Environment(\.dismiss) private var dismiss

    init(words: String, onPick: @escaping (URL, Sketchfab.Model) -> Void) {
        _words = State(initialValue: words); self.onPick = onPick
    }

    var body: some View {
        NavigationStack {
            List {
                if let searchProblem {
                    Section {
                        Text(searchProblem).foregroundStyle(.secondary)
                        Button("Try again") { Task { await search() } }
                    }
                } else if models.isEmpty, searched != nil, !searching, next == nil {
                    Section { Text("No free models for that. Try fewer words, like just the make and model.").foregroundStyle(.secondary) }
                }
                Section {
                    ForEach(models) { m in
                        Button { chosen = m } label: { row(m) }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("sketchfabModel")
                    }
                    if searching { HStack { Spacer(); ProgressView(); Spacer() } }
                    else if next != nil { Button("Show more") { Task { await more() } } }
                } footer: {
                    Text("Models are provided by Sketchfab and made by the people named here. CurveCrew shows ones that are free to use with credit (CC BY) and that fit your phone. Not affiliated with Sketchfab.")
                }
                if loggedIn {
                    Section {
                        Button("Log out of Sketchfab", role: .destructive) { Sketchfab.keep(nil); loggedIn = false }
                    } footer: { Text("This forgets the login on this phone. Cars you already added stay.") }
                }
            }
            .appBackground()
            .navigationTitle("Sketchfab cars")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $words, placement: .navigationBarDrawer(displayMode: .always), prompt: "Make and model")
            .onSubmit(of: .search) { Task { await search() } }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .task { if searched == nil { await search() } }
            .sheet(item: $chosen) { m in detail(m).presentationDetents([.large]) }
            .onDisappear { work?.cancel() }
        }
    }

    private func thumb(_ m: Sketchfab.Model) -> some View {
        AsyncImage(url: m.picture) { $0.resizable().aspectRatio(contentMode: .fill) } placeholder: { Color.gray.opacity(0.2) }
    }
    private func row(_ m: Sketchfab.Model) -> some View {
        HStack(spacing: 12) {
            thumb(m).frame(width: 112, height: 72).clipShape(RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 3) {
                Text(m.name).font(.subheadline.weight(.semibold)).lineLimit(2)
                Text("by \(m.author)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Text("CC BY, \(m.megabytes) MB").font(.caption2).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func detail(_ m: Sketchfab.Model) -> some View {
        NavigationStack {
            List {
                Section {
                    thumb(m).frame(height: 210).frame(maxWidth: .infinity).clipped().listRowInsets(EdgeInsets())
                    Text(m.name).font(.headline)
                    LabeledContent("Made by", value: m.author)
                    Link(destination: URL(string: "https://creativecommons.org/licenses/by/4.0/")!) { LabeledContent("License", value: "CC BY 4.0") }
                    if let page = m.page { Link(destination: page) { Label("See it on Sketchfab", systemImage: "arrow.up.right.square") } }
                }
                Section {
                    if getting == m {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(progress > 0 ? "Downloading \(m.megabytes) MB" : "Getting it ready")
                            ProgressView(value: progress)
                            Button("Stop", role: .destructive) { work?.cancel() }.buttonStyle(.borderless)
                        }
                    } else {
                        Button { work = Task { await get(m) } } label: {
                            Label(loggedIn || Sketchfab.isDemo ? "Add to my Garage" : "Log in to Sketchfab and add", systemImage: "square.and.arrow.down")
                        }
                        .disabled(getting != nil)
                        .accessibilityIdentifier("sketchfabAdd")
                    }
                } footer: {
                    Text(loggedIn || Sketchfab.isDemo
                         ? "The file stays on this phone. The creator's name shows on pictures you take of the car."
                         : "You log in on Sketchfab's own page, with a free account. CurveCrew doesn't see your password. It keeps the login on this phone, and you'll log in again after about a month.")
                }
            }
            .appBackground()
            .navigationTitle("3D model")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Back") { work?.cancel(); chosen = nil } } }
            .alert("That didn't work", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(problem ?? "") }
            .interactiveDismissDisabled(getting != nil)
        }
    }

    // MARK: Actions

    private func search() async {
        let w = words
        searched = w; searching = true; searchProblem = nil; models = []; next = nil
        do {
            let p = try await Sketchfab.search(w)
            guard searched == w else { return }
            models = p.models; next = p.next
        } catch is CancellationError {
            if searched == w { searched = nil }
        } catch { if searched == w { searchProblem = Self.text(error) } }
        if searched == w || searched == nil { searching = false }
    }
    private func more() async {
        guard let w = searched, let c = next, !searching else { return }
        searching = true
        defer { if searched == w { searching = false } }
        do {
            let p = try await Sketchfab.search(w, cursor: c)
            guard searched == w else { return }
            let have = Set(models.map(\.uid))
            models += p.models.filter { !have.contains($0.uid) }; next = p.next
        } catch { if searched == w, !(error is CancellationError) { searchProblem = Self.text(error) } }
    }

    private func get(_ m: Sketchfab.Model) async {
        getting = m; progress = 0
        defer { getting = nil }
        do {
            let file: URL
            #if DEBUG
            if Sketchfab.isDemo {
                file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).glb")
                try FileManager.default.copyItem(at: Bundle.main.url(forResource: "car3d.sample", withExtension: "glb")!, to: file)
                finish(file, m); return
            }
            #endif
            var login = Sketchfab.login
            if login == nil { login = try await loginWindow.start(); loggedIn = login != nil }
            guard let login else { return }   // closed the login window
            file = try await Sketchfab.download(m, token: login.token) { progress = $0 }
            if Task.isCancelled { try? FileManager.default.removeItem(at: file); return }
            finish(file, m)
        } catch is CancellationError {
        } catch {
            if error as? Sketchfab.Problem == .loggedOut { Sketchfab.keep(nil); loggedIn = false }
            problem = Self.text(error)
        }
    }
    private func finish(_ file: URL, _ m: Sketchfab.Model) { chosen = nil; onPick(file, m); dismiss() }
    private static func text(_ e: Error) -> String { (e as? Sketchfab.Problem ?? .other).message }
}
