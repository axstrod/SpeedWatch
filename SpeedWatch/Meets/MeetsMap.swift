import CoreLocation
import MapKit
import SwiftUI

/// All / Meets / Cars & Coffee / Drifting / Track days / Autocross / Drag strip / Shows.
struct MeetKindBar: View {
    @Binding var selection: MeetKind?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(nil, "All", "square.grid.2x2.fill", Theme.accent)
                ForEach(MeetKind.allCases) { k in chip(k, k.plural, k.icon, k.color) }
            }
            .padding(.horizontal, 16)
        }
    }

    private func chip(_ k: MeetKind?, _ title: String, _ icon: String, _ color: Color) -> some View {
        let on = selection == k
        return Button { selection = k } label: {
            Label(title, systemImage: icon)
                .font(.subheadline.weight(on ? .bold : .medium))
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(on ? color.opacity(0.28) : Color.primary.opacity(0.07), in: Capsule())
                .overlay(Capsule().stroke(on ? color : .clear, lineWidth: 1.5))
                .foregroundStyle(on ? color : .primary)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("meetKind-\(k?.rawValue ?? "all")")
    }
}

/// Small coloured tags for what a venue hosts.
struct KindChips: View {
    let kinds: [MeetKind]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(kinds) { k in
                    Label(k.short, systemImage: k.icon)
                        .font(.caption2.weight(.semibold))
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(k.color.opacity(0.18), in: Capsule())
                        .foregroundStyle(k.color)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(kinds.map(\.title).joined(separator: ", "))
    }
}

/// Glanceable live label: "ON · 6 here", "TODAY", "USUALLY ON NOW".
struct LiveTag: View {
    let live: MeetLive

    private var color: Color {
        switch live {
        case .reportedOn: .green
        case .reported(let r): r.color
        case .event: .orange
        case .usual: .teal
        }
    }

    var body: some View {
        Text(live.label)
            .font(Theme.instrument(11, weight: .bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(color, in: Capsule())
    }
}

struct HappeningRow: View {
    let meet: Meet
    let live: MeetLive

    var body: some View {
        HStack(spacing: 12) {
            KindDot(kind: meet.primary, size: 34)
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(meet.name).font(.headline)
                    Spacer()
                    LiveTag(live: live)
                }
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        switch live {
        case .event(let name): "\(name) · \(meet.place)"
        case .usual: "\(meet.schedule) · no reports yet"
        default: "\(meet.place) · \(meet.primary.title)"
        }
    }
}

struct HappeningEventRow: View {
    let occurrence: ShowOccurrence
    var showDate = false

    var body: some View {
        let k = MeetKind(occurrence.show.kind)
        HStack(spacing: 12) {
            KindDot(kind: k, size: 34)
            VStack(alignment: .leading, spacing: 3) {
                Text(occurrence.show.name).font(.headline)
                Text(line).font(.caption).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var line: String {
        let f = DateFormatter()
        f.dateFormat = showDate ? "EEE MMM d, h:mm a" : "h:mm a"
        return "\(f.string(from: occurrence.start)) · \(occurrence.show.venue)"
    }
}

/// A spot with its live state, for lists and the map.
struct LiveMeet: Identifiable {
    var meet: Meet
    var live: MeetLive?
    var id: String { meet.id }
}

/// Round kind badge used in rows and on the map.
struct KindDot: View {
    let kind: MeetKind
    var size: CGFloat = 30
    var ring: Color? = nil

    var body: some View {
        Image(systemName: kind.icon)
            .font(.system(size: size * 0.42, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(kind.color, in: Circle())
            .overlay(Circle().stroke(ring ?? .white.opacity(0.85), lineWidth: ring == nil ? 1.5 : 3))
    }
}

/// Live map of every legal meet, Cars & Coffee, track, drift, autocross,
/// drag strip and show venue around the Bay Area, coloured by type, with
/// what's happening now from check-ins, today's calendar and usual times.
struct MeetsMapScreen: View {
    var model: MeetsModel
    @Binding var kindRaw: String
    @Environment(\.dismiss) private var dismiss
    @State private var picked: Meet?
    @State private var pickedEvent: ShowOccurrence?
    @State private var onlyNow = false
    @State private var position: MapCameraPosition = .region(MeetsMapScreen.bayArea)

    static let bayArea = MKCoordinateRegion(center: .init(latitude: 37.55, longitude: -122.05),
                                            span: .init(latitudeDelta: 1.9, longitudeDelta: 1.9))

    private var kind: MeetKind? { MeetKind(rawValue: kindRaw) }

    private var items: [LiveMeet] {
        let ev = model.todaysEvents()
        return model.meets.filter { $0.hosts(kind) }.map { LiveMeet(meet: $0, live: model.live($0, events: ev)) }
            .filter { !onlyNow || ($0.live?.isHappening ?? false) }
    }

    private var looseEvents: [ShowOccurrence] {
        model.todaysEvents().filter { o in
            (kind.map { MeetKind(o.show.kind) == $0 } ?? true) &&
            !model.meets.contains { m in
                CLLocation(latitude: o.show.lat, longitude: o.show.lng)
                    .distance(from: CLLocation(latitude: m.lat, longitude: m.lng)) <= Double(m.radius_m) + 500
            }
        }
    }

    var body: some View {
        NavigationStack {
            Map(position: $position) { mapContent }
            .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll))
            .mapControls { MapUserLocationButton(); MapCompass(); MapScaleView() }
            .safeAreaInset(edge: .top) {
                VStack(spacing: 8) {
                    MeetKindBar(selection: Binding(get: { kind }, set: { kindRaw = $0?.rawValue ?? "" }))
                    HStack {
                        Toggle(isOn: $onlyNow) { Label("Happening now", systemImage: "dot.radiowaves.left.and.right") }
                            .toggleStyle(.button).controlSize(.small)
                            .accessibilityIdentifier("meetsMapNow")
                        Spacer()
                        Text("\(items.count) spot\(items.count == 1 ? "" : "s")").font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 16)
                }
                .padding(.vertical, 8)
                .background(.bar)
            }
            .safeAreaInset(edge: .bottom) { legend }
            .navigationTitle("Live meet map")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() }.accessibilityIdentifier("meetsMapDone") }
            }
            .sheet(item: $picked) { m in
                NavigationStack { MeetDetailView(meet: m, model: model) }
                    .presentationDetents([.medium, .large])
            }
            .sheet(item: $pickedEvent) { o in
                NavigationStack { ShowDetailView(occurrence: o, store: .shared) }
                    .presentationDetents([.medium, .large])
            }
            .task { await model.load() }
        }
    }

    @MapContentBuilder
    private var mapContent: some MapContent {
        UserAnnotation()
        ForEach(items) { item in venueAnnotation(item.meet, item.live) }
        ForEach(looseEvents) { o in eventAnnotation(o) }
    }

    private func venueAnnotation(_ m: Meet, _ live: MeetLive?) -> some MapContent {
        Annotation(m.name, coordinate: m.coordinate, anchor: .center) {
            Button { picked = m } label: { pin(m, live) }
                .buttonStyle(.plain)
                .accessibilityLabel(Self.spoken(m, live))
        }
        .annotationTitles(.hidden)
    }

    private func eventAnnotation(_ o: ShowOccurrence) -> some MapContent {
        Annotation(o.show.name, coordinate: o.show.coordinate, anchor: .center) {
            Button { pickedEvent = o } label: { KindDot(kind: MeetKind(o.show.kind), size: 28, ring: .orange) }
                .buttonStyle(.plain)
        }
        .annotationTitles(.hidden)
    }

    private static func spoken(_ m: Meet, _ live: MeetLive?) -> String {
        let kinds: String = m.types.map(\.title).joined(separator: ", ")
        let now: String = live.map { ", " + $0.label.lowercased() } ?? ""
        return m.name + ", " + kinds + now
    }

    private func pin(_ m: Meet, _ live: MeetLive?) -> some View {
        let ring: Color? = live.map {
            switch $0 {
            case .reportedOn: .green
            case .reported(let r): r.color
            case .event: .orange
            case .usual: .teal
            }
        }
        return VStack(spacing: 2) {
            KindDot(kind: m.primary, size: live?.isHappening == true ? 34 : 28, ring: ring)
            if let live, live.isHappening {
                Text(live.label).font(Theme.instrument(9, weight: .bold)).foregroundStyle(.white)
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(ring ?? .green, in: Capsule())
            }
        }
    }

    private var legend: some View {
        HStack(spacing: 14) {
            legendItem(.green, "Reported on")
            legendItem(.orange, "Event today")
            legendItem(.teal, "Usual time")
        }
        .font(.caption2)
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(.bar, in: Capsule())
        .padding(.bottom, 8)
    }

    private func legendItem(_ c: Color, _ t: String) -> some View {
        HStack(spacing: 5) { Circle().stroke(c, lineWidth: 3).frame(width: 12, height: 12); Text(t) }
    }

    /// Calendar events at a venue in the next 90 days.
    @MainActor
    static func upcoming(at meet: Meet, from now: Date = Date()) -> [ShowOccurrence] {
        let here = CLLocation(latitude: meet.lat, longitude: meet.lng)
        return ShowStore.shared.upcoming(from: now, days: 90).filter {
            here.distance(from: CLLocation(latitude: $0.show.lat, longitude: $0.show.lng)) <= Double(meet.radius_m) + 500
        }
    }
}
