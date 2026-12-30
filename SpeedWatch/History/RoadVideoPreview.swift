#if DEBUG
import SwiftUI
import WebKit

/// A try-out, not in the released app: a YouTube video of a road with the map
/// under it, the car keeping up with the video. YouTube's rules: its own
/// player, nothing drawn over it, never saved, never behind Premium.
struct RoadVideoPreview: View {
    static let video = (id: "-idtiK6tmvQ", by: "AKTheTraveler", seconds: 5636.0)
    @State private var player: FlyoverPlayer
    @State private var status = "Loading the video"

    init() {
        let road = RoadStore(cacheName: nil).roads.first { $0.id == "rd-130" }?.geometry?.points ?? []
        let p = FlyoverPlayer(path: FlyoverPath(points: road), destinationName: "Mount Hamilton")
        p.speed = p.path.total / Self.video.seconds / FlyoverPlayer.baseMps
        _player = State(initialValue: p)
    }

    var body: some View {
        VStack(spacing: 0) {
            YouTubePlayer(id: Self.video.id, start: 900) { time, playing in follow(time, playing) }
                .aspectRatio(16 / 9, contentMode: .fit)
            FlyoverMap(player: player, line: player.path.coordinates)
            VStack(alignment: .leading, spacing: 4) {
                Text("Mount Hamilton Road").font(.headline)
                Text("Video by \(Self.video.by) on YouTube. It shows the road, not your drive.").font(.subheadline).foregroundStyle(.secondary)
                Text(status).font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding()
        }
        .toolbar(.hidden, for: .navigationBar, .tabBar)
        .onDisappear { player.pause() }
    }

    /// The video leads. The car drives on by itself and is only moved when it is off by more than 200 feet.
    /// The match is a guess here: even speed from the video's start to its end.
    private func follow(_ time: Double, _ playing: Bool) {
        let f = time / Self.video.seconds
        if abs(f * player.path.total - player.along) > 60 { player.seek(toFraction: f) }
        if playing != player.isPlaying { player.toggle() }
        status = "Preview: the car's place is estimated. Video at \(Int(time) / 60):" + String(format: "%02d", Int(time) % 60)
    }
}

private struct YouTubePlayer: UIViewRepresentable {
    let id: String
    let start: Int
    let onTime: (Double, Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onTime) }

    func makeUIView(context: Context) -> WKWebView {
        let c = WKWebViewConfiguration()
        c.allowsInlineMediaPlayback = true
        c.mediaTypesRequiringUserActionForPlayback = []
        c.userContentController.add(context.coordinator, name: "yt")
        let v = WKWebView(frame: .zero, configuration: c)
        v.isOpaque = false; v.backgroundColor = .black; v.scrollView.isScrollEnabled = false
        // YouTube wants the app to say who it is: its bundle ID as the page's address.
        let home = "https://com.axstrod.curvecrew"
        v.loadHTMLString("""
        <!DOCTYPE html><meta name="viewport" content="width=device-width,initial-scale=1"><style>html,body,#p{margin:0;width:100%;height:100%;background:#000}</style>
        <div id="p"></div><script src="https://www.youtube.com/iframe_api"></script><script>
        const say=m=>webkit.messageHandlers.yt.postMessage(m);
        function onYouTubeIframeAPIReady(){const p=new YT.Player('p',{videoId:'\(id)',playerVars:{playsinline:1,mute:1,start:\(start),origin:'\(home)'},
        events:{onReady:()=>{say({ready:1});p.playVideo();setInterval(()=>say({t:p.getCurrentTime(),on:p.getPlayerState()==1}),500)},onError:e=>say({error:e.data})}})}
        </script>
        """, baseURL: URL(string: home))
        return v
    }

    func updateUIView(_ v: WKWebView, context: Context) { context.coordinator.onTime = onTime }

    static func dismantleUIView(_ v: WKWebView, coordinator: Coordinator) {
        v.configuration.userContentController.removeAllScriptMessageHandlers()
    }

    final class Coordinator: NSObject, WKScriptMessageHandler {
        var onTime: (Double, Bool) -> Void
        private var said = false
        init(_ f: @escaping (Double, Bool) -> Void) { onTime = f }
        func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
            guard let b = m.body as? [String: Any] else { return }
            if let t = b["t"] as? Double {
                let on = b["on"] as? Bool ?? false
                if on, !said { said = true; print("SpeedWatch ROADVIDEO playing"); fflush(stdout) }
                onTime(t, on)
            } else { print("SpeedWatch ROADVIDEO \(b)"); fflush(stdout) }
        }
    }
}
#endif
