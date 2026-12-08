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
