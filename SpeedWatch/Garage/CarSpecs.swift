import CoreLocation
import Foundation

/// What a car rolls on and how it sits: tires, wheels, suspension, clearance,
/// drivetrain and power. Stored on the Vehicle, local to the phone. Every field
/// is optional, so a half-filled sheet still ranks roads.
struct CarSpecs: Codable, Hashable {
    enum TireType: String, Codable, CaseIterable, Identifiable {
        case track, maxSummer, summer, allSeason, touring, winter, allTerrain, mudTerrain
        var id: Self { self }
        var title: String {
            switch self {
            case .track: "Track / semi-slick (R-compound)"
            case .maxSummer: "Max performance summer"
            case .summer: "Performance summer"
            case .allSeason: "All-season (incl. UHP)"
            case .touring: "Touring / grand touring"
            case .winter: "Winter / snow"
            case .allTerrain: "All-terrain"
            case .mudTerrain: "Mud-terrain"
            }
        }
        var short: String {
            switch self {
            case .track: "Semi-slicks"; case .maxSummer: "Max summers"; case .summer: "Summer tires"
            case .allSeason: "All-seasons"; case .touring: "Touring tires"; case .winter: "Winter tires"
            case .allTerrain: "All-terrains"; case .mudTerrain: "Mud-terrains"
            }
        }
        /// Dry-pavement grip, 0–1.
        var grip: Double {
            switch self {
            case .track: 1.0; case .maxSummer: 0.9; case .summer: 0.8; case .allSeason: 0.55
            case .touring: 0.45; case .winter: 0.35; case .allTerrain: 0.25; case .mudTerrain: 0.15
            }
        }
        /// Summer compounds and R-compounds go hard and slippery when the road is cold.
        var hatesCold: Bool { self == .track || self == .maxSummer || self == .summer }
        var offroad: Bool { self == .allTerrain || self == .mudTerrain }
    }

    /// The letter after the load index (…94W). Max sustained speed the tire is
    /// built for; in practice it tracks how much heat the tire takes before it goes soft.
    enum SpeedRating: String, Codable, CaseIterable, Identifiable {
        case Q, R, S, T, H, V, W, Y, Z
        var id: Self { self }
        var mph: Int {
            switch self { case .Q: 99; case .R: 106; case .S: 112; case .T: 118; case .H: 130; case .V: 149; case .W: 168; case .Y: 186; case .Z: 149 }
        }
        var title: String { self == .Z ? "Z / ZR (149+ mph)" : "\(rawValue) (\(mph) mph)" }
        var isLow: Bool { mph <= 118 }
        var isHigh: Bool { mph >= 149 }
    }

    enum Suspension: String, Codable, CaseIterable, Identifiable {
        case stock, sport, loweringSprings, coilovers, airRide, lifted
        var id: Self { self }
        var title: String {
            switch self {
            case .stock: "Stock"; case .sport: "Factory sport / M / Type R"; case .loweringSprings: "Lowering springs"
            case .coilovers: "Coilovers"; case .airRide: "Air ride (bags)"; case .lifted: "Lifted"
            }
        }
        /// Typical ground clearance (inches) when the owner hasn't measured it.
        var typicalClearanceIn: Double {
            switch self {
            case .stock: 5.5; case .sport: 5.0; case .loweringSprings: 4.5; case .coilovers: 4.0
            case .airRide: 4.5; case .lifted: 10
            }
        }
        var stiff: Bool { self == .coilovers || self == .sport || self == .loweringSprings }
    }

    enum Drivetrain: String, Codable, CaseIterable, Identifiable {
        case fwd, rwd, awd, fourWD
        var id: Self { self }
        var title: String { self == .fourWD ? "4WD" : rawValue.uppercased() }
    }

    var tireSize: String?
    var tireType: TireType?
    var speedRating: SpeedRating?
    /// UTQG treadwear number on the sidewall (lower = softer, grippier).
    var treadwear: Int?
    var rimIn: Double?
    var suspension: Suspension?
    var clearanceIn: Double?
    var drivetrain: Drivetrain?
    var hp: Int?
    var weightLb: Int?

    var isEmpty: Bool {
        (tireSize ?? "").isEmpty && tireType == nil && speedRating == nil && treadwear == nil && rimIn == nil
            && suspension == nil && clearanceIn == nil && drivetrain == nil && hp == nil && weightLb == nil
    }

    var parsedSize: TireSize? { tireSize.flatMap(TireSize.parse) }
    /// Rim diameter: typed in, or read off the tire size.
    var rim: Double? { rimIn ?? parsedSize?.rimIn }
    /// Sidewall height in inches, from the tire size.
    var sidewallIn: Double? { parsedSize?.sidewallIn }
    /// Tire type as typed, or a guess from the treadwear number.
    var effectiveTireType: TireType? {
        if let tireType { return tireType }
        guard let tw = treadwear else { return nil }
        switch tw { case ..<180: return .track; case ..<260: return .maxSummer; case ..<360: return .summer; default: return .allSeason }
    }
    /// Grip 0–1, nudged by treadwear when both are known.
    var grip: Double? {
        guard let t = effectiveTireType else { return nil }
        var g = t.grip
        if let tw = treadwear, tireType != nil { g += max(-0.1, min(0.1, Double(300 - tw) / 2000)) }
        return max(0, min(1, g))
    }
    var clearance: Double? { clearanceIn ?? suspension?.typicalClearanceIn }
    var lbPerHp: Double? {
        guard let hp, let weightLb, hp > 0, weightLb > 0 else { return nil }
        return Double(weightLb) / Double(hp)
    }

    /// Chips for the header: "245/40R18 · Max summer · W · Coilovers · 4.0 in".
    var summary: [String] {
        var s: [String] = []
        if let z = parsedSize { s.append(z.text) } else if let r = rim { s.append(String(format: "%.0f in wheels", r)) }
        if let t = effectiveTireType { s.append(t.short) }
        if let r = speedRating { s.append("\(r.rawValue)-rated") }
        if let tw = treadwear { s.append("TW \(tw)") }
        if let su = suspension, su != .stock { s.append(su.title) }
        if let c = clearanceIn { s.append(String(format: "%.1f in clearance", c)) }
        if let d = drivetrain { s.append(d.title) }
        if let p = lbPerHp { s.append(String(format: "%.1f lb/hp", p)) } else if let hp { s.append("\(hp) hp") }
        return s
    }
}

/// A tire size off the sidewall: 245/40R18, P225/45ZR17, LT265/70R17, 245/40-18.
struct TireSize: Hashable {
    var widthMM: Int
    var aspect: Int
    var rimIn: Double

    var sidewallIn: Double { Double(widthMM) * Double(aspect) / 100 / 25.4 }
    var diameterIn: Double { rimIn + 2 * sidewallIn }
    var text: String { "\(widthMM)/\(aspect)R\(rimIn.truncatingRemainder(dividingBy: 1) == 0 ? String(Int(rimIn)) : String(rimIn))" }

    static func parse(_ raw: String) -> TireSize? {
        let s = raw.uppercased().replacingOccurrences(of: " ", with: "")
        guard let m = s.range(of: #"(\d{3})/(\d{2})(Z?R|-|ZR|B|D)?(\d{2}(\.\d)?)"#, options: .regularExpression) else { return nil }
        let part = String(s[m])
        let nums = part.split(whereSeparator: { !($0.isNumber || $0 == ".") }).map(String.init)
        guard nums.count >= 3, let w = Int(nums[0]), let a = Int(nums[1]), let r = Double(nums[2]),
              (125...405).contains(w), (20...90).contains(a), (12...26).contains(r) else { return nil }
        return TireSize(widthMM: w, aspect: a, rimIn: r)
    }

    /// The speed letter from the service description after the size ("… 97W"),
    /// or Z for a ZR size with none.
    static func speedRating(in raw: String) -> CarSpecs.SpeedRating? {
        let s = raw.uppercased()
        if let m = s.range(of: #"\d{2}(\.\d)?\s*\(?\d{2,3}(/\d{2,3})?\s*\(?([QRSTHVWY])\)?"#, options: .regularExpression),
           let letter = s[m].last(where: { $0.isLetter }), let r = CarSpecs.SpeedRating(rawValue: String(letter)) {
            return r
        }
        return s.contains("ZR") ? .Z : nil
    }
}

// MARK: - Matching a car to roads

/// How well one road suits one car's setup, with the reasons in plain words.
struct CarRoadFit: Hashable {
    enum Verdict: String { case great, good, okay, poor
        var title: String {
            switch self { case .great: "Great fit"; case .good: "Good fit"; case .okay: "Okay"; case .poor: "Not for this setup" }
        }
    }
    var score: Double            // 0–100
    var pros: [String]
    var cons: [String]

    var verdict: Verdict {
        switch score { case 72...: .great; case 58..<72: .good; case 42..<58: .okay; default: .poor }
    }
}

/// Scores Bay Area roads for a car's tires, wheels, suspension and power.
/// Pure: the ratings and cautions come from bayarea.roads.json, the corner
/// counts and climb from the traced line.
enum CarRoadMatch {
    struct Traits {
        var rough = false, gravel = false, narrow = false, steep = false
        var coldDamp = false, cattle = false, ice = false

        init(_ r: AreaRoad) {
            let c = r.cautions.joined(separator: " | ").lowercased()
            func has(_ w: [String]) -> Bool { w.contains { c.contains($0) } }
            gravel = has(["gravel", "pavement ends", "unpaved", "dirt"])
            rough = gravel || has(["rough", "pothole", "slides", "rockfall", "fire damage", "broken"])
            narrow = has(["narrow", "one lane", "one car wide"])
            steep = has(["steep"])
            ice = has(["ice", "snow"])
            coldDamp = ice || has(["fog"]) || r.moods.contains(.redwoods)
            cattle = has(["cattle"])
        }
    }

    /// `month` (1–12) matters for summer tires: cold mornings Nov–Mar.
    static func fit(_ r: AreaRoad, shape: DriveShape?, specs: CarSpecs, kind: VehicleKind = .car, month: Int = Calendar.current.component(.month, from: Date())) -> CarRoadFit {
        let tr = Traits(r)
        var score = 50.0
        var pros: [(Double, String)] = [], cons: [(Double, String)] = []
        func add(_ v: Double, _ why: String) {
            score += v
            if v > 0 { pros.append((v, why)) } else if v < 0 { cons.append((-v, why)) }
        }
        let twisty = (Double(r.twisty) - 3) / 2          // −1…1
        let flow = (Double(r.flow) - 3) / 2
        let tightPerMile = shape?.tightPerMile ?? 0
        let winter = [11, 12, 1, 2, 3].contains(month)
        let tireName = specs.effectiveTireType?.short.lowercased() ?? "tires"

        // Grip vs corners.
        if let g = specs.grip {
            let v = twisty * (g - 0.5) * 30 + min(tightPerMile, 12) / 12 * (g - 0.5) * 10
            let corners = shape.map { String(format: "%.0f corners a mile", $0.cornersPerMile) } ?? "Corners back to back"
            if v >= 2 { add(v, "\(corners): your \(tireName) have the grip for it") }
            else if v <= -2 { add(v, "Lots of corners for \(tireName); expect them to squirm and push wide") }
            else { score += v }
            if let t = specs.effectiveTireType, t.hatesCold, tr.coldDamp {
                let pen = (t == .track ? 12.0 : 5.0) * (winter ? 1.5 : 1)
                add(-pen, t == .track
                    ? "Fog and shade keep this road cold and damp: semi-slicks never get up to temperature"
                    : "Often cold and damp\(winter ? " this time of year" : ""): \(tireName) lose grip below about 45°F")
            }
            if let t = specs.effectiveTireType, tr.ice, t == .winter { add(5, "Winter tires: ready for icy mornings up top") }
            if let t = specs.effectiveTireType, t.offroad, tr.gravel { add(7, "\(t.short) handle the gravel and broken sections") }
            if let t = specs.effectiveTireType, t == .track, tr.gravel { add(-8, "Loose gravel picks up in semi-slicks and chips the paint") }
        }

        // Speed rating: heat capacity on long fast sweepers.
        if let sr = specs.speedRating, flow > 0 {
            if sr.isHigh { add(flow * 5, "Long open bends suit your \(sr.rawValue)-rated tires, which stay firm when they heat up") }
            else if sr.isLow { add(-flow * 5, "Long sweepers: \(sr.rawValue)-rated tires get soft and vague when they heat up") }
        }

        // Clearance, lowered cars and low-profile tires. Motorcycles skip clearance.
        if kind == .car {
            if let c = specs.clearance {
                let who = specs.clearanceIn != nil ? String(format: "a car with %.1f in of clearance", c) : "a lowered car"
                if tr.rough, c < 5 { add(-(5 - c) * 7 - 5, "Rough pavement and dips will scrape \(who)") }
                if tr.gravel, c >= 7.5 { add(6, String(format: "%.0f in of clearance clears the gravel and ruts", c)) }
                if tr.cattle, c < 4.5 { add(-4, "Open range: cattle guards and crests can catch a lowered front lip") }
                if tr.steep, c < 4.5 { add(-4, "Very steep grade changes: watch the splitter at the transitions") }
                if tr.narrow, c >= 9 { add(-4, "Narrow and often one lane: tight for a lifted truck") }
            }
            if let sw = specs.sidewallIn {
                if tr.rough, sw < 4.0 { add(-7, String(format: "Only %.1f in of sidewall: potholes here can bend a rim", sw)) }
                else if tr.rough, sw >= 5.5 { add(3, String(format: "%.1f in of sidewall soaks up the broken pavement", sw)) }
            } else if let rim = specs.rim, tr.rough, rim >= 19 {
                add(-5, String(format: "%.0f in wheels on rough pavement: watch for potholes", rim))
            }
            if let su = specs.suspension, su.stiff, tr.rough, specs.clearanceIn == nil || (specs.clearance ?? 9) < 5 {
                add(-3, "Stiff \(su.title.lowercased()) will crash over the patched sections")
            }
            if specs.suspension == .airRide, tr.rough { add(2, "Air up before the rough parts") }
        }

        // Drivetrain.
        if let d = specs.drivetrain {
            if d == .awd || d == .fourWD {
                if tr.gravel || tr.ice { add(5, "\(d.title) keeps you hooked up on the loose and icy bits") }
                else if tr.steep { add(2, "\(d.title) helps on the steep pitches") }
            }
            if d == .rwd, let p = specs.lbPerHp, p < 9, tr.coldDamp, twisty > 0 {
                add(-4, "Lots of power to the rear on a road that's often damp: easy on the throttle out of the corners")
            }
        }

        // Power to weight.
        if let p = specs.lbPerHp {
            if p <= 9, flow > 0 { add(flow * 5, String(format: "%.1f lb/hp loves long open roads", p)) }
            if p <= 9, tr.narrow, twisty > 0.4 { add(-3, "Narrow and tight: you'll never use the power here") }
            if p >= 16, twisty > 0 { add(twisty * 5, "Light and modest power: a momentum car shines on tight roads") }
            if p >= 18, (shape?.climbFt ?? 0) > 1800 { add(-3, String(format: "A %.0f ft climb will feel slow at %.0f lb/hp", shape?.climbFt ?? 0, p)) }
        }

        // Motorcycles: gravel in corners is the big one.
        if kind == .motorcycle {
            if tr.gravel { add(-10, "Gravel in the corners: treacherous on two wheels") }
            if tr.cattle { add(-3, "Cattle and dung on the road") }
        }

        let top = { (xs: [(Double, String)]) in xs.sorted { $0.0 > $1.0 }.prefix(3).map { $0.1 } }
        return CarRoadFit(score: max(0, min(100, score)), pros: top(pros), cons: top(cons))
    }

    /// Every road, best match for this car first.
    @MainActor
    static func rank(_ catalog: BayAreaRoads, specs: CarSpecs, kind: VehicleKind = .car, mood: RoadMood? = nil, near: CLLocationCoordinate2D? = nil, month: Int = Calendar.current.component(.month, from: Date())) -> [CarRoadPick] {
        let picks: [CarRoadPick] = catalog.roads
            .filter { r in
                guard let near else { return r.found == nil }
                return (catalog.distanceMi(r, from: near) ?? .infinity) <= 100
            }
            .filter { r in mood.map { r.moods.contains($0) } ?? true }
            .map { r in CarRoadPick(road: r, fit: fit(r, shape: catalog.shapes[r.id], specs: specs, kind: kind, month: month)) }
        return picks.sorted { a, b in
            if a.fit.score != b.fit.score { return a.fit.score > b.fit.score }
            return a.road.twisty + a.road.views > b.road.twisty + b.road.views
        }
    }
}

struct CarRoadPick: Identifiable, Hashable {
    let road: AreaRoad
    let fit: CarRoadFit
    var id: String { road.id }
}

extension Vehicle {
    /// A lowered car on sticky tires, for previews and CI screenshots.
    static var demoTuned: Vehicle {
        var v = Vehicle(name: "")
        v.make = "Honda"; v.model = "Civic Type R"; v.year = 2023
        v.specs = CarSpecs(tireSize: "265/30R19 93Y", tireType: .maxSummer, speedRating: .Y, treadwear: 200,
                           suspension: .coilovers, clearanceIn: 3.8, drivetrain: .fwd, hp: 315, weightLb: 3190)
        return v
    }
}
