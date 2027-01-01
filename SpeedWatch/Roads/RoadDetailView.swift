import Charts
import MapKit
import SwiftUI

/// Road detail: numbered corner map, shape, segments, surface and hazards
/// with age, best time to go, bail-outs and nearby camera sites.
struct RoadDetailView: View {
    let road: Road
    var cameras: CameraStore = .shared
    @State private var showAllCorners = false
    @State private var gas: BailOutPlace?
    @State private var tow: BailOutPlace?
    @State private var lookedUp = false

    private var corners: [Corner] { road.corners }
    private var metrics: RoadMetrics? { road.metrics }
    private var scores: RoadScores { road.scores }

    var body: some View {
        List {
            header
            Section {
                ConditionsCard(line: road.geometry?.coordinates ?? [], cyclists: road.seed.cyclistDensity,
                               isStateHighway: road.seed.ref?.hasPrefix("CA-") ?? false, watchID: "road:" + road.id, watchName: road.name)
            } header: { Text("Is it good right now?") }
            HazardSection(road: road)
            RoadVideoSection(key: "road:" + road.id, name: road.name)
            Section {
                NavigationLink { PhotoWallView(title: road.name, roadID: road.id) } label: {
                    Label("Photos and threads from this road", systemImage: "photo.stack")
                }
                .accessibilityIdentifier("roadPhotos")
            }
            mapSection
            shapeSection
            if !corners.isEmpty { cornerSection }
            if let segs = segments, !segs.isEmpty { segmentSection(segs) }
            conditionsSection
            timingSection
            bailOutSection
            camerasSection
            Section {
                Button { AppRouter.shared.drive(to: road) } label: {
                    Label("Route to the start", systemImage: "steeringwheel")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 50)
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
                .foregroundStyle(.black)
                .disabled(road.start == nil)
                .accessibilityIdentifier("routeToRoad")
                .listRowBackground(Color.clear)
            }
        }
        .appBackground()
        .navigationTitle(road.name)
        .navigationBarTitleDisplayMode(.inline)
        .task { await lookUpBailOuts() }
    }

    // MARK: Header

    private var header: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                if !road.subtitle.isEmpty {
                    Text(road.subtitle).font(Theme.label(.subheadline)).foregroundStyle(Theme.accent)
                }
                Text(road.seed.notes.prefix(1).uppercased() + road.seed.notes.dropFirst())
                    .font(.body)
                HStack(spacing: 18) {
                    ScoreMeter(label: "Technical", value: scores.technical, estimated: !scores.derived)
                    ScoreMeter(label: "Car punishment", value: scores.punishment)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(scores.clearance.title).font(Theme.instrument(13, weight: .bold))
                        DashLabel("Clearance")
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        Text("\(scores.cleanRun)").font(Theme.instrument(15, weight: .bold))
                        DashLabel("Clean run")
                    }
                }
                Text("Conditions change. Posted limits govern.")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
        }
    }

    // MARK: Map

    private var mapSection: some View {
        Section {
            if let g = road.geometry {
                Map(initialPosition: .rect(boundingRect(g.coordinates))) {
                    MapPolyline(coordinates: g.coordinates)
                        .stroke(DifficultyColor.color(scores.technical), style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    ForEach(mapCorners) { c in
                        Annotation("\(c.index)", coordinate: c.coordinate, anchor: .center) {
                            Text("\(c.index)")
                                .font(Theme.instrument(9, weight: .bold))
                                .foregroundStyle(.black)
                                .frame(minWidth: 18, minHeight: 18)
                                .background(DifficultyColor.color(6 - min(5, c.grade)), in: Circle())
                                .accessibilityLabel("Corner \(c.index), \(c.callout)")
                        }
                        .annotationTitles(.hidden)
                    }
                    ForEach(nearbyCameras) { cam in
                        Marker(cam.street, systemImage: "camera.fill", coordinate: cam.coordinate).tint(.red)
                    }
                    ForEach(HazardStore.shared.hazards(on: road.id)) { h in
                        Marker(h.type.title, systemImage: h.type.icon, coordinate: h.coordinate).tint(h.type.color)
                    }
                }
                .mapStyle(.hybrid(elevation: .realistic, pointsOfInterest: .excludingAll))
                .frame(height: 280)
                .listRowInsets(EdgeInsets())
            } else {
                Label("Road line not mapped yet. Lines load with a signal and are kept for offline use; a few roads still need a pass with a phone in the car.", systemImage: "wifi.slash")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    /// Tighter corners first when there are too many to label.
    private var mapCorners: [Corner] {
        corners.count <= 60 ? corners : corners.filter { $0.grade <= 3 }
    }

    // MARK: Shape

    private var shapeSection: some View {
        Section("Shape") {
            if let m = metrics {
                Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 10) {
                    GridRow {
                        stat(String(format: "%.1f", m.lengthM / 1609.344), "miles")
                        stat("\(m.cornerCount)", "corners")
                        stat(String(format: "%.1f", m.cornersPerMile), "per mile")
                    }
                    GridRow {
                        stat(m.minRadiusM.map { String(format: "%.0f", $0 * 3.28084) } ?? "--", "tightest ft")
                        stat(m.medianRadiusM.map { String(format: "%.0f", $0 * 3.28084) } ?? "--", "typical ft")
                        stat(String(format: "%.0f%%", m.tightShare * 100), "hairpin–2")
                    }
                    if let gain = m.elevationGainM {
                        GridRow {
                            stat(String(format: "%.0f", gain * 3.28084), "climb ft")
                            stat(String(format: "%.0f", (m.elevationLossM ?? 0) * 3.28084), "descent ft")
                            stat(String(format: "%.0f", (m.maxElevationM ?? 0) * 3.28084), "top ft")
                        }
                    }
                }
                .padding(.vertical, 4)
                if let g = road.geometry, g.elevations.count > 1 {
                    Chart(Array(g.elevations.enumerated()), id: \.offset) { i, e in
                        AreaMark(x: .value("Mile", Double(i) / Double(g.elevations.count - 1) * m.lengthM / 1609.344),
                                 y: .value("Feet", e * 3.28084))
                            .foregroundStyle(Theme.accent.opacity(0.35))
                        LineMark(x: .value("Mile", Double(i) / Double(g.elevations.count - 1) * m.lengthM / 1609.344),
                                 y: .value("Feet", e * 3.28084))
                            .foregroundStyle(Theme.accent)
                    }
                    .chartYAxisLabel("ft")
                    .chartXAxisLabel("mi")
                    .frame(height: 120)
                    .accessibilityLabel("Elevation profile")
                } else {
                    Text("Elevation profile loads with a signal.").font(.footnote).foregroundStyle(.secondary)
                }
                Text("Corners and radii computed from the road line (\(road.geometry?.source ?? "")). Elevation: Open-Meteo, Copernicus 90 m DEM.")
                    .font(.caption2).foregroundStyle(.secondary)
            } else {
                LabeledContent("Length", value: String(format: "%.1f mi (seed)", road.seed.lengthMi))
                LabeledContent("Corners", value: road.seed.cornerCount ?? "--")
            }
        }
    }

    // MARK: Corners

    private var cornerSection: some View {
        Section {
            ForEach(showAllCorners ? corners : Array(corners.prefix(12))) { c in
                HStack(spacing: 12) {
                    Text("\(c.index)")
                        .font(Theme.instrument(13, weight: .bold))
                        .frame(width: 30, alignment: .trailing)
                        .foregroundStyle(.secondary)
                    Image(systemName: c.direction == .left ? "arrow.turn.up.left" : "arrow.turn.up.right")
                        .foregroundStyle(DifficultyColor.color(6 - min(5, c.grade)))
                    Text(c.callout).font(.body.weight(.semibold).width(.condensed))
                    Spacer()
                    Text(String(format: "%.1f mi", c.startM / 1609.344))
                        .font(Theme.instrument(12)).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
            if corners.count > 12 {
                Button(showAllCorners ? "Show fewer" : "Show all \(corners.count) corners") { showAllCorners.toggle() }
            }
        } header: { Text("Corners") } footer: {
            Text("Grades: hairpin, then 2 (tight) to 6 (flat kink). Tightening means the radius closes up through the corner.")
        }
    }

    // MARK: Segments

    struct Segment: Identifiable { var id: Int; var fromMi: Double; var toMi: Double; var corners: Int; var tightest: Int?; var gradePct: Double? }

    /// About-a-mile segments: corner count, tightest grade, average gradient.
    private var segments: [Segment]? {
        guard let m = metrics, m.lengthM > 1609 else { return nil }
        let n = max(1, min(12, Int((m.lengthM / 1609.344).rounded())))
        let segLen = m.lengthM / Double(n)
        let elev = road.geometry?.elevations ?? []
        return (0..<n).map { k in
            let a = Double(k) * segLen, b = a + segLen
            let cs = corners.filter { $0.startM >= a && $0.startM < b }
            var grade: Double?
            if elev.count > 1 {
                let ia = Int(Double(elev.count - 1) * a / m.lengthM), ib = Int(Double(elev.count - 1) * b / m.lengthM)
                grade = (elev[min(ib, elev.count - 1)] - elev[ia]) / segLen * 100
            }
            return Segment(id: k, fromMi: a / 1609.344, toMi: b / 1609.344, corners: cs.count,
                           tightest: cs.map(\.grade).min(), gradePct: grade)
        }
    }

    private func segmentSection(_ segs: [Segment]) -> some View {
        Section("Segments") {
            ForEach(segs) { s in
                HStack {
                    Text(String(format: "%.1f–%.1f mi", s.fromMi, s.toMi)).font(Theme.instrument(13))
                    Spacer()
                    Text("\(s.corners) crn").font(Theme.instrument(13))
                    Text(s.tightest.map { $0 == 1 ? "hairpin" : "tightest \($0)" } ?? "open")
                        .font(.caption).foregroundStyle(.secondary).frame(width: 80, alignment: .trailing)
                    Text(s.gradePct.map { String(format: "%+.0f%%", $0) } ?? "")
                        .font(Theme.instrument(12)).foregroundStyle(.secondary).frame(width: 44, alignment: .trailing)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    // MARK: Conditions

    private var conditionsSection: some View {
        Section {
            observedRow("Surface", road.surface)
            ForEach(road.hazards, id: \.self) { h in observedRow("Hazard", h) }
            LabeledContent("Fog", value: Level(road.seed.fog).title)
            LabeledContent("Cell coverage", value: road.seed.cell.capitalized)
            LabeledContent("Enforcement") {
                VStack(alignment: .trailing, spacing: 0) {
                    Text(Level(road.seed.enforcement).title)
                    Text("starting estimate; reports will replace it").font(.caption2).foregroundStyle(.secondary)
                }
            }
        } header: { Text("Surface and hazards") } footer: {
            Text("Nobody publishes surface condition: these are hand-curated and reported. Check the age before you trust one.")
        }
    }

    private func observedRow(_ label: String, _ o: Observed<String>) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(label).foregroundStyle(.secondary)
                Spacer()
                Text(o.value.prefix(1).uppercased() + o.value.dropFirst())
            }
            Text(o.ageText()).font(.caption2).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Timing

    private var timingSection: some View {
        Section {
            ForEach(Array(RoadScoring.bestTimes(seed: road.seed).enumerated()), id: \.offset) { i, t in
                Label(t, systemImage: i == 0 ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(i == 0 ? Theme.accent : .primary)
            }
            Label("Avoid \(RoadScoring.worstTime(seed: road.seed))", systemImage: "xmark.circle")
                .foregroundStyle(.secondary)
        } header: { Text("Best time to go") } footer: {
            Text("Cyclists: \(road.seed.cyclistDensity). Weighted heavily: weekend mornings belong to bikes on most of these roads.")
        }
    }

    // MARK: Bail-outs

    private var bailOutSection: some View {
        Section {
            bail("fuelpump.fill", "Gas", gas.map { "\($0.name) · \(String(format: "%.1f", $0.miles)) mi" }
                 ?? road.seed.bailOut.gasMi.map { String(format: "about %.0f mi", $0) } ?? "--")
            bail("road.lanes", "Major road", road.seed.bailOut.majorRoad ?? "--")
            bail("antenna.radiowaves.left.and.right", "Signal", road.seed.bailOut.signalMi.map { String(format: "about %.0f mi", $0) } ?? "--")
            bail("wrench.and.screwdriver", "Tow", tow.map { "\($0.name) · \(String(format: "%.0f", $0.miles)) mi" }
                 ?? (lookedUp ? "None found nearby. Call 911 if anyone is hurt." : "Looking…"))
        } header: { Text("Bail-outs") } footer: {
            Text("From the road's start. Gas and tow are looked up live on Apple Maps when you have signal; the rest is seed data.")
        }
    }

    private func bail(_ icon: String, _ label: String, _ value: String) -> some View {
        LabeledContent { Text(value).multilineTextAlignment(.trailing) } label: { Label(label, systemImage: icon) }
    }

    struct BailOutPlace { var name: String; var miles: Double }

    private func lookUpBailOuts() async {
        defer { lookedUp = true }
        guard let s = road.start, gas == nil || tow == nil else { return }
        gas = await nearest(query: nil, category: .gasStation, near: s)
        tow = await nearest(query: "towing", category: nil, near: s)
    }

    private func nearest(query: String?, category: MKPointOfInterestCategory?, near c: CLLocationCoordinate2D) async -> BailOutPlace? {
        let region = MKCoordinateRegion(center: c, latitudinalMeters: 30_000, longitudinalMeters: 30_000)
        let items: [MKMapItem]
        if let category {
            let req = MKLocalPointsOfInterestRequest(coordinateRegion: region)
            req.pointOfInterestFilter = MKPointOfInterestFilter(including: [category])
            items = (try? await MKLocalSearch(request: req).start().mapItems) ?? []
        } else {
            let req = MKLocalSearch.Request()
            req.naturalLanguageQuery = query
            req.region = region
            items = (try? await MKLocalSearch(request: req).start().mapItems) ?? []
        }
        let here = CLLocation(latitude: c.latitude, longitude: c.longitude)
        return items
            .compactMap { i -> BailOutPlace? in
                guard let loc = i.placemark.location else { return nil }
                return BailOutPlace(name: i.name ?? "Unnamed", miles: loc.distance(from: here) / 1609.344)
            }
            .min { $0.miles < $1.miles }
    }

    // MARK: Cameras

    /// Camera sites within ~500 m of the road line.
    private var nearbyCameras: [Camera] {
        guard let g = road.geometry else { return [] }
        let pts = LineSimplifier.sample(g.coordinates, count: 200).map { CLLocation(latitude: $0.latitude, longitude: $0.longitude) }
        return cameras.cameras.filter { cam in
            let l = CLLocation(latitude: cam.coordinate.latitude, longitude: cam.coordinate.longitude)
            return pts.contains { $0.distance(from: l) < 500 }
        }
    }

    private var camerasSection: some View {
        Section("Camera sites") {
            if nearbyCameras.isEmpty {
                Text("No speed camera sites on this road.").foregroundStyle(.secondary)
            } else {
                ForEach(nearbyCameras) { cam in
                    LabeledContent(cam.street, value: cam.speedLimitMph.map { "\($0) mph" } ?? "limit unknown")
                }
            }
        }
    }

    // MARK: Helpers

    private func stat(_ v: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(v).font(Theme.instrument(18, weight: .bold))
            DashLabel(label)
        }
        .accessibilityElement(children: .combine)
    }

    private func boundingRect(_ coords: [CLLocationCoordinate2D]) -> MKMapRect {
        var rect = MKMapRect.null
        for c in coords { let p = MKMapPoint(c); rect = rect.union(MKMapRect(x: p.x, y: p.y, width: 1, height: 1)) }
        return rect.insetBy(dx: -rect.width * 0.12, dy: -rect.height * 0.12)
    }
}
