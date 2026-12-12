import Charts
import MapKit
import SwiftUI

/// One trail's full profile: access, measurements, both ratings with their
/// reasons, elevation profile, connections, features and the riders' thread.
struct BikeTrailDetail: View {
    let trail: BikeTrail
    let store: BikeStore

    var body: some View {
        ScrollViewReader { proxy in
        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    AccessBadge(access: trail.access)
                    Text(trail.accessNote).font(.caption).foregroundStyle(.secondary)
                }
                .accessibilityIdentifier("bikeAccess")
            }
            Section {
                // A still picture, not a live Map: a live 3D map inside a scrolling list was
                // closing the app on device once its row scrolled away.
                TrailSnapshot(trail: trail, rect: boundingRect)
                    .frame(height: 200)
                    .listRowInsets(EdgeInsets())
            }
            Section("The numbers") {
                LabeledContent("Length", value: String(format: "%.2f mi (%.0f ft)", trail.lengthMi, trail.lengthMi * 5280))
                LabeledContent("Climbing", value: trail.gainFt.map { "\($0) ft" } ?? "—")
                LabeledContent("Descending", value: trail.lossFt.map { "\($0) ft" } ?? "—")
                LabeledContent("Average grade", value: trail.avgGradePct.map { String(format: "%.0f%%", $0) } ?? "—")
                LabeledContent("Steepest pitch", value: trail.maxGradePct.map { String(format: "%.0f%%", $0) } ?? "—")
                if let s = trail.surface { LabeledContent("Surface", value: s.capitalized) }
                Text("Climbing and descending are for riding it from the Start dot. Flip it and they swap.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            if let prof = trail.elevationFt, prof.count > 1 {
                Section("Profile") {
                    Chart {
                        ForEach(Array(prof.enumerated()), id: \.offset) { _, p in
                            AreaMark(x: .value("Miles", p[0]), y: .value("Feet", p[1]))
                                .foregroundStyle(trail.access.color.opacity(0.25))
                            LineMark(x: .value("Miles", p[0]), y: .value("Feet", p[1]))
                                .foregroundStyle(trail.access.color)
                        }
                    }
                    .chartYScale(domain: .automatic(includesZero: false))
                    .chartXAxisLabel("mi")
                    .chartYAxisLabel("ft")
                    .frame(height: 160)
                    .accessibilityLabel("Elevation profile from \(Int(prof.first![1])) to \(Int(prof.last![1])) feet")
                }
            }
            Section("How hard is it?") {
                VStack(alignment: .leading, spacing: 4) {
                    LabeledContent("Technical", value: trail.techText)
                    Text(trail.techExplanation).font(.caption).foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 4) {
                    LabeledContent("Steepness", value: trail.steepText)
                    Text(trail.steepExplanation).font(.caption).foregroundStyle(.secondary)
                }
            }
            Section("Details") {
                if !trail.alt.isEmpty { LabeledContent("Also called", value: trail.alt.joined(separator: ", ")) }
                if let p = trail.parent { LabeledContent("Part of", value: p) }
                LabeledContent("Where", value: trail.area)
                LabeledContent("On the map", value: trail.verification.title)
            }
            let connected = trail.connects.compactMap { store.trail($0) }
            if !connected.isEmpty {
                Section("Connects to") {
                    ForEach(connected) { c in NavigationLink(value: c) { BikeRow(trail: c) } }
                }
            }
            Section {
                if trail.riderReports.isEmpty {
                    Label("Coming soon", systemImage: "hammer").font(.subheadline).foregroundStyle(.secondary)
                } else {
                    ForEach(trail.riderReports, id: \.self) { r in BikeReportView(report: r) }
                }
            } header: { Text("Features") }
            TrailCommunitySection(trail: trail)
            Section {
                Button {
                    AppRouter.shared.drive(to: trail.startCoordinate, name: trail.name)
                } label: {
                    Label("Drive to the start", systemImage: "car.fill")
                }
            } footer: {
                Text(trail.access == .open ? "Signs on the ground beat this map." : "Not official. Ride it like a local: be chill with hikers, no new lines, leave no trace.")
            }
            .id("bottom")
        }
        #if DEBUG
        .task {
            // CI: scroll the whole page like a rider would, to catch crashes below the fold.
            guard UserDefaults.standard.bool(forKey: "SWBikeScroll") else { return }
            try? await Task.sleep(for: .seconds(3))
            print("SpeedWatch BIKE scroll start \(trail.id)"); fflush(stdout)
            withAnimation { proxy.scrollTo("bottom", anchor: .bottom) }
            try? await Task.sleep(for: .seconds(12))
            withAnimation { proxy.scrollTo("bottom", anchor: .bottom) }
            try? await Task.sleep(for: .seconds(3))
            print("SpeedWatch BIKE scroll done \(trail.id)"); fflush(stdout)
        }
        #endif
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .appBackground()
        .navigationTitle(trail.name)
        .navigationBarTitleDisplayMode(.inline)
    }

    private var boundingRect: MKMapRect {
        let pts: [MKMapPoint] = trail.coordinates.flatMap { $0 }.map { MKMapPoint($0) }
        guard let f = pts.first else { return .world }
        var r = MKMapRect(origin: f, size: .init(width: 0, height: 0))
        for p in pts { r = r.union(MKMapRect(origin: p, size: .init(width: 0, height: 0))) }
        let pad = max(r.size.width, r.size.height) * 0.25 + 300
        return r.insetBy(dx: -pad, dy: -pad)
    }
}


/// A rider report: features and style a local rider described. Labelled so it's never mistaken for measured data.
struct BikeReportView: View {
    let report: BikeReport

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(report.source.hasPrefix("Rider report") ? "From a local" : "What riders say",
                  systemImage: report.source.hasPrefix("Rider report") ? "person.wave.2" : "bubble.left.and.bubble.right")
                .font(.caption.weight(.semibold)).foregroundStyle(.orange)
            Text(report.note).font(.subheadline)
            ForEach(report.features, id: \.self) { f in
                Label(f, systemImage: "arrow.up.forward").font(.subheadline)
            }
        }
        .padding(.vertical, 2)
    }
}


/// Satellite picture of the trail with its line and Start dot drawn on, made once with MKMapSnapshotter.
struct TrailSnapshot: View {
    let trail: BikeTrail
    let rect: MKMapRect
    @State private var image: UIImage?
    @Environment(\.displayScale) private var scale

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black.opacity(0.3)
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    ProgressView()
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
            .task(id: geo.size.width) { await render(size: geo.size) }
        }
        .accessibilityLabel("Map of \(trail.name)")
    }

    private func render(size: CGSize) async {
        guard size.width > 10, image == nil else { return }
        let o = MKMapSnapshotter.Options()
        o.mapRect = rect
        o.size = size
        o.scale = scale
        o.preferredConfiguration = MKHybridMapConfiguration()
        guard let snap = try? await MKMapSnapshotter(options: o).start() else { return }
        let lines = trail.coordinates
        let start = trail.startCoordinate
        let color = UIColor(trail.access.color)
        let r = UIGraphicsImageRenderer(size: size, format: { let f = UIGraphicsImageRendererFormat(); f.scale = scale; return f }())
        image = r.image { ctx in
            snap.image.draw(at: .zero)
            let c = ctx.cgContext
            c.setLineCap(.round); c.setLineJoin(.round)
            for line in lines where line.count > 1 {
                let path = UIBezierPath()
                path.move(to: snap.point(for: line[0]))
                for p in line.dropFirst() { path.addLine(to: snap.point(for: p)) }
                path.lineWidth = 6
                UIColor.black.withAlphaComponent(0.5).setStroke(); path.lineWidth = 8; path.stroke()
                color.setStroke(); path.lineWidth = 5; path.stroke()
            }
            let s = snap.point(for: start)
            let dot = UIBezierPath(ovalIn: CGRect(x: s.x - 6, y: s.y - 6, width: 12, height: 12))
            UIColor.white.setFill(); dot.fill()
            UIColor.black.setStroke(); dot.lineWidth = 2; dot.stroke()
            let label = NSAttributedString(string: "Start", attributes: [
                .font: UIFont.boldSystemFont(ofSize: 12), .foregroundColor: UIColor.white,
                .strokeColor: UIColor.black, .strokeWidth: -3])
            label.draw(at: CGPoint(x: s.x - 14, y: s.y - 24))
        }
    }
}
