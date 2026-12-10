import MapKit

/// How you're getting there. Apple gives apps full routes for car, bike and
/// walking; for transit it gives only the trip time, so the bus and train
/// steps open in Apple Maps.
enum TravelMode: String, CaseIterable, Identifiable {
    case car, bike, walk, transit
    var id: Self { self }
    static let defaultsKey = "travelMode"

    var title: String {
        switch self {
        case .car: "Car"
        case .bike: "Bike"
        case .walk: "Walk"
        case .transit: "Transit"
        }
    }

    var icon: String {
        switch self {
        case .car: "car.fill"
        case .bike: "bicycle"
        case .walk: "figure.walk"
        case .transit: "tram.fill"
        }
    }

    var transportType: MKDirectionsTransportType {
        switch self {
        case .car: .automobile
        case .walk: .walking
        case .transit: .transit
        case .bike:
            #if compiler(>=6.2)
            .cycling
            #else
            MKDirectionsTransportType(rawValue: 1 << 3)   // cycling, before the iOS 26 SDK named it
            #endif
        }
    }

    /// Camera, red-light and school alerts are for drivers only.
    var cameraAlerts: Bool { self == .car }
    /// Drives (car) and rides (bike) go in history; walks don't.
    var recordsHistory: Bool { self != .walk }

    var appleMapsMode: String {
        switch self {
        case .car: MKLaunchOptionsDirectionsModeDriving
        case .walk: MKLaunchOptionsDirectionsModeWalking
        case .transit: MKLaunchOptionsDirectionsModeTransit
        case .bike: "MKLaunchOptionsDirectionsModeCycling"
        }
    }

    var noRoute: String {
        switch self {
        case .car: "No driving route found"
        case .bike: "No bike route found here. Try Walk, or open it in Apple Maps."
        case .walk: "No walking route found"
        case .transit: "No transit trip found"
        }
    }
}
