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
    let line: [[Double]]      // [[lat, lng], ...]
    let source: String
}
