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
                Map(initialPosition: .rect(boundingRect)) {
                    ForEach(Array(trail.coordinates.enumerated()), id: \.offset) { _, line in
                        MapPolyline(coordinates: line).stroke(trail.access.color, style: BikeStyle.stroke(trail, selected: true))
                    }
                    Annotation("Start", coordinate: trail.startCoordinate) {
                        Circle().fill(.white).frame(width: 10, height: 10).overlay(Circle().stroke(.black, lineWidth: 2))
                    }
                }
                .mapStyle(.hybrid(elevation: .realistic))
                .frame(height: 200)
                .listRowInsets(EdgeInsets())
                .allowsHitTesting(false)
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
