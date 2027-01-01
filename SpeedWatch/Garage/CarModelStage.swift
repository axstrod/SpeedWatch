import SwiftUI
import WebKit

/// Drives the 3D car view. The drawing runs in a web view, so a bad or huge file can only close
/// that view, not the app. The view has no network: it can read the app's own files and one model.
@MainActor @Observable
final class CarModelStage: NSObject {
    enum Phase: Equatable { case starting, loading, ready, failed(String) }
    struct Report {
        var info: CarModels.Info
        var matrix: [Double]
        var paintColor: String?
    }

    private(set) var phase: Phase = .starting
    /// The part of the car the person tapped last, to paint it.
    var tapped: (index: Int, color: String)?
    @ObservationIgnored private(set) var web: WKWebView?
    @ObservationIgnored private let files = StageFiles()
    @ObservationIgnored private var started: [CheckedContinuation<Bool, Never>] = []
    @ObservationIgnored private var isUp = false
    /// Goes up when the web view is replaced, so SwiftUI shows the new one.
    private(set) var generation = 0
    /// Goes up when the view closed by itself (often just iOS taking memory back in the background)
    /// and the car should be opened again.
    private(set) var reopen = 0
    @ObservationIgnored private var crashes: [Date] = []
    @ObservationIgnored private var showing = false

    func makeWeb() -> WKWebView {
        if let web { return web }
        let c = WKWebViewConfiguration()
        c.websiteDataStore = .nonPersistent()
        c.setURLSchemeHandler(files, forURLScheme: StageFiles.scheme)
        c.userContentController.add(Relay(self), name: "car3d")
        let v = WKWebView(frame: .zero, configuration: c)
        v.navigationDelegate = self
        v.isOpaque = false
        v.backgroundColor = .black
        v.scrollView.isScrollEnabled = false
        v.scrollView.contentInsetAdjustmentBehavior = .never
        v.isAccessibilityElement = true
        v.accessibilityLabel = "3D view of your car. Drag to look around it."
        v.accessibilityIdentifier = "carModelView"
        web = v
        isUp = false
        v.load(URLRequest(url: StageFiles.url("car3d.html")))
        return v
    }

    /// Frees the memory when the screen closes.
    func close() {
        web?.stopLoading()
        web?.configuration.userContentController.removeAllScriptMessageHandlers()
        web?.removeFromSuperview()
        web = nil; isUp = false; files.model = nil
        wake(false)
    }

    private func wake(_ ok: Bool) { let all = started; started = []; all.forEach { $0.resume(returning: ok) } }
    private func waitUntilUp() async -> Bool {
        if isUp { return true }
        _ = makeWeb()
        let giveUp = Task { try? await Task.sleep(for: .seconds(60)); if !Task.isCancelled { wake(false) } }
        defer { giveUp.cancel() }
        return await withCheckedContinuation { started.append($0) }
    }

    /// Shows a model file. Returns what the view learned about it, or nil with `phase` saying why.
    /// If the view closes while it opens the file, it tries once more before blaming the file.
    func show(_ file: URL, place: String, adjust: CarModels.Adjust?) async -> Report? {
        showing = true
        defer { showing = false }
        let before = generation
        if let r = await attempt(file, place: place, adjust: adjust) { return r }
        try? await Task.sleep(for: .milliseconds(400))   // the news that the view closed can come a moment later
        guard generation != before, !Task.isCancelled else { return nil }
        return await attempt(file, place: place, adjust: adjust)
    }

    private func attempt(_ file: URL, place: String, adjust: CarModels.Adjust?) async -> Report? {
        phase = .loading; tapped = nil
        guard await waitUntilUp() else { fail(nil); return nil }
        files.model = file
        var options: [String: Any] = [:]
        if let a = adjust { options["adjust"] = ["up": a.up, "turns": a.turns, "flip": a.flip, "length": a.length] }
        _ = await call("return await car3d.place(p)", ["p": place])
        let r = await call("return await car3d.load(u, o)", ["u": "model?" + UUID().uuidString, "o": options]) as? [String: Any]
        guard let r, r["ok"] as? Bool == true, let report = Self.report(r) else { fail(r); return nil }
        phase = .ready
        return report
    }

    private func fail(_ r: [String: Any]?) {
        if case .failed = phase { return }
        let text = switch r?["code"] as? String {
        case "heavy": "That model has too much detail for a phone. Pick a simpler one."
        case "empty": "There's no 3D shape in that file."
        default: "CurveCrew couldn't open that model. Try another .glb file."
        }
        phase = .failed(text)
    }

    func setPlace(_ p: String) async { _ = await call("return await car3d.place(p)", ["p": p]) }
    func paint(_ index: Int, _ hex: String) { Task { _ = await call("car3d.paint(i, h)", ["i": index, "h": hex]) } }
    func adjust(_ a: CarModels.Adjust) async -> Report? {
        let r = await call("return car3d.adjust(a)", ["a": ["up": a.up, "turns": a.turns, "flip": a.flip, "length": a.length]])
        return (r as? [String: Any]).flatMap(Self.report)
    }
    /// The view as a picture, 2048 by 1536.
    func photo() async -> UIImage? {
        for _ in 0..<40 {   // wait for the shadows
            guard await call("return car3d.busy()") as? Bool == true else { break }
            try? await Task.sleep(for: .milliseconds(250))
        }
        guard let s = await call("return car3d.photo()") as? String, let comma = s.firstIndex(of: ","),
              let d = Data(base64Encoded: String(s[s.index(after: comma)...])) else { return nil }
        return UIImage(data: d)
    }
    var isBusy: Bool { get async { await call("return car3d.busy()") as? Bool ?? false } }

    private func call(_ js: String, _ arguments: [String: Any] = [:]) async -> Any? {
        guard let web else { return nil }
        return try? await web.callAsyncJavaScript(js, arguments: arguments, in: nil, contentWorld: .page)
    }

    static func report(_ r: [String: Any]) -> Report? {
        func n(_ k: String) -> Double? { (r[k] as? NSNumber)?.doubleValue }
        guard let l = n("length"), let w = n("width"), let h = n("height"), let t = n("triangles"),
              [l, w, h, t].allSatisfy(\.isFinite), let m = (r["matrix"] as? [NSNumber])?.map(\.doubleValue), m.count == 16 else { return nil }
        var adjust: CarModels.Adjust?
        if let a = r["adjust"] as? [String: Any] {
            adjust = .init(up: (a["up"] as? NSNumber)?.intValue ?? 1, turns: (a["turns"] as? NSNumber)?.intValue ?? 0,
                           flip: a["flip"] as? Bool ?? false, length: (a["length"] as? NSNumber)?.doubleValue ?? l)
        }
        let info = CarModels.Info(length: l, width: w, height: h, triangles: Int(t),
                                  title: r["title"] as? String, author: r["author"] as? String,
                                  license: r["license"] as? String, source: r["source"] as? String,
                                  paint: (r["paint"] as? NSNumber)?.intValue, place: nil, adjust: adjust)
        return Report(info: info, matrix: m, paintColor: r["paintColor"] as? String)
    }

    fileprivate func got(_ body: Any) {
        guard let m = body as? [String: Any] else { return }
        switch m["type"] as? String {
        case "start": isUp = true; wake(true)
        case "part": if let i = (m["index"] as? NSNumber)?.intValue, let c = m["color"] as? String { tapped = (i, c) }
        case "lost": crashed()
        default: break
        }
    }

    /// The view ran out of memory. Start a fresh one, without the file that did it.
    fileprivate func crashed() {
        guard web != nil else { return }
        close()
        generation += 1
        crashes = crashes.filter { $0.timeIntervalSinceNow > -60 } + [Date()]
        if crashes.count > 1 {
            phase = .failed("That model needs more memory than this phone has. Pick a simpler one, or the version with 1K textures.")
        } else if !showing {
            phase = .starting; reopen += 1
        } else {
            phase = .loading
        }
    }

    /// Breaks the loop between the web view and this object.
    private final class Relay: NSObject, WKScriptMessageHandler {
        weak var stage: CarModelStage?
        init(_ s: CarModelStage) { stage = s }
        func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) { stage?.got(message.body) }
    }
}

extension CarModelStage: WKNavigationDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        action.request.url?.scheme == StageFiles.scheme ? .allow : .cancel
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { crashed() }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { wake(false) }
}

/// Hands the 3D view its own files from the app, plus the one model being shown. Nothing else.
final class StageFiles: NSObject, WKURLSchemeHandler {
    static let scheme = "curvecrew3d"
    static func url(_ name: String) -> URL { URL(string: "\(scheme)://app/\(name)")! }
    var model: URL?
    private var live: Set<ObjectIdentifier> = []

    /// The file behind an address, or nil if the view may not read it.
    func file(for url: URL) -> URL? {
        guard url.host() == "app" else { return nil }
        let name = url.lastPathComponent
        if name == "model" { return model }
        guard name.hasPrefix("car3d."), !name.contains("..") else { return nil }
        return Bundle.main.url(forResource: name, withExtension: nil)
    }
    static func type(_ name: String) -> String {
        switch (name as NSString).pathExtension {
        case "html": "text/html"; case "js": "text/javascript"; case "json": "application/json"
        case "jpg": "image/jpeg"; default: "model/gltf-binary"
        }
    }

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        guard let url = task.request.url, let f = file(for: url) else { task.didFailWithError(URLError(.fileDoesNotExist)); return }
        let id = ObjectIdentifier(task)
        live.insert(id)
        Task { @MainActor in
            let data = await Task.detached { try? Data(contentsOf: f, options: .mappedIfSafe) }.value
            guard live.remove(id) != nil else { return }
            guard let data, let r = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: [
                "Content-Type": Self.type(f.lastPathComponent), "Content-Length": "\(data.count)", "Cache-Control": "no-store",
            ]) else { task.didFailWithError(URLError(.cannotOpenFile)); return }
            task.didReceive(r); task.didReceive(data); task.didFinish()
        }
    }
    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) { live.remove(ObjectIdentifier(task)) }
}

struct CarModelView: UIViewRepresentable {
    let stage: CarModelStage
    func makeUIView(context: Context) -> WKWebView { stage.makeWeb() }
    func updateUIView(_ view: WKWebView, context: Context) {}
}
