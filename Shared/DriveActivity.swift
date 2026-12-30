import ActivityKit
import Foundation

/// Lock screen and Dynamic Island while a drive is running. Shared by the app
/// (starts and updates it) and the widget extension (draws it).
struct DriveActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var speedMph: Int
        var limitMph: Int?
        var over: Bool
        /// "Camera 35 mph · 800 ft", "School zone", "Gravel ahead"...
        var alert: String?
        /// Next turn or call-out when navigating or on a run.
        var next: String?
        /// How far to it, "0.4 mi" (navigation only).
        var nextIn: String? = nil
    }
    /// "Driving", "To Santana Row", "Hicks Rd run".
    var title: String
}
