import AVFoundation
import CoreGraphics
import SwiftUI
import UIKit

/// Shareable run media for Instagram and TikTok: a 9:16 story card and an
/// 8-second video of the route drawing itself, corner dots coloured by
/// smoothness. Both show top speed and run time with a short disclaimer
/// (John, 2026-12-16): they're a record, not a target.
enum ShareMedia {
    static func time(_ t: TimeInterval) -> String {
        let m = Int(t) / 60, s = Int(t) % 60
        return m >= 60 ? String(format: "%d:%02d:%02d", m / 60, m % 60, s) : String(format: "%d:%02d", m, s)
    }

    static let disclaimer = "Top speed and time aren't a target. It's not a race: take your time and drive within your limits and the road conditions."

    /// Route shape fitted into a box (north up, aspect kept), as points.
    static func fit(_ path: [[Double]], into box: CGRect) -> [CGPoint] {
        let pts = path.filter { $0.count >= 2 }
        guard pts.count > 1 else { return [] }
        let xs = pts.map { Mercator.x($0[1]) }, ys = pts.map { Mercator.y($0[0]) }
        let minX = xs.min()!, maxX = xs.max()!, minY = ys.min()!, maxY = ys.max()!
        let w = max(maxX - minX, 1e-9), h = max(maxY - minY, 1e-9)
        let s = min(Double(box.width) / w, Double(box.height) / h)
        let ox = Double(box.midX) - (minX + w / 2) * s, oy = Double(box.midY) - (minY + h / 2) * s
        return zip(xs, ys).map { CGPoint(x: $0 * s + ox, y: $1 * s + oy) }
    }

    /// Where a corner sits on the fitted shape.
    static func place(lat: Double, lng: Double, path: [[Double]], into box: CGRect) -> CGPoint? {
        let pts = path.filter { $0.count >= 2 }
        guard pts.count > 1 else { return nil }
        // Corners lie on the route, so adding one doesn't change the fit.
        return fit(pts + [[lat, lng]], into: box).last
    }

    static func headline(_ r: RunRecord) -> (value: String, label: String) {
        if let s = r.smoothness { return ("\(s)", "SMOOTHNESS") }
        return ("\(r.cleanRunScore)", "CLEAN RUN")
    }

    static func uiColor(_ s: Int) -> UIColor {
        s >= 80 ? .systemGreen : s >= 60 ? .systemYellow : s >= 40 ? .systemOrange : .systemRed
    }
}

/// The 9:16 story card (rendered at 3x for 1080 x 1920).
struct StoryCard: View {
    let record: RunRecord
    static let size = CGSize(width: 360, height: 640)

    var body: some View {
        let head = ShareMedia.headline(record)
        let accent = Color(uiColor: UIColor(Appearance.shared.accent))
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(record.routeName.uppercased())
                    .font(.system(size: 30, weight: .heavy).width(.condensed))
                    .lineLimit(2).minimumScaleFactor(0.6)
                Text(record.start.formatted(.dateTime.weekday(.wide).month().day()))
                    .font(.system(size: 14, weight: .medium)).foregroundStyle(.white.opacity(0.6))
            }
            Canvas { ctx, size in
                let box = CGRect(origin: .zero, size: size).insetBy(dx: 12, dy: 12)
                let pts = ShareMedia.fit(record.path, into: box)
                var line = Path()
                if let f = pts.first { line.move(to: f); pts.dropFirst().forEach { line.addLine(to: $0) } }
                ctx.stroke(line, with: .color(accent.opacity(0.35)), style: StrokeStyle(lineWidth: 14, lineCap: .round, lineJoin: .round))
                ctx.stroke(line, with: .color(accent), style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                for c in record.cornerScores ?? [] {
                    if let p = ShareMedia.place(lat: c.lat, lng: c.lng, path: record.path, into: box) {
                        ctx.fill(Path(ellipseIn: CGRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10)),
                                 with: .color(Color(uiColor: ShareMedia.uiColor(c.score))))
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack(alignment: .lastTextBaseline) {
                Text(head.value).font(.system(size: 96, weight: .bold, design: .monospaced)).foregroundStyle(accent)
                Text(head.label).font(.system(size: 15, weight: .bold).width(.condensed)).tracking(2)
                    .foregroundStyle(.white.opacity(0.7))
            }
            Grid(alignment: .leading, horizontalSpacing: 22, verticalSpacing: 10) {
                GridRow {
                    stat(String(format: "%.1f", record.miles), "MILES")
                    stat(ShareMedia.time(record.duration), "TIME")
                    stat(String(format: "%.0f", record.maxMph), "TOP MPH")
                }
                GridRow {
                    stat("\(record.corners)", "CORNERS")
                    stat("\(record.cleanRunScore)", "CLEAN RUN")
                    stat(String(format: "%.0f", record.avgMph), "AVG MPH")
                }
            }
            Text(ShareMedia.disclaimer)
                .font(.system(size: 10)).foregroundStyle(.white.opacity(0.55))
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Text("SPEEDWATCH").font(.system(size: 13, weight: .heavy)).tracking(3)
                Spacer()
                Text("Smooth beats fast").font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.6))
            }
        }
        .padding(26)
        .frame(width: Self.size.width, height: Self.size.height)
        .foregroundStyle(.white)
        .background(LinearGradient(colors: [Color(white: 0.11), .black], startPoint: .top, endPoint: .bottom))
    }

    private func stat(_ v: String, _ l: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(v).font(.system(size: 24, weight: .bold, design: .monospaced))
            Text(l).font(.system(size: 10, weight: .bold).width(.condensed)).tracking(1.2).foregroundStyle(.white.opacity(0.55))
        }
    }
}

/// Renders the route-drawing video with AVAssetWriter (H.264, 1080 x 1920, 30 fps).
enum RunVideoMaker {
    static let width = 1080, height = 1920, fps: Int32 = 30
    static let drawSeconds = 6.0, holdSeconds = 2.0

    @MainActor
    static func make(_ r: RunRecord) async throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("SpeedWatch-\(r.id.uuidString.prefix(8)).mp4")
        try? FileManager.default.removeItem(at: url)
        let accent = UIColor(Appearance.shared.accent)
        return try await Task.detached(priority: .userInitiated) {
            try render(r, accent: accent, to: url)
            return url
        }.value
    }

    /// Frames are drawn straight into pixel buffers with Core Graphics.
    static func render(_ r: RunRecord, accent: UIColor, to url: URL) throws {
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 6_000_000],
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
        ])
        guard writer.canAdd(input) else { throw CocoaError(.fileWriteUnknown) }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)

        let W = CGFloat(width), H = CGFloat(height)
        let box = CGRect(x: 90, y: 330, width: W - 180, height: H - 900)
        let pts = ShareMedia.fit(r.path, into: box)
        let corners: [(CGPoint, Int, Double)] = (r.cornerScores ?? []).compactMap { c in
            ShareMedia.place(lat: c.lat, lng: c.lng, path: r.path, into: box).map { p in
                // When the line reaches this corner: nearest point index / count.
                let k = pts.indices.min(by: { hypot(pts[$0].x - p.x, pts[$0].y - p.y) < hypot(pts[$1].x - p.x, pts[$1].y - p.y) }) ?? 0
                return (p, c.score, Double(k) / Double(max(1, pts.count - 1)))
            }
        }
        let head = ShareMedia.headline(r)
        let total = Int((drawSeconds + holdSeconds) * Double(fps))
        for f in 0..<total {
            while !input.isReadyForMoreMediaData { Thread.sleep(forTimeInterval: 0.005) }
            guard let pool = adaptor.pixelBufferPool else { throw CocoaError(.fileWriteUnknown) }
            var pbOut: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pbOut)
            guard let pb = pbOut else { throw CocoaError(.fileWriteUnknown) }
            CVPixelBufferLockBaseAddress(pb, [])
            let ctx = CGContext(data: CVPixelBufferGetBaseAddress(pb), width: width, height: height, bitsPerComponent: 8,
                                bytesPerRow: CVPixelBufferGetBytesPerRow(pb), space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
            if let ctx {
                // UIKit coordinates: origin top left.
                ctx.translateBy(x: 0, y: H); ctx.scaleBy(x: 1, y: -1)
                UIGraphicsPushContext(ctx)
                let t = min(1, Double(f) / (drawSeconds * Double(fps)))
                let eased = t < 0.5 ? 2 * t * t : 1 - pow(-2 * t + 2, 2) / 2
                drawFrame(ctx, W: W, H: H, r: r, pts: pts, corners: corners, progress: eased, head: head, accent: accent)
                UIGraphicsPopContext()
            }
            CVPixelBufferUnlockBaseAddress(pb, [])
            adaptor.append(pb, withPresentationTime: CMTime(value: CMTimeValue(f), timescale: fps))
        }
        input.markAsFinished()
        let done = DispatchSemaphore(value: 0)
        writer.finishWriting { done.signal() }
        done.wait()
        if writer.status != .completed { throw writer.error ?? CocoaError(.fileWriteUnknown) }
    }

    private static func drawFrame(_ ctx: CGContext, W: CGFloat, H: CGFloat, r: RunRecord, pts: [CGPoint],
                                  corners: [(CGPoint, Int, Double)], progress: Double,
                                  head: (value: String, label: String), accent: UIColor) {
        // Background.
        let colors = [UIColor(white: 0.12, alpha: 1).cgColor, UIColor.black.cgColor] as CFArray
        if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
            ctx.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: H), options: [])
        }
        // Title.
        text(r.routeName.uppercased(), at: CGPoint(x: 80, y: 110), size: 84, weight: .heavy, color: .white, width: W - 160)
        text(r.start.formatted(.dateTime.weekday(.wide).month().day()), at: CGPoint(x: 80, y: 220), size: 40,
             weight: .medium, color: UIColor(white: 1, alpha: 0.6), width: W - 160)
        // Route so far.
        if pts.count > 1 {
            let n = max(1, Int(Double(pts.count - 1) * progress))
            ctx.setLineCap(.round); ctx.setLineJoin(.round)
            ctx.setStrokeColor(UIColor(white: 1, alpha: 0.12).cgColor); ctx.setLineWidth(10)
            ctx.addLines(between: pts); ctx.strokePath()
            ctx.setStrokeColor(accent.withAlphaComponent(0.35).cgColor); ctx.setLineWidth(34)
            ctx.addLines(between: Array(pts[0...n])); ctx.strokePath()
            ctx.setStrokeColor(accent.cgColor); ctx.setLineWidth(13)
            ctx.addLines(between: Array(pts[0...n])); ctx.strokePath()
            for c in corners where c.2 <= progress {
                ctx.setFillColor(ShareMedia.uiColor(c.1).cgColor)
                ctx.fillEllipse(in: CGRect(x: c.0.x - 14, y: c.0.y - 14, width: 28, height: 28))
            }
            let tip = pts[n]
            ctx.setFillColor(UIColor.white.cgColor)
            ctx.fillEllipse(in: CGRect(x: tip.x - 20, y: tip.y - 20, width: 40, height: 40))
        }
        // Score counts up with the line.
        let value: String
        if let v = Int(head.value) { value = "\(Int((Double(v) * progress).rounded()))" } else { value = head.value }
        text(value, at: CGPoint(x: 80, y: H - 640), size: 240, weight: .bold, color: accent, width: W - 160, mono: true)
        text(head.label, at: CGPoint(x: 90, y: H - 385), size: 44, weight: .bold, color: UIColor(white: 1, alpha: 0.7), width: W - 160)
        let stats = String(format: "%.1f MI  ·  %@  ·  TOP %.0f MPH", r.miles, ShareMedia.time(r.duration), r.maxMph)
        text(stats, at: CGPoint(x: 90, y: H - 320), size: 40, weight: .semibold, color: .white, width: W - 160)
        let stats2 = String(format: "%d CORNERS  ·  CLEAN RUN %d", r.corners, r.cleanRunScore)
        text(stats2, at: CGPoint(x: 90, y: H - 265), size: 40, weight: .semibold, color: .white, width: W - 160)
        paragraph(ShareMedia.disclaimer, in: CGRect(x: 90, y: H - 200, width: W - 180, height: 90), size: 28,
                  color: UIColor(white: 1, alpha: 0.6))
        text("SPEEDWATCH", at: CGPoint(x: 90, y: H - 95), size: 36, weight: .heavy,
             color: UIColor(white: 1, alpha: 0.6), width: W - 160)
    }

    private static func paragraph(_ s: String, in rect: CGRect, size: CGFloat, color: UIColor) {
        let style = NSMutableParagraphStyle(); style.lineBreakMode = .byWordWrapping
        (s as NSString).draw(in: rect, withAttributes: [.font: UIFont.systemFont(ofSize: size, weight: .regular),
                                                        .foregroundColor: color, .paragraphStyle: style])
    }

    private static func text(_ s: String, at p: CGPoint, size: CGFloat, weight: UIFont.Weight, color: UIColor,
                             width: CGFloat, mono: Bool = false) {
        let font = mono ? UIFont.monospacedDigitSystemFont(ofSize: size, weight: weight) : UIFont.systemFont(ofSize: size, weight: weight)
        let style = NSMutableParagraphStyle(); style.lineBreakMode = .byTruncatingTail
        (s as NSString).draw(in: CGRect(x: p.x, y: p.y, width: width, height: size * 1.3),
                             withAttributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
    }
}

/// Share buttons on the run summary: story card, video and the classic card.
struct ShareRunButtons: View {
    let record: RunRecord
    @State private var videoURL: URL?
    @State private var making = false
    @State private var failed = false

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                if let story = storyImage {
                    ShareLink(item: Image(uiImage: story), preview: SharePreview("\(record.routeName) story", image: Image(uiImage: story))) {
                        Label("Story card", systemImage: "rectangle.portrait")
                            .font(.headline).frame(maxWidth: .infinity, minHeight: 52)
                    }
                    .buttonStyle(.borderedProminent).tint(Theme.accent).foregroundStyle(.black)
                    .accessibilityIdentifier("shareStory")
                }
                if let videoURL {
                    ShareLink(item: videoURL) {
                        Label("Share video", systemImage: "play.rectangle")
                            .font(.headline).frame(maxWidth: .infinity, minHeight: 52)
                    }
                    .buttonStyle(.borderedProminent).tint(Theme.accent).foregroundStyle(.black)
                } else {
                    Button {
                        making = true; failed = false
                        Task {
                            do { videoURL = try await RunVideoMaker.make(record) } catch { failed = true }
                            making = false
                        }
                    } label: {
                        Group {
                            if making { ProgressView() } else { Label("Make video", systemImage: "film") }
                        }
                        .font(.headline).frame(maxWidth: .infinity, minHeight: 52)
                    }
                    .buttonStyle(.bordered)
                    .disabled(making || record.path.count < 2)
                    .accessibilityIdentifier("makeVideo")
                }
            }
            if let card = cardImage {
                ShareLink(item: Image(uiImage: card), preview: SharePreview(record.routeName, image: Image(uiImage: card))) {
                    Label("Share stats card", systemImage: "square.and.arrow.up").font(.subheadline)
                }
            }
            if failed { Text("Couldn't make the video. Try again.").font(.footnote).foregroundStyle(.red) }
        }
    }

    @MainActor private var storyImage: UIImage? {
        let r = ImageRenderer(content: StoryCard(record: record).environment(\.colorScheme, .dark))
        r.scale = 3
        return r.uiImage
    }

    @MainActor private var cardImage: UIImage? {
        ImageRenderer(content: RunCard(record: record).frame(width: 360).environment(\.colorScheme, .dark)).uiImage
    }
}

extension RunRecord {
    /// A made-up run for screenshots and previews (a twisty climb shape).
    static var demo: RunRecord {
        let path: [[Double]] = (0..<240).map { i in
            let t = Double(i) / 239
            return [37.200 - 0.045 * t + 0.004 * sin(t * 19), -121.875 + 0.03 * t + 0.006 * sin(t * 11), Double(i) * 4]
        }
        var r = RunRecord(routeName: "Hicks Road", templateID: "t-hicks", start: Date().addingTimeInterval(-1100),
                          end: Date(), miles: 6.4, maxMph: 38, corners: 38, camerasPassed: 0, missedTurns: 0,
                          overLimitAlerts: 0, signalLosses: 0, cleanRunScore: 100, path: path)
        r.smoothness = 87
        r.cornerScores = stride(from: 10, to: 230, by: 22).enumerated().map { k, i in
            CornerScore(index: k + 1, along: Double(i) * 40, label: "corner", lat: path[i][0], lng: path[i][1],
                        score: [92, 88, 74, 95, 61, 83, 90, 79, 97, 85][k % 10])
        }
        return r
    }
}
