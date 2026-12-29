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
                    Label("No rider reports for this trail", systemImage: "text.bubble").font(.subheadline).foregroundStyle(.secondary)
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
                Text(trail.access == .open ? "Signs on the ground beat this map." : "Not officially open to bikes. Being on this map isn't permission to ride: follow the signs and the land manager's rules.")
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


/// The trail's shape drawn as a line with its Start dot. No map tiles at all: a live map here, and then a
/// map snapshot, both closed the app on the phone (memory) and stalled the simulator.
struct TrailSnapshot: View {
    let trail: BikeTrail
    let rect: MKMapRect

    var body: some View {
        Canvas { ctx, size in
            let pad: CGFloat = 18
            let r = rect
            let sx = (size.width - 2 * pad) / max(r.size.width, 1)
            let sy = (size.height - 2 * pad) / max(r.size.height, 1)
            let k = min(sx, sy)
            let ox = (size.width - CGFloat(r.size.width) * k) / 2
            let oy = (size.height - CGFloat(r.size.height) * k) / 2
            func pt(_ c: CLLocationCoordinate2D) -> CGPoint {
                let m = MKMapPoint(c)
                return CGPoint(x: ox + CGFloat(m.x - r.origin.x) * k, y: oy + CGFloat(m.y - r.origin.y) * k)
            }
            // faint grid so it reads as a map
            var grid = Path()
            stride(from: 0, through: size.width, by: 24).forEach { x in grid.move(to: .init(x: x, y: 0)); grid.addLine(to: .init(x: x, y: size.height)) }
            stride(from: 0, through: size.height, by: 24).forEach { y in grid.move(to: .init(x: 0, y: y)); grid.addLine(to: .init(x: size.width, y: y)) }
            ctx.stroke(grid, with: .color(.white.opacity(0.06)), lineWidth: 1)
            for line in trail.coordinates where line.count > 1 {
                var path = Path()
                path.move(to: pt(line[0]))
                for c in line.dropFirst() { path.addLine(to: pt(c)) }
                ctx.stroke(path, with: .color(.black.opacity(0.5)), style: StrokeStyle(lineWidth: 8, lineCap: .round, lineJoin: .round))
                ctx.stroke(path, with: .color(trail.access.color), style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
            }
            let s = pt(trail.startCoordinate)
            let dot = Path(ellipseIn: CGRect(x: s.x - 6, y: s.y - 6, width: 12, height: 12))
            ctx.fill(dot, with: .color(.white))
            ctx.stroke(dot, with: .color(.black), lineWidth: 2)
            ctx.draw(Text("Start").font(.caption.bold()).foregroundStyle(.white), at: CGPoint(x: s.x, y: s.y - 16))
        }
        .background(LinearGradient(colors: [Color(red: 0.12, green: 0.18, blue: 0.13), Color(red: 0.07, green: 0.1, blue: 0.08)],
                                   startPoint: .top, endPoint: .bottom))
        .accessibilityLabel("Shape of \(trail.name)")
    }
}
