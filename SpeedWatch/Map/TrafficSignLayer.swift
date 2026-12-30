import MapKit
import Observation
import SwiftUI

/// A kind of sign or signal people can switch on for the Drive map.
/// `allway` and `partstop` are intersections, not single signs: the source says
/// how the crossing works, not where each post stands.
enum TrafficSignType: String, CaseIterable, Identifiable {
    case stop, allway, partstop, yield, light, pedsignal, hawk, beacon, warning, radar, calming
    var id: Self { self }

    var title: String {
        switch self {
        case .stop: "Stop signs"
        case .allway: "All-way stops"
        case .partstop: "1, 2 and 3-way stops"
        case .yield: "Yield signs"
        case .light: "Traffic lights"
        case .pedsignal: "Pedestrian signals"
        case .hawk: "HAWK crossings"
        case .beacon: "Flashing beacons"
        case .warning: "Warning signs"
        case .radar: "Your-speed signs"
        case .calming: "Speed bumps"
        }
    }

    /// What VoiceOver calls one pin.
    var one: String {
        switch self {
        case .stop: "Stop sign"
        case .allway: "All-way stop"
        case .partstop: "Intersection where some streets stop"
        case .yield: "Yield sign"
        case .light: "Traffic light"
        case .pedsignal: "Pedestrian signal"
        case .hawk: "HAWK crossing"
        case .beacon: "Flashing beacon"
        case .warning: "Warning sign"
        case .radar: "Your-speed sign"
        case .calming: "Speed bump"
        }
    }

    /// Two records of one type this close are the same thing listed twice.
    var sameWithin: Double { self == .light ? LightWatcher.sameLight : 15 }

    /// The lists built into the app: `controls.<type>.gov.bin` from governments and
    /// `controls.<type>.osm.bin` from OpenStreetMap, in the layout of tools/stops/README.md.
    /// Kept apart because their licenses differ.
    func file(_ source: String, in bundle: Bundle = .main) -> StopSignMap? {
        let name = "controls.\(rawValue).\(source)"
        guard bundle.url(forResource: name, withExtension: "bin") != nil else { return nil }
        let map = StopSignMap.bundled(name)
        return map.count > 0 ? map : nil
    }
}

/// Which signs are in view, looked up in files inside the app, so no position is sent.
/// Only what's on screen becomes a pin, and never more than `most`: a map full of
/// overlays once used up an iPhone's memory (see DriveHeat).
@MainActor
@Observable
final class TrafficSignLayer {
    struct Pin: Identifiable, Equatable {
        let type: TrafficSignType
        let sign: StopSign
        var id: String { "\(type.rawValue) \(Int((sign.lat * 1e5).rounded())),\(Int((sign.lng * 1e5).rounded()))" }
        var coordinate: CLLocationCoordinate2D { .init(latitude: sign.lat, longitude: sign.lng) }
    }
    enum Status: Equatable { case off, showing, zoomIn, noneHere }
    typealias Lookup = (_ lat: ClosedRange<Double>, _ lng: ClosedRange<Double>, _ limit: Int) -> [StopSign]?

    nonisolated static let most = 250
    /// About 3 miles top to bottom. Wider than this the pins would cover the streets.
    nonisolated static let widest = 0.045
    /// How far around the car to look during navigation, in metres.
    nonisolated static let guidanceReach = 1200.0
    nonisolated static let mostGuiding = 120

    private(set) var pins: [Pin] = [] {
        didSet {
            #if DEBUG
            if let log = Self.testLog {
                log.seekToEndOfFile()
                log.write(Data("\(Int(Date().timeIntervalSince1970)) \(pins.count)\n".utf8))
            }
            #endif
        }
    }
    #if DEBUG
    /// `-SWSignLog YES`: how many pins the map was given and when, for the memory test
    /// (the simulator can write to the Mac's /tmp).
    @ObservationIgnored private static let testLog: FileHandle? = {
        let path = "/tmp/curvecrew-signs.txt"
        guard UserDefaults.standard.bool(forKey: "SWSignLog") else { return nil }
        FileManager.default.createFile(atPath: path, contents: nil)
        return FileHandle(forWritingAtPath: path)
    }()
    #endif
    private(set) var status = Status.off
    /// Types with records in this version of the app; only these get a switch.
    let types: [TrafficSignType]

    private let lookups: [TrafficSignType: [Lookup]]
    private let defaults: UserDefaults
    private static let onKey = "layerSigns", shownKey = "signTypesShown"
    @ObservationIgnored private var lastCar: (lat: Double, lng: Double)?

    var isOn: Bool { didSet { defaults.set(isOn, forKey: Self.onKey) } }
    private(set) var shown: Set<TrafficSignType> {
        didSet { defaults.set(shown.map(\.rawValue).sorted(), forKey: Self.shownKey) }
    }

    init(lookups: [TrafficSignType: [Lookup]], defaults: UserDefaults = .standard) {
        self.lookups = lookups
        self.defaults = defaults
        types = TrafficSignType.allCases.filter { !(lookups[$0] ?? []).isEmpty }
        isOn = defaults.bool(forKey: Self.onKey)
        shown = defaults.stringArray(forKey: Self.shownKey).map { Set($0.compactMap(TrafficSignType.init)) }
            ?? [.stop, .yield, .light]
    }

    convenience init() {
        // Best list first: governments, then the maps the private driving stats use
        // (they know directions), then the rest of OpenStreetMap.
        var all: [TrafficSignType: [Lookup]] = [:]
        for t in TrafficSignType.allCases {
            let look: (StopSignMap) -> Lookup = { f in { f.signs(lat: $0, lng: $1, limit: $2) } }
            all[t] = t.file("gov").map { [look($0)] } ?? []
            if t == .stop { all[t]?.append { StopSignMap.shared.signs(lat: $0, lng: $1, limit: $2) } }
            if t == .light { all[t]?.append { SignalMap.shared.lights(lat: $0, lng: $1, limit: $2) } }
            if let osm = t.file("osm") { all[t]?.append(look(osm)) }
        }
        self.init(lookups: all)
    }

    func isShown(_ t: TrafficSignType) -> Bool { shown.contains(t) }
    func set(_ t: TrafficSignType, shown on: Bool) { if on { shown.insert(t) } else { shown.remove(t) } }
    func showAll() { shown = Set(types) }
    func showNone() { shown = [] }

    /// After panning or zooming, or a change of switches.
    func update(region r: MKCoordinateRegion?) {
        lastCar = nil
        guard isOn else { return clear(.off) }
        guard let r else { return }
        guard r.span.latitudeDelta <= Self.widest,
              let found = find(lat: r.center.latitude, lng: r.center.longitude,
                               dLat: r.span.latitudeDelta * 0.55, dLng: r.span.longitudeDelta * 0.55, limit: Self.most)
        else { return clear(.zoomIn) }
        show(found)
    }

    /// While the map follows the car: what's around it, refreshed every 200 m.
    func update(lat: Double, lng: Double) {
        guard isOn else { return clear(.off) }
        if let c = lastCar, TripRecorder.metres(c.lat, c.lng, lat, lng) < 200 { return }
        let dLat = Self.guidanceReach / 111_195, dLng = dLat / max(0.2, cos(lat * .pi / 180))
        let near = (find(lat: lat, lng: lng, dLat: dLat, dLng: dLng, limit: 2000) ?? [])
            .map { ($0, TripRecorder.metres(lat, lng, $0.sign.lat, $0.sign.lng)) }
            .sorted { $0.1 < $1.1 }
        show(near.prefix(Self.mostGuiding).map(\.0))
        lastCar = (lat, lng)
    }

    private func clear(_ s: Status) {
        if !pins.isEmpty { pins = [] }
        if status != s { status = s }
        lastCar = nil
    }

    private func show(_ found: [Pin]) {
        if found != pins { pins = found }
        let s: Status = found.isEmpty && types.contains(where: shown.contains) ? .noneHere : .showing
        if status != s { status = s }
    }

    /// nil when there are more than `limit`.
    private func find(lat: Double, lng: Double, dLat: Double, dLng: Double, limit: Int) -> [Pin]? {
        var out: [Pin] = []
        for t in types where shown.contains(t) {
            var own: [StopSign] = []
            for look in lookups[t] ?? [] {
                // Room for stacked records, merged below.
                guard let some = look((lat - dLat)...(lat + dLat), (lng - dLng)...(lng + dLng), limit * 4) else { return nil }
                // The first list wins. Within one list nothing is dropped.
                let before = own
                own += some.filter { s in !before.contains { Self.same($0, s, t) } }
            }
            // San Francisco lists every approach of a junction at its middle: one pin per spot.
            var spots = Set<String>()
            out += own.map { Pin(type: t, sign: $0) }.filter { spots.insert($0.id).inserted }
            guard out.count <= limit else { return nil }
        }
        return out
    }

    /// Whether records from two lists are the same thing. Stop signs on different
    /// corners are close together, so their directions count too; 0 can mean unknown.
    private static func same(_ a: StopSign, _ b: StopSign, _ t: TrafficSignType) -> Bool {
        let d = TripRecorder.metres(a.lat, a.lng, b.lat, b.lng)
        guard t == .stop else { return d < t.sameWithin }
        if a.heading == 0 || b.heading == 0 { return d < t.sameWithin }
        // A record at the middle of the junction can be this far from the post.
        return d < 25 && StopWatcher.angle(a.heading, b.heading) <= StopWatcher.maxAngle
    }
}

/// The pins. Each is one small picture shared by all pins of its type.
struct TrafficSignPins: MapContent {
    let pins: [TrafficSignLayer.Pin]

    var body: some MapContent {
        ForEach(pins) { p in
            Annotation(p.type.one, coordinate: p.coordinate, anchor: .center) {
                Image(uiImage: TrafficSignArt.image(p.type))
                    .allowsHitTesting(false)       // places and camera pins underneath stay tappable
                    .accessibilityElement()
                    .accessibilityLabel(p.type.one)
                    .accessibilityIdentifier("signPin-\(p.type.rawValue)")
            }
            .annotationTitles(.hidden)
        }
    }
}

/// Tells why no signs show, right on the map. Tapping "Zoom in" does it.
struct TrafficSignHint: View {
    let status: TrafficSignLayer.Status
    var zoomIn: () -> Void

    var body: some View {
        switch status {
        case .zoomIn:
            Button(action: zoomIn) { pill("Zoom in to see signs", "plus.magnifyingglass") }
                .buttonStyle(.plain)
                .accessibilityIdentifier("signsZoomIn")
        case .noneHere:
            pill("No signs on our map here", "questionmark.circle")
        case .off, .showing:
            EmptyView()
        }
    }

    private func pill(_ text: String, _ icon: String) -> some View {
        Label(text, systemImage: icon)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(.ultraThinMaterial, in: Capsule())
    }
}

/// Layers > Traffic signs: pick exactly which types to see.
struct TrafficSignPicker: View {
    let layer: TrafficSignLayer

    var body: some View {
        Form {
            Section {
                ForEach(layer.types) { t in
                    Toggle(isOn: Binding(get: { layer.isShown(t) }, set: { layer.set(t, shown: $0) })) {
                        Label { Text(t.title) } icon: { Image(uiImage: TrafficSignArt.image(t)) }
                    }
                    .accessibilityIdentifier("signType-\(t.rawValue)")
                }
            } header: {
                HStack {
                    Text("Show on the map")
                    Spacer()
                    Button("All") { layer.showAll() }.accessibilityIdentifier("signsAll")
                    Button("None") { layer.showNone() }.padding(.leading, 12).accessibilityIdentifier("signsNone")
                }
                .font(.caption)
            } footer: {
                Text("Signs appear once you zoom in to a neighborhood. Many are missing, and some may have changed, so always follow the real ones.")
            }
        }
        .appBackground()
        .navigationTitle("Traffic signs")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Small pictures of the signs, drawn once.
@MainActor
enum TrafficSignArt {
    private static var cache: [TrafficSignType: UIImage] = [:]
    static let size = CGSize(width: 22, height: 22)

    static func image(_ t: TrafficSignType) -> UIImage {
        if let i = cache[t] { return i }
        let i = UIGraphicsImageRenderer(size: size).image { _ in draw(t) }
            .withRenderingMode(.alwaysOriginal)
        cache[t] = i
        return i
    }

    private static let red = UIColor(red: 0.76, green: 0.07, blue: 0.12, alpha: 1)
    private static let yellow = UIColor(red: 1, green: 0.80, blue: 0, alpha: 1)

    private static func draw(_ t: TrafficSignType) {
        let box = CGRect(origin: .zero, size: size).insetBy(dx: 1.5, dy: 1.5)
        switch t {
        case .stop:
            plate(octagon(box), fill: red, edge: .white); text("STOP", 6, .white)
        case .allway:
            plate(octagon(box), fill: red, edge: .white); text("ALL", 7.5, .white)
        case .partstop:
            plate(octagon(box), fill: .white, edge: red); text("STOP", 5.5, red)
        case .yield:
            let p = UIBezierPath()
            p.move(to: CGPoint(x: box.minX, y: box.minY + 1))
            p.addLine(to: CGPoint(x: box.maxX, y: box.minY + 1))
            p.addLine(to: CGPoint(x: box.midX, y: box.maxY))
            p.close()
            plate(p, fill: .white, edge: red, width: 3)
        case .light:
            housing(CGRect(x: 6.5, y: 1, width: 9, height: 20))
            dot(11, 5, .systemRed); dot(11, 11, yellow); dot(11, 17, .systemGreen)
        case .hawk:
            housing(CGRect(x: 3, y: 4, width: 16, height: 14))
            dot(7.5, 8.5, .systemRed); dot(14.5, 8.5, .systemRed); dot(11, 14, yellow)
        case .pedsignal:
            housing(CGRect(x: 3, y: 2, width: 16, height: 18))
            symbol("figure.walk", 11, .white)
        case .beacon:
            housing(CGRect(x: 4, y: 4, width: 14, height: 14))
            dot(11, 11, yellow, radius: 4.5)
        case .warning:
            plate(diamond(box), fill: yellow, edge: .black, width: 1.2); text("!", 12, .black)
        case .radar:
            plate(UIBezierPath(roundedRect: box.insetBy(dx: 0, dy: 3), cornerRadius: 2), fill: .white, edge: .black, width: 1.2)
            text("MPH", 7, .black)
        case .calming:
            plate(diamond(box), fill: yellow, edge: .black, width: 1.2)
            let hump = UIBezierPath(arcCenter: CGPoint(x: 11, y: 14), radius: 4.5, startAngle: .pi, endAngle: 0, clockwise: true)
            hump.close(); UIColor.black.setFill(); hump.fill()
        }
    }

    private static func plate(_ p: UIBezierPath, fill: UIColor, edge: UIColor, width: CGFloat = 1.5) {
        fill.setFill(); p.fill()
        edge.setStroke(); p.lineWidth = width; p.lineJoinStyle = .round; p.stroke()
    }

    private static func housing(_ r: CGRect) {
        plate(UIBezierPath(roundedRect: r, cornerRadius: 3), fill: UIColor(white: 0.12, alpha: 1), edge: .white, width: 1)
    }

    private static func dot(_ x: CGFloat, _ y: CGFloat, _ c: UIColor, radius: CGFloat = 2.3) {
        c.setFill()
        UIBezierPath(ovalIn: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)).fill()
    }

    private static func octagon(_ r: CGRect) -> UIBezierPath {
        let p = UIBezierPath()
        for i in 0..<8 {
            let a = (Double(i) + 0.5) * .pi / 4
            let q = CGPoint(x: r.midX + r.width / 2 * 1.05 * cos(a), y: r.midY + r.height / 2 * 1.05 * sin(a))
            if i == 0 { p.move(to: q) } else { p.addLine(to: q) }
        }
        p.close()
        return p
    }

    private static func diamond(_ r: CGRect) -> UIBezierPath {
        let p = UIBezierPath()
        p.move(to: CGPoint(x: r.midX, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX, y: r.midY))
        p.addLine(to: CGPoint(x: r.midX, y: r.maxY)); p.addLine(to: CGPoint(x: r.minX, y: r.midY))
        p.close()
        return p
    }

    private static func text(_ s: String, _ points: CGFloat, _ c: UIColor) {
        let a = NSAttributedString(string: s, attributes: [.font: UIFont.systemFont(ofSize: points, weight: .heavy), .foregroundColor: c])
        let z = a.size()
        a.draw(at: CGPoint(x: (size.width - z.width) / 2, y: (size.height - z.height) / 2))
    }

    private static func symbol(_ name: String, _ points: CGFloat, _ c: UIColor) {
        guard let i = UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: points, weight: .bold))?
            .withTintColor(c, renderingMode: .alwaysOriginal) else { return }
        i.draw(at: CGPoint(x: (size.width - i.size.width) / 2, y: (size.height - i.size.height) / 2))
    }
}
