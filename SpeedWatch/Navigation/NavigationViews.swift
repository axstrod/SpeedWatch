import MapKit
import SwiftUI

/// Colours chosen to read like familiar driving apps; text on them is white
/// for contrast, which the accessibility audit checks.
enum NavColor {
    static let banner = Color(red: 0.05, green: 0.45, blue: 0.27)     // deep green
    static let route = Color(red: 0.26, green: 0.52, blue: 0.96)      // route blue
    static let go = Color(red: 0.05, green: 0.50, blue: 0.30)
    /// Guidance line: the road ahead is strong blue with a darker edge; the part
    /// you've already covered fades to a pale blue.
    static let routeCasing = Color(red: 0.09, green: 0.30, blue: 0.70)
    static let traveled = Color(red: 0.67, green: 0.79, blue: 0.97)
    static let traveledCasing = Color(red: 0.50, green: 0.64, blue: 0.88)
    static let puck = Color(red: 0.10, green: 0.42, blue: 0.93)
}

// MARK: - Guidance arrow

/// Navigation arrow: a swept chevron with a notched tail.
struct NavArrowShape: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.midX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.midX, y: r.minY + r.height * 0.74))
        p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
        p.closeSubpath()
        return p
    }
}

/// Your position while guiding. Replaces the blue dot. Points up when the map
/// follows your heading; `rotation` turns it if you've panned or rotated the map.
struct NavPuck: View {
    var rotation: Double = 0

    var body: some View {
        ZStack {
            Circle()
                .fill(NavColor.puck.opacity(0.16))
                .frame(width: 58, height: 58)
            NavArrowShape()
                .fill(NavColor.puck)
                .overlay(NavArrowShape().stroke(.white, style: StrokeStyle(lineWidth: 3.5, lineJoin: .round)))
                .frame(width: 28, height: 32)
                .shadow(color: .black.opacity(0.35), radius: 3, y: 1.5)
        }
        .rotationEffect(.degrees(rotation))
        .accessibilityElement()
        .accessibilityLabel("Your position")
        .accessibilityIdentifier("navPuck")
    }
}

/// Shown once you've moved the map away from your position while guiding.
struct RecenterButton: View {
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Label("Re-center", systemImage: "location.north.line.fill")
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().stroke(.primary.opacity(0.08)))
                .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
        }
        .buttonStyle(.plain)
        .foregroundStyle(NavColor.puck)
        .accessibilityIdentifier("recenter")
    }
}

// MARK: - Search

struct DestinationSearchSheet: View {
    @Bindable var nav: NavigationModel
    @State private var recents = RecentDestinations.load()

    var body: some View {
        NavigationStack {
            List {
                if nav.isRouting {
                    HStack { ProgressView(); Text("Finding routes…").foregroundStyle(.secondary) }
                }
                if let e = nav.errorText {
                    Label(e, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
                }
                if let c = CoordinateParser.parse(nav.query) {
                    Button {
                        Task { await nav.plan(to: c, name: "Pin \(CoordinateParser.format(c))") }
                    } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Go to these coordinates").foregroundStyle(.primary)
                                Text(CoordinateParser.format(c)).font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                            }
                        } icon: { Image(systemName: "mappin.and.ellipse").foregroundStyle(Theme.accent) }
                    }
                    .accessibilityIdentifier("coordinateResult")
                }
                if nav.query.isEmpty && !recents.isEmpty {
                    Section("Recent") {
                        ForEach(recents) { r in
                            HStack {
                                Button {
                                    Task { await nav.plan(to: r.coordinate, name: r.name) }
                                } label: {
                                    Label(r.name, systemImage: "clock.arrow.circlepath").foregroundStyle(.primary)
                                }
                                .buttonStyle(.plain)
                                Spacer()
                                Button {
                                    Task { await nav.go(to: r) }
                                } label: {
                                    Text("Go").font(.subheadline.weight(.semibold)).padding(.horizontal, 6)
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(NavColor.go)
                                .accessibilityLabel("Go to \(r.name) now")
                                .accessibilityIdentifier("recentGo")
                            }
                            .swipeActions {
                                Button("Remove", role: .destructive) { RecentDestinations.remove(r); recents = RecentDestinations.load() }
                            }
                        }
                    }
                }
                ForEach(Array(nav.suggestions.enumerated()), id: \.offset) { _, s in
                    Button {
                        Task { await nav.choose(s) }
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.title).foregroundStyle(.primary)
                            if !s.subtitle.isEmpty {
                                Text(s.subtitle).font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .accessibilityIdentifier("suggestion")
                }
            }
            .listStyle(.plain)
            .safeAreaInset(edge: .bottom) {
                Text("Tip: type coordinates like 37.1956, -121.8763, or press and hold anywhere on the map to drop a pin.")
                    .font(.caption).foregroundStyle(.secondary).padding()
            }
            .searchable(text: $nav.query, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "Place, address, or coordinates")
            .onSubmit(of: .search) { Task { await nav.submit() } }
            .appBackground()
            .navigationTitle("Where to?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { nav.cancel() }
                }
            }
        }
    }
}

// MARK: - Route preview

struct RoutePreviewCard: View {
    @Bindable var nav: NavigationModel
    var onPreviewDrive: () -> Void = {}
    var isBookmarked = false
    var onBookmark: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(nav.destination?.name ?? "Destination").font(.headline)
                    if let a = nav.destination?.placemark.title {
                        Text(a).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                Spacer()
                if let onBookmark {
                    Button(action: onBookmark) {
                        Image(systemName: isBookmarked ? "star.fill" : "star")
                            .font(.title2)
                            .foregroundStyle(Theme.accent)
                    }
                    .accessibilityLabel(isBookmarked ? "Remove bookmark" : "Bookmark this place")
                    .accessibilityIdentifier("bookmarkDestination")
                }
                Button { nav.cancel() } label: {
                    Image(systemName: "xmark.circle.fill").font(.title2).foregroundStyle(.secondary)
                }
                .accessibilityLabel("Cancel route")
            }
            Picker("Travel by", selection: $nav.mode) {
                ForEach(TravelMode.allCases) { m in Label(m.title, systemImage: m.icon).tag(m) }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("travelMode")
            if nav.mode == .car || nav.mode == .bike { GhostToggle() }
            if nav.isRouting {
                ProgressView().frame(maxWidth: .infinity)
            } else if let e = nav.errorText, nav.mode != .transit {
                Text(e).font(.footnote).foregroundStyle(.orange)
            }
            if nav.mode == .transit {
                VStack(alignment: .leading, spacing: 4) {
                    if let eta = nav.transitETA {
                        Text(formatDuration(eta.expectedTravelTime)).font(.title3.weight(.semibold))
                        Text("By bus and train · leave \(eta.expectedDepartureDate.formatted(date: .omitted, time: .shortened)), arrive \(eta.expectedArrivalDate.formatted(date: .omitted, time: .shortened))")
                            .font(.footnote).foregroundStyle(.secondary)
                    } else if !nav.isRouting {
                        Text("Transit times aren't available here right now.").font(.footnote).foregroundStyle(.secondary)
                    }
                    Text("Apple doesn't give apps the bus and train steps, so the trip opens in Apple Maps.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            ForEach(Array(nav.routes.enumerated()), id: \.offset) { i, r in
                Button { nav.selectedRoute = i } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(formatDuration(r.expectedTravelTime))
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(i == nav.selectedRoute ? NavColor.go : .primary)
                            Text("\(RouteProgress.shortDistance(r.distance)) · via \(r.name)")
                                .font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer()
                        if i == nav.selectedRoute {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(NavColor.go)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("routeOption")
            }
            if nav.mode == .transit {
                Button { nav.openInAppleMaps() } label: {
                    Label("Open in Apple Maps", systemImage: "tram.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .tint(NavColor.go)
                .accessibilityIdentifier("openTransit")
            } else {
            HStack(spacing: 10) {
                if nav.mode == .car {
                Button(action: onPreviewDrive) {
                    Label("Preview drive", systemImage: "view.3d")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
                .accessibilityHint("Plays the route in 3D, as if you were driving it")
                .accessibilityIdentifier("previewDrive")
                }
                Button {
                    if AppModel.shared.trip.isActive { nav.start() } else { CrashDetector.shared.beforeDrive { nav.start() } }
                } label: {
                    Label("Start", systemImage: "location.north.line.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.borderedProminent)
                .tint(NavColor.go)
                .accessibilityIdentifier("startNavigation")
                .disabled(nav.routes.isEmpty)
            }
            }
            if nav.mode != .car && nav.mode != .transit {
                Text("No camera alerts on \(nav.mode == .bike ? "bike" : "walking") routes.").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .background(.regularMaterial, in: .rect(cornerRadius: 16))
        .padding(.horizontal)
    }
}

// MARK: - Turn-by-turn

struct NavigationBanner: View {
    let nav: NavigationModel

    var body: some View {
        let m = nav.progress?.nextManeuver
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 14) {
                Image(systemName: maneuverIcon(m?.instruction ?? ""))
                    .font(.system(size: 34, weight: .bold))
                    .frame(width: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(nav.progress?.distanceToNext.map(RouteProgress.shortDistance) ?? "")
                        .font(.title2.weight(.bold))
                    Text(m?.instruction ?? "Continue to destination")
                        .font(.headline)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                }
                Spacer(minLength: 0)
            }
            if let then = nav.progress?.thenManeuver {
                HStack(spacing: 6) {
                    Text("Then").font(.subheadline.weight(.semibold))
                    Image(systemName: maneuverIcon(then.instruction))
                    Text(then.instruction).font(.subheadline).lineLimit(1)
                }
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(.black.opacity(0.2), in: Capsule())
            }
        }
        .foregroundStyle(.white)
        .padding(14)
        .background(NavColor.banner, in: .rect(cornerRadius: 14))
        .padding(.horizontal)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("navBanner")
    }
}

struct NavigationBottomBar: View {
    let nav: NavigationModel

    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                if let t = nav.remainingTime {
                    Text(formatDuration(t)).font(.title3.weight(.bold)).foregroundStyle(NavColor.go)
                    Text("\(RouteProgress.shortDistance(nav.remainingDistance)) · \(Date().addingTimeInterval(t).formatted(date: .omitted, time: .shortened))")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
            Spacer()
            VoiceButton()
            Button(role: .destructive) { nav.end() } label: {
                Text("Exit").font(.headline).frame(minWidth: 64, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .accessibilityIdentifier("endNavigation")
        }
        .padding(14)
        .background(.regularMaterial, in: .rect(cornerRadius: 16))
        .padding(.horizontal)
    }
}

struct ArrivedCard: View {
    let nav: NavigationModel

    var body: some View {
        HStack {
            Image(systemName: "flag.checkered").font(.title2).foregroundStyle(NavColor.go)
            VStack(alignment: .leading) {
                Text("You've arrived").font(.headline)
                if let n = CourseSession.shared.course?.name ?? nav.destination?.name { Text(n).font(.subheadline).foregroundStyle(.secondary) }
            }
            Spacer()
            Button("Done") { nav.end() }.buttonStyle(.borderedProminent).tint(NavColor.go)
        }
        .padding(14)
        .background(.regularMaterial, in: .rect(cornerRadius: 16))
        .padding(.horizontal)
    }
}

// MARK: - Helpers

func formatDuration(_ t: TimeInterval) -> String {
    let mins = Int((t / 60).rounded())
    if mins < 60 { return "\(max(1, mins)) min" }
    return "\(mins / 60) hr \(mins % 60) min"
}

/// MKRoute steps carry text only, so pick an arrow from the wording.
func maneuverIcon(_ instruction: String) -> String {
    let s = instruction.lowercased()
    if s.contains("arrive") || s.contains("destination") { return "mappin.circle.fill" }
    if s.contains("u-turn") || s.contains("make a u") { return "arrow.uturn.left" }
    if s.contains("roundabout") { return "arrow.triangle.turn.up.right.circle" }
    if s.contains("merge") { return "arrow.merge" }
    if s.contains("slight left") || s.contains("keep left") || s.contains("bear left") { return "arrow.up.left" }
    if s.contains("slight right") || s.contains("keep right") || s.contains("bear right") { return "arrow.up.right" }
    if s.contains("exit") || s.contains("ramp") {
        return s.contains("left") ? "arrow.up.left" : "arrow.up.right"
    }
    if s.contains("left") { return "arrow.turn.up.left" }
    if s.contains("right") { return "arrow.turn.up.right" }
    return "arrow.up"
}
