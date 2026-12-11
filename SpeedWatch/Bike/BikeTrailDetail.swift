import Charts
import MapKit
import SwiftUI

/// One trail's full profile: access, measurements, both ratings with their
/// reasons, elevation profile, connections, features, reviews and sources.
struct BikeTrailDetail: View {
    let trail: BikeTrail
    let store: BikeStore

    var body: some View {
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
            Section("Measurements") {
                LabeledContent("Distance", value: String(format: "%.2f mi (%.0f ft)", trail.lengthMi, trail.lengthMi * 5280))
                LabeledContent("Elevation gain", value: trail.gainFt.map { "\($0) ft" } ?? "Not measured")
                LabeledContent("Elevation loss", value: trail.lossFt.map { "\($0) ft" } ?? "Not measured")
                LabeledContent("Average grade", value: trail.avgGradePct.map { String(format: "%.0f%%", $0) } ?? "—")
                LabeledContent("Max sustained grade", value: trail.maxGradePct.map { String(format: "%.0f%%", $0) } ?? "—")
                if let s = trail.surface { LabeledContent("Surface", value: s.capitalized) }
                Text("Gain and loss are measured along the mapped line in one direction; ride it the other way and they swap.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            if let prof = trail.elevationFt, prof.count > 1 {
                Section("Elevation profile") {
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
                    Text("Source: \(trail.elevationSource ?? "elevation service"), sampled about every 80 ft along the line.")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
            Section("Ratings") {
                VStack(alignment: .leading, spacing: 4) {
                    LabeledContent("Technical", value: trail.techText)
                    Text(trail.techExplanation).font(.caption).foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 4) {
                    LabeledContent("Steepness", value: trail.steepText)
                    Text(trail.steepExplanation).font(.caption).foregroundStyle(.secondary)
                }
                Text("Technical and steepness are separate: a smooth trail can be steep without being technical.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
            Section("Trail identification") {
                LabeledContent("Class", value: trail.kind.title + (trail.parent.map { " of \($0)" } ?? ""))
                if !trail.alt.isEmpty { LabeledContent("Also called", value: trail.alt.joined(separator: ", ")) }
                LabeledContent("Area", value: trail.area)
                LabeledContent("Verification", value: trail.verification.title)
                Text(trail.verification.meaning).font(.caption).foregroundStyle(.secondary)
                LabeledContent("Start", value: String(format: "%.5f, %.5f", trail.start[0], trail.start[1]))
                LabeledContent("End", value: String(format: "%.5f, %.5f", trail.end[0], trail.end[1]))
                LabeledContent("GPS geometry", value: "OpenStreetMap, \(trail.lines.count) piece\(trail.lines.count == 1 ? "" : "s")")
            }
            let connected = trail.connects.compactMap { store.trail($0) }
            if !connected.isEmpty {
                Section("Connects to") {
                    ForEach(connected) { c in NavigationLink(value: c) { BikeRow(trail: c) } }
                }
            }
            Section {
                if trail.riderReports.isEmpty {
                    Text("No reliable source documents jumps, drops or other features on this trail yet, so none are listed.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    ForEach(trail.riderReports, id: \.self) { r in BikeReportView(report: r) }
                }
            } header: { Text("Features") }
            Section("Rider reviews") {
                let reviews = store.network.routes.filter { $0.trails.contains(trail.id) }.flatMap { r in store.network.reviews.filter { $0.target == r.id } }
                if reviews.isEmpty {
                    Text("Insufficient review data.").font(.caption).foregroundStyle(.secondary)
                } else {
                    ForEach(reviews) { r in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Part of a route rated \(String(format: "%.1f", r.rating))/5 on \(r.platform) (\(r.votes) votes)").font(.subheadline)
                            Text("That's a rating for the whole route, not this trail. \(r.summary)").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Section("Sources") {
                ForEach(trail.sources, id: \.self) { s in
                    if let url = URL(string: s.url) { Link(s.name, destination: url) } else { Text(s.name) }
                }
            }
            Section {
                Button {
                    AppRouter.shared.drive(to: trail.startCoordinate, name: trail.name)
                } label: {
                    Label("Drive to the start", systemImage: "car.fill")
                }
            } footer: {
                Text(trail.access == .open ? "Signs on the ground win over this map." : trail.access.label + ". Ride at your own risk and leave no trace.")
            }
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
            Label("Rider report", systemImage: "person.wave.2").font(.caption.weight(.semibold)).foregroundStyle(.orange)
            Text(report.note).font(.subheadline)
            ForEach(report.features, id: \.self) { f in
                Label(f, systemImage: "arrow.up.forward").font(.subheadline)
            }
            Text(report.source + ". Not independently verified.").font(.caption2).foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}
