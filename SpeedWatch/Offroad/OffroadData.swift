import CoreLocation
import Foundation

// MARK: - Vehicles and tiers

/// Off-road vehicle categories, each tied to the MVUM column that says whether
/// the land manager allows that class on a route.
enum OffroadVehicle: String, CaseIterable, Identifiable, Codable {
    case dirtbike, atv, sxs, stock4x4, modified4x4, fullsize, car
    var id: Self { self }

    var title: String {
        switch self {
        case .dirtbike: "Dirt bike"
        case .atv: "ATV"
        case .sxs: "Side-by-side"
        case .stock4x4: "Stock 4x4"
        case .modified4x4: "Modified 4x4"
        case .fullsize: "Full-size truck"
        case .car: "2WD car"
        }
    }

    var icon: String {
        switch self {
        case .dirtbike: "figure.outdoor.cycle"
        case .atv, .sxs: "car.top.radiowaves.rear.right"
        case .stock4x4, .modified4x4: "truck.pickup.side.fill"
        case .fullsize: "box.truck.fill"
        case .car: "car.side.fill"
        }
    }

    /// MVUM columns that, when open, allow this vehicle. Trails use the OHV
    /// columns; roads use the highway-vehicle ones.
    var columns: [String] {
        switch self {
        case .dirtbike: ["motorcycle"]
        case .atv: ["atv"]
        case .sxs: ["other_ohv_gt50inches", "fourwd_gt50inches"]
        case .stock4x4, .modified4x4: ["highclearancevehicle", "fourwd_gt50inches"]
        case .fullsize: ["truck", "highclearancevehicle"]
        case .car: ["passengervehicle"]
        }
    }

    /// Mapped grade (%) above which a route is Yellow / Red for this vehicle.
    var gradeLimits: (yellow: Double, red: Double) {
        switch self {
        case .dirtbike: (20, 30)
        case .atv, .sxs: (18, 28)
        case .stock4x4: (15, 25)
        case .modified4x4: (20, 30)
        case .fullsize: (12, 20)
        case .car: (10, 15)
        }
    }

    /// Lowest Forest Service maintenance level shown at all (1 = high-clearance only, 5 = paved).
    var minMaintenance: Int {
        switch self {
        case .car: 3
        case .fullsize: 2
        default: 1
        }
    }

    /// Trails (as opposed to roads) can carry this vehicle.
    var usesTrails: Bool { self != .fullsize && self != .car }
}

enum OffroadTier: Int, CaseIterable, Comparable, Codable {
    case green, yellow, red
    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    var title: String { switch self { case .green: "Green"; case .yellow: "Yellow"; case .red: "Red" } }
    var meaning: String {
        switch self {
        case .green: "Legal and well known"
        case .yellow: "Legal, less certain"
        case .red: "Legal, into the unknown"
        }
    }
}

// MARK: - A route from MVUM / BLM

struct OffroadRoute: Identifiable, Hashable {
    enum Kind: String, Codable { case road, trail }
    var id: String
    var name: String
    var kind: Kind
    var coordinates: [CLLocationCoordinate2D]
    /// Lowercased MVUM attribute table (values as strings).
    var attributes: [String: String]
    var source: String

    static func == (a: Self, b: Self) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }

    var maintenanceLevel: Int? {
        // "2 - HIGH CLEARANCE VEHICLES" → 2
        attributes["operationalmaintlevel"].flatMap { Int($0.prefix { $0.isNumber }) }
    }
    var surface: String? { attributes["surfacetype"].flatMap { $0.isEmpty ? nil : $0.capitalized } }
    var seasonal: Bool { (attributes["seasonal"] ?? "").lowercased().contains("seasonal") }

    var lengthM: Double {
        guard coordinates.count > 1 else { return 0 }
        var m = 0.0
        for i in 1..<coordinates.count {
            m += CLLocation(latitude: coordinates[i - 1].latitude, longitude: coordinates[i - 1].longitude)
                .distance(from: CLLocation(latitude: coordinates[i].latitude, longitude: coordinates[i].longitude))
        }
        return m
    }
}

/// Green / Yellow / Red, with the reasons, or nil when the route isn't legal
/// for the vehicle today. Pure, so it can be tested.
enum OffroadTiering {
    struct Result: Equatable {
        var tier: OffroadTier
        var reasons: [String]
        var openToday: Bool
        var datesOpen: String?
    }

    /// True when a column value means "allowed" (MVUM uses "open"; blanks and "closed" mean not).
    static func allows(_ v: String?) -> Bool {
        guard let v = v?.trimmingCharacters(in: .whitespaces).lowercased(), !v.isEmpty else { return false }
        return !["closed", "no", "n", "null", "0", "false"].contains(v)
    }

    /// "05/15-10/31" (or several, comma-separated). True when `date` falls in one range.
    /// Unreadable text counts as open; ranges may wrap past New Year.
    static func isOpen(_ dates: String?, on date: Date, calendar: Calendar = .current) -> Bool {
        guard let dates, !dates.isEmpty else { return true }
        let md = calendar.component(.month, from: date) * 100 + calendar.component(.day, from: date)
        var parsedAny = false
        for part in dates.split(separator: ",") {
            let ends = part.split(separator: "-").map { $0.trimmingCharacters(in: .whitespaces) }
            guard ends.count == 2, let a = monthDay(ends[0]), let b = monthDay(ends[1]) else { continue }
            parsedAny = true
            if a <= b ? (md >= a && md <= b) : (md >= a || md <= b) { return true }
        }
        return !parsedAny
    }

    /// Days until the range containing `date` closes (nil if not in one).
    static func daysToClose(_ dates: String?, on date: Date, calendar: Calendar = .current) -> Int? {
        guard let dates else { return nil }
        let year = calendar.component(.year, from: date)
        for part in dates.split(separator: ",") {
            let ends = part.split(separator: "-").map { $0.trimmingCharacters(in: .whitespaces) }
            guard ends.count == 2, let b = monthDay(ends[1]), isOpen(String(part), on: date, calendar: calendar) else { continue }
            var end = calendar.date(from: DateComponents(year: year, month: b / 100, day: b % 100)) ?? date
            if end < calendar.startOfDay(for: date) { end = calendar.date(byAdding: .year, value: 1, to: end) ?? end }
            if b == 1231 { return nil }       // open through the year's end
            return calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: end).day
        }
        return nil
    }

    private static func monthDay(_ s: String) -> Int? {
        let p = s.split(separator: "/")
        guard p.count >= 2, let m = Int(p[0]), let d = Int(p[1]), (1...12).contains(m), (1...31).contains(d) else { return nil }
        return m * 100 + d
    }

    static func classify(_ r: OffroadRoute, vehicle v: OffroadVehicle, on date: Date = Date(),
                         maxGradePct: Double? = nil, calendar: Calendar = .current) -> Result? {
        if r.kind == .trail && !v.usesTrails { return nil }
        guard let col = v.columns.first(where: { allows(r.attributes[$0]) }) else { return nil }
        if let m = r.maintenanceLevel, m < v.minMaintenance { return nil }
        let dates = r.attributes[col + "_datesopen"]
        let open = isOpen(dates, on: date, calendar: calendar)
        var tier = OffroadTier.green
        var why: [String] = []
        func bump(_ t: OffroadTier, _ reason: String) { tier = max(tier, t); why.append(reason) }

        if !open { bump(.yellow, "Closed today for the season (open \(dates ?? "?"))") }
        if let d = daysToClose(dates, on: date, calendar: calendar), d <= 14 { bump(.yellow, "Season closes in \(d) days") }
        if let m = r.maintenanceLevel {
            if m == 1 { bump(.yellow, "Maintenance level 1: not maintained for regular traffic") }
            if m == 2 && (v == .fullsize || v == .stock4x4) { bump(.yellow, "High-clearance road (level 2)") }
        } else if r.kind == .road {
            bump(.yellow, "Maintenance level not published")
        }
        if r.kind == .trail { bump(.yellow, "Trail, not a road: narrower and rougher") }
        if v == .fullsize && r.attributes["truck"].map(allows) != true {
            bump(.red, "Width, turning space and clearance for full-size trucks not published")
        }
        if let g = maxGradePct {
            let lim = v.gradeLimits
            if g >= lim.red { bump(.red, String(format: "Max mapped grade %.0f%%", g)) }
            else if g >= lim.yellow { bump(.yellow, String(format: "Max mapped grade %.0f%%", g)) }
        }
        if r.lengthM > 16_000 && (r.maintenanceLevel ?? 1) <= 2 {
            bump(.red, "Long, low-maintenance route: carry recovery gear and tell someone your plan")
        }
        if why.isEmpty { why.append("Designated for \(v.title.lowercased())s and open today") }
        return Result(tier: tier, reasons: why, openToday: open, datesOpen: dates)
    }

    /// Steepest grade (%) between consecutive samples of a line with elevations.
    static func maxGrade(_ coords: [CLLocationCoordinate2D], elevations: [Double], minRunM: Double = 60) -> Double? {
        guard coords.count == elevations.count, coords.count > 1 else { return nil }
        var best = 0.0
        for i in 1..<coords.count {
            let run = CLLocation(latitude: coords[i - 1].latitude, longitude: coords[i - 1].longitude)
                .distance(from: CLLocation(latitude: coords[i].latitude, longitude: coords[i].longitude))
            guard run >= minRunM else { continue }
            best = max(best, abs(elevations[i] - elevations[i - 1]) / run * 100)
        }
        return best
    }
}

// MARK: - GeoJSON from the federal ArcGIS services

enum OffroadGeoJSON {
    /// Parses an ArcGIS `f=geojson` response of lines into routes.
    static func routes(from data: Data, kind: OffroadRoute.Kind, source: String) -> [OffroadRoute] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let feats = root["features"] as? [[String: Any]] else { return [] }
        var out: [OffroadRoute] = []
        for (n, f) in feats.enumerated() {
            guard let g = f["geometry"] as? [String: Any], let type = g["type"] as? String else { continue }
            var attrs: [String: String] = [:]
            for (k, v) in (f["properties"] as? [String: Any]) ?? [:] {
                if v is NSNull { continue }
                attrs[k.lowercased()] = "\(v)"
            }
            let name = attrs["name"] ?? attrs["id"].map { "Route \($0)" } ?? "Unnamed route"
            let base = attrs["objectid"] ?? attrs["id"] ?? "\(n)"
            var lines: [[[Double]]] = []
            if type == "LineString", let c = g["coordinates"] as? [[Double]] { lines = [c] }
            if type == "MultiLineString", let c = g["coordinates"] as? [[[Double]]] { lines = c }
            for (i, l) in lines.enumerated() where l.count > 1 {
                let coords = l.compactMap { $0.count >= 2 ? CLLocationCoordinate2D(latitude: $0[1], longitude: $0[0]) : nil }
                out.append(OffroadRoute(id: "\(source)-\(kind.rawValue)-\(base)-\(i)", name: name.capitalized, kind: kind,
                                        coordinates: coords, attributes: attrs, source: source))
            }
        }
        return out
    }

    struct Area: Identifiable, Hashable {
        var id: String
        var name: String
        /// Open, Limited, Closed or Undesignated.
        var designation: String
        var rings: [[CLLocationCoordinate2D]]
        static func == (a: Self, b: Self) -> Bool { a.id == b.id }
        func hash(into h: inout Hasher) { h.combine(id) }
    }

    static let designations = ["open", "limited", "closed", "undesignated"]

    /// BLM OHV designation polygons. The designation is whichever text field holds one of the four values.
    static func areas(from data: Data) -> [Area] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let feats = root["features"] as? [[String: Any]] else { return [] }
        var out: [Area] = []
        for (n, f) in feats.enumerated() {
            guard let g = f["geometry"] as? [String: Any], let type = g["type"] as? String else { continue }
            let props = (f["properties"] as? [String: Any]) ?? [:]
            let des = props.values.compactMap { $0 as? String }.first { designations.contains($0.lowercased()) } ?? "Undesignated"
            let name = props.first { $0.key.lowercased().contains("name") }.flatMap { $0.value as? String } ?? "BLM area"
            var polys: [[[[Double]]]] = []
            if type == "Polygon", let c = g["coordinates"] as? [[[Double]]] { polys = [c] }
            if type == "MultiPolygon", let c = g["coordinates"] as? [[[[Double]]]] { polys = c }
            let rings = polys.compactMap { $0.first }.map { r in r.compactMap { $0.count >= 2 ? CLLocationCoordinate2D(latitude: $0[1], longitude: $0[0]) : nil } }
            out.append(Area(id: "blm-\(n)", name: name, designation: des.capitalized, rings: rings))
        }
        return out
    }
}
