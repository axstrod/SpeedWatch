import MapKit
import SwiftUI

/// A bridge, express lane or toll road in California that takes FasTrak.
struct TollFacility: Decodable, Identifiable, Equatable {
    enum Kind: String, Decodable { case bridge, express, road }

    let id: String
    let kind: Kind
    let name: String
    let road: String
    /// Which way and from where to where.
    let `where`: String
    /// Nil when the operator doesn't publish them.
    let hours: String?
    /// Fixed prices, named in `TollMap.schedules`. Nil when the price moves with traffic or distance.
    let schedule: String?
    let rules: [String]
    let tag: String
    let source: URL
    let badges: [[Double]]
    let lines: [[[Double]]]

    var badgeSpots: [CLLocationCoordinate2D] { badges.map(Self.coordinate) }
    var paths: [[CLLocationCoordinate2D]] { lines.map { $0.map(Self.coordinate) } }
    private static func coordinate(_ p: [Double]) -> CLLocationCoordinate2D { .init(latitude: p[0], longitude: p[1]) }
}

/// What a car or motorcycle with two axles pays to cross, by start date.
struct TollSchedule: Decodable, Equatable {
    struct Step: Decodable, Equatable {
        let from: String            // 2027-01-01, a day in California
        let tag, plate, invoice, carpool: Double
    }
    /// The last day we know the price for.
    let until: String
    let steps: [Step]

    /// Nil before the first or after the last known price: better none than a wrong one.
    func price(on day: String) -> Step? { day > until ? nil : steps.last { $0.from <= day } }
    func next(after day: String) -> Step? { steps.first { $0.from > day } }
}

/// The toll list built into the app by tools/tolls, so no position is sent anywhere.
struct TollMap: Decodable {
    let checked: String
    let schedules: [String: TollSchedule]
    let facilities: [TollFacility]

    /// Read once, the first time the layer is on.
    static let shared: TollMap = load() ?? TollMap(checked: "", schedules: [:], facilities: [])

    static func load(from bundle: Bundle = .main) -> TollMap? {
        guard let url = bundle.url(forResource: "tolls.california", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(TollMap.self, from: data)
    }

    func schedule(of f: TollFacility) -> TollSchedule? { f.schedule.flatMap { schedules[$0] } }

    /// "$9" on a bridge, "$" where the sign at the entrance decides.
    func badge(for f: TollFacility, on day: String = Self.day()) -> String {
        schedule(of: f)?.price(on: day).map { Self.dollars($0.tag) } ?? "$"
    }

    private static let california = TimeZone(identifier: "America/Los_Angeles")!

    /// Today in California, as 2026-12-31. Tolls change there at midnight.
    static func day(_ date: Date = .now) -> String {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = california
        let d = c.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", d.year!, d.month!, d.day!)
    }

    static func dollars(_ v: Double) -> String {
        v == v.rounded() ? "$\(Int(v))" : String(format: "$%.2f", v)
    }

    /// "January 1, 2027"
    static func readable(_ day: String) -> String {
        let p = day.split(separator: "-").compactMap { Int($0) }
        guard p.count == 3, (1...12).contains(p[1]) else { return day }
        let months = ["January", "February", "March", "April", "May", "June", "July",
                      "August", "September", "October", "November", "December"]
        return "\(months[p[1] - 1]) \(p[2]), \(p[0])"
    }
}

/// Purple lines along the toll sections, with price badges that open the details.
struct TollLayer: MapContent {
    static let color = Color(red: 0.49, green: 0.23, blue: 0.75)
    let facilities: [TollFacility]
    let showBadges: Bool
    let onTap: @MainActor (TollFacility) -> Void

    var body: some MapContent {
        ForEach(facilities) { f in
            ForEach(Array(f.paths.enumerated()), id: \.offset) { _, line in
                MapPolyline(coordinates: line)
                    .stroke(Self.color.opacity(0.75), style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
            }
            if showBadges {
                ForEach(Array(f.badgeSpots.enumerated()), id: \.offset) { _, spot in
                    Annotation(f.name, coordinate: spot, anchor: .center) {
                        badge(f).onTapGesture { onTap(f) }
                    }
                    .annotationTitles(.hidden)
                }
            }
        }
    }

    private func badge(_ f: TollFacility) -> some View {
        let price = TollMap.shared.badge(for: f)
        return Text(price)
            .font(.system(size: 12, weight: .bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 7)
            .frame(minWidth: 26, minHeight: 24)
            .background(Self.color, in: Capsule())
            .overlay(Capsule().stroke(.white, lineWidth: 1.5))
            .padding(6)                       // easier to hit
            .contentShape(Rectangle())
            .accessibilityElement()
            .accessibilityLabel("Toll, \(f.name)")
            .accessibilityValue(price == "$" ? "price varies" : price)
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("toll-\(f.id)")
    }
}

/// What it costs, when, and for whom.
struct TollDetailSheet: View {
    let facility: TollFacility
    var map = TollMap.shared
    var today = TollMap.day()
    @Environment(\.dismiss) private var dismiss

    private var schedule: TollSchedule? { map.schedule(of: facility) }

    var body: some View {
        NavigationStack {
            List {
                Section(facility.road) {
                    Text(facility.where)
                    if let hours = facility.hours { LabeledContent("Toll hours") { Text(hours).multilineTextAlignment(.trailing) } }
                }
                Section { prices } header: { Text("Price") } footer: {
                    if schedule != nil { Text("For cars and motorcycles with two axles. Trailers and trucks pay more.") }
                }
                if !facility.rules.isEmpty {
                    Section(facility.kind == .bridge ? "Carpools" : "Who pays") {
                        ForEach(facility.rules, id: \.self) { Text($0) }
                    }
                }
                Section("FasTrak tag") { Text(facility.tag) }
                Section {
                    Link(destination: facility.source) { Label("Official toll page", systemImage: "safari") }
                } footer: {
                    Text("Checked \(TollMap.readable(map.checked)). Tolls and rules can change, so follow the signs. CurveCrew is not affiliated with FasTrak.")
                }
            }
            .appBackground()
            .navigationTitle(facility.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }

    @ViewBuilder
    private var prices: some View {
        if let schedule {
            if let now = schedule.price(on: today) {
                LabeledContent("FasTrak", value: TollMap.dollars(now.tag))
                LabeledContent("License plate account", value: TollMap.dollars(now.plate))
                LabeledContent("Bill by mail", value: TollMap.dollars(now.invoice))
                LabeledContent("Carpool", value: TollMap.dollars(now.carpool))
                if let next = schedule.next(after: today) {
                    Text("From \(TollMap.readable(next.from)): \(TollMap.dollars(next.tag)) with FasTrak, \(TollMap.dollars(next.invoice)) by mail.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            } else {
                Text("The price has probably changed since this version of the app. See the official page.")
            }
        } else if facility.kind == .express {
            Text("The price changes, and the sign at the entrance shows it. You pay the price you see when you enter.")
        } else {
            Text("It depends on where you get on and off, and how you pay. See the official page.")
        }
    }
}
