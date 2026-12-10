import CoreLocation
import Foundation
import Observation

/// A named stop on a route: start, rally point, turnaround or finish.
struct Waypoint: Codable, Hashable, Identifiable {
    var id = UUID()
    var name: String
    var lat: Double
    var lng: Double
    var isRally = false
    var coordinate: CLLocationCoordinate2D { .init(latitude: lat, longitude: lng) }
}

/// A route: template or the user's own copy. Saved routes are synced records.
struct SavedRoute: SyncedRecord, Hashable {
    enum Kind: String, Codable, Hashable { case outAndBack, loop, oneWay
        var title: String { switch self { case .outAndBack: "Out and back"; case .loop: "Loop"; case .oneWay: "One way" } }
    }
    var id = UUID()
    var createdAt = Date()
    var updatedAt = Date()
    var syncState: SyncState = .localOnly
    var templateID: String?
    var name: String
    var blurb: String
    var kind: Kind
    var waypoints: [Waypoint]
    var roadIDs: [String]
    var targetMinutes: Int

    var start: Waypoint? { waypoints.first }
}

/// The seeded run templates (brief, part 2): a new user's first five
/// minutes should be a route, not a blank map. Coordinates match
/// roads.routing.json and the spot seed; low-confidence points are marked
/// in the spot seed and need a pass with a phone in the car.
enum RouteTemplates {
    static let all: [SavedRoute] = [
        make("tpl-nine", "Nine to Four Corners and back",
             "The classic. Tight lower half out of Saratoga, sweepers up top, regroup at the Gap and run it back down.",
             .outAndBack, roads: ["rd-h9"], minutes: 35, [
                ("Saratoga village", 37.2553, -122.0335, false),
                ("Nine Lower Turnout", 37.2820, -122.1440, true),
                ("Four Corners", 37.2577, -122.1218, true),
                ("Saratoga village", 37.2553, -122.0335, false),
             ]),
        make("tpl-35", "The 35 corridor",
             "Skyline from the Gap to Skylonda and on north. Fog and bikes are the whole story; weekday afternoons.",
             .oneWay, roads: ["rd-35"], minutes: 45, [
                ("Four Corners", 37.2577, -122.1218, true),
                ("Page Mill Top", 37.3358, -122.1738, true),
                ("Alice's (Skylonda)", 37.3865, -122.2640, true),
                ("Skyline at 92", 37.4745, -122.3436, false),
             ]),
        make("tpl-pagemill-84-1", "Page Mill → 84 → 1",
             "Up Page Mill, along Skyline to Alice's, then 84's sweepers down to La Honda and the coast.",
             .oneWay, roads: ["rd-pagemill", "rd-35", "rd-84"], minutes: 60, [
                ("Page Mill at Arastradero", 37.3830, -122.1560, false),
                ("Page Mill Top", 37.3363, -122.1706, true),
                ("Alice's (Skylonda)", 37.3865, -122.2640, true),
                ("La Honda", 37.3190, -122.2740, true),
                ("San Gregorio (CA-1)", 37.3270, -122.3870, false),
             ]),
        make("tpl-calaveras-felter", "Calaveras / Felter loop",
             "Milpitas loop. Bike training road: early weekday, eyes up for packs.",
             .loop, roads: ["rd-calaveras", "rd-sierra"], minutes: 40, [
                ("Calaveras Staging", 37.4455, -121.8345, false),
                ("Felter Junction", 37.4465, -121.8265, true),
                ("Sierra at Piedmont", 37.4075, -121.8370, true),
                ("Calaveras Staging", 37.4455, -121.8345, false),
             ]),
        make("tpl-hicks-umunhum", "Hicks → Umunhum gate",
             "Local classic. From the Alamitos end, climb Hicks and Mt Umunhum Rd to the summit lot, turn there, come back down patient.",
             .outAndBack, roads: ["rd-hicks"], minutes: 30, [
                ("Hicks at Alamitos Rd", 37.1612, -121.8432, false),
                ("Umunhum summit lot", 37.1606, -121.8986, true),
                ("Hicks at Alamitos Rd", 37.1612, -121.8432, false),
             ]),
        make("tpl-sj-special", "SJ Special",
             "Hicks Rd from Camden Ave past Guadalupe Reservoir and the viewpoint, down to Alamitos, then left on Alamitos Rd to finish.",
             .oneWay, roads: ["rd-hicks"], minutes: 25, [
                ("Hicks at Camden Ave", 37.226472, -121.904222, false),
                ("Viewpoint", 37.195620, -121.876335, true),
                ("Hicks at Alamitos Rd", 37.160992, -121.842929, false),
                ("Alamitos Rd finish", 37.196501, -121.830375, false),
             ]),
        make("tpl-soda-short", "Alma Bridge → Soda Springs (short)",
             "Along Lexington Reservoir on Alma Bridge Rd, then up Soda Springs Rd to the short finish.",
             .oneWay, roads: [], minutes: 20, [
                ("Alma Bridge Rd start", 37.197984, -121.992595, false),
                ("Soda Springs Rd", 37.183529, -121.980753, true),
                ("Short finish", 37.178238, -121.946352, false),
             ]),
        make("tpl-soda-long", "Alma Bridge → Soda Springs (long)",
             "The longest run on the public road: Alma Bridge Rd, then all of Soda Springs Rd.",
             .oneWay, roads: [], minutes: 25, [
                ("Alma Bridge Rd start", 37.197984, -121.992595, false),
                ("Soda Springs Rd", 37.183529, -121.980753, true),
                ("Long finish", 37.173463, -121.939017, false),
             ]),
        make("tpl-soda-longest", "Alma Bridge → Soda Springs (longest, Weaver St)",
             "⚠️ GO AT YOUR OWN RISK. Past the \"Not a through street\" sign this is Weaver St, a neighborhood street: keep speed to a minimum.",
             .oneWay, roads: [], minutes: 30, [
                ("Alma Bridge Rd start", 37.197984, -121.992595, false),
                ("Soda Springs Rd", 37.183529, -121.980753, true),
                ("Weaver St: not a through street. Neighborhood, keep speed to a minimum", 37.177110, -121.951293, true),
                ("Longest finish", 37.166628, -121.959895, false),
             ]),
        make("tpl-hamilton", "Mt Hamilton to the Lick gate",
             "Long climb on 130. 25 mph much of it, remote, no signal past Grant Ranch. Gate closes at dark.",
             .outAndBack, roads: ["rd-130"], minutes: 90, [
                ("Alum Rock at 130", 37.3662, -121.8124, false),
                ("Grant Ranch Turnout", 37.3600, -121.7000, true),
                ("Lick Gate", 37.3414, -121.6429, true),
                ("Alum Rock at 130", 37.3662, -121.8124, false),
             ]),
        make("tpl-mines", "Mines / Del Puerto out-and-back",
             "Endurance run from Livermore. Fill up first, carry water, no signal most of it.",
             .outAndBack, roads: ["rd-mines"], minutes: 120, [
                ("Mines Rd, Livermore", 37.6500, -121.7450, false),
                ("Del Puerto Junction", 37.4000, -121.5000, true),
                ("Mines Rd, Livermore", 37.6500, -121.7450, false),
             ]),
    ]

    private static func make(_ id: String, _ name: String, _ blurb: String, _ kind: SavedRoute.Kind,
                             roads: [String], minutes: Int, _ pts: [(String, Double, Double, Bool)]) -> SavedRoute {
        SavedRoute(createdAt: Road.seedDate, updatedAt: Road.seedDate, templateID: id, name: name, blurb: blurb, kind: kind,
                   waypoints: pts.map { Waypoint(name: $0.0, lat: $0.1, lng: $0.2, isRally: $0.3) },
                   roadIDs: roads, targetMinutes: minutes)
    }
}

/// The user's saved routes (copies of templates, edited), on the record seam.
@MainActor
@Observable
final class RouteStore: RecordStore {
    static let shared = RouteStore()
    private(set) var records: [SavedRoute]
    @ObservationIgnored private let file: LocalRecordFile<SavedRoute>

    init(filename: String? = "routes.json") {
        file = LocalRecordFile(filename: filename)
        records = file.load().sorted { $0.createdAt < $1.createdAt }
    }

    func upsert(_ record: SavedRoute) {
        records = LocalRecordFile.upserting(record, into: records)
        file.save(records)
    }

    func delete(id: UUID) {
        records.removeAll { $0.id == id }
        file.save(records)
    }

    /// Copies a template so it can be edited (new id, keeps templateID).
    func copy(_ template: SavedRoute) -> SavedRoute {
        var r = template
        r.id = UUID(); r.createdAt = Date(); r.updatedAt = Date(); r.syncState = .localOnly
        r.name = template.name + " (mine)"
        r.waypoints = template.waypoints.map { var w = $0; w.id = UUID(); return w }
        upsert(r)
        return r
    }
}
