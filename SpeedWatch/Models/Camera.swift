import Foundation

struct Camera: Codable, Identifiable, Hashable {
    let id: String
    let street: String
    let segment: String
    let district: Int
    let headings: [Double]
    let speedLimitMph: Int?
    let lat: Double
    let lng: Double
    let zones: [Zone]         // one enforcement line per direction of travel
    let source: String
}

/// One direction of enforcement: the stretch of road leading through the camera
/// for traffic travelling on `heading` (degrees true, 0 = north).
struct Zone: Codable, Hashable {
    let heading: Double       // city's labelled direction (EB = 90, ...)
    let bearing: Double       // the road's measured direction at the camera; use this for direction checks
    let speedLimitMph: Int?   // posted limit on this carriageway, if known
    let line: [[Double]]      // [[lat, lng], ...], ordered in the direction of travel
}

extension Camera {
    private enum CodingKeys: String, CodingKey {
        case id, street, segment, district, headings, speedLimitMph, lat, lng, zones, source
    }

    /// Same as the synthesized decoder, except `district` may arrive as a
    /// number or a numeric string (ArcGIS COUNCILDISTRICT varies by layer).
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        street = try c.decode(String.self, forKey: .street)
        segment = try c.decode(String.self, forKey: .segment)
        if let n = try? c.decode(Int.self, forKey: .district) {
            district = n
        } else {
            let s = try c.decode(String.self, forKey: .district)
            guard let n = Int(s.trimmingCharacters(in: .whitespaces)) else {
                throw DecodingError.dataCorruptedError(forKey: .district, in: c, debugDescription: "district \"\(s)\" is not a number")
            }
            district = n
        }
        headings = try c.decode([Double].self, forKey: .headings)
        speedLimitMph = try c.decodeIfPresent(Int.self, forKey: .speedLimitMph)
        lat = try c.decode(Double.self, forKey: .lat)
        lng = try c.decode(Double.self, forKey: .lng)
        zones = try c.decode([Zone].self, forKey: .zones)
        source = try c.decode(String.self, forKey: .source)
    }
}

#if DEBUG
extension Camera {
    /// Hand-written records for previews. Not real camera data.
    static let samples: [Camera] = [
        Camera(id: "sample-alum-rock", street: "Alum Rock Ave", segment: "Alum Rock Ave near Kentucky Pl",
               district: 5, headings: [90, 270], speedLimitMph: 30, lat: 37.35392, lng: -121.85324,
               zones: [
                   Zone(heading: 90, bearing: 62, speedLimitMph: 30,
                        line: [[37.35290, -121.85530], [37.35392, -121.85324], [37.35495, -121.85120]]),
                   Zone(heading: 270, bearing: 242, speedLimitMph: 30,
                        line: [[37.35495, -121.85120], [37.35392, -121.85324], [37.35290, -121.85530]]),
               ],
               source: "Preview sample"),
        Camera(id: "sample-curtner", street: "Curtner Ave", segment: "Curtner Ave near Canoas Garden Ave",
               district: 6, headings: [90, 270], speedLimitMph: 35, lat: 37.29410, lng: -121.88270,
               zones: [
                   Zone(heading: 90, bearing: 75, speedLimitMph: 35,
                        line: [[37.29350, -121.88530], [37.29410, -121.88270], [37.29470, -121.88010]]),
                   Zone(heading: 270, bearing: 255, speedLimitMph: 40,
                        line: [[37.29470, -121.88010], [37.29410, -121.88270], [37.29350, -121.88530]]),
               ],
               source: "Preview sample"),
        Camera(id: "sample-tully", street: "Tully Rd", segment: "Tully Rd near Lucretia Ave",
               district: 7, headings: [0], speedLimitMph: nil, lat: 37.31480, lng: -121.84650,
               zones: [
                   Zone(heading: 0, bearing: 30, speedLimitMph: nil,
                        line: [[37.31380, -121.84730], [37.31480, -121.84650], [37.31580, -121.84570]]),
               ],
               source: "Preview sample"),
    ]
}
#endif
