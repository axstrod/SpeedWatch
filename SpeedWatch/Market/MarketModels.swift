import CoreLocation
import Foundation

// Marketplace data model (test build). Money is always whole cents (Int),
// never Double, so the ledger adds up exactly.

enum ListingCategory: String, Codable, CaseIterable, Identifiable {
    case mtb, dirt, offroad, digital, experience
    var id: Self { self }
    var title: String {
        switch self {
        case .mtb: "Mountain biking"
        case .dirt: "Dirt biking"
        case .offroad: "Off-road"
        case .digital: "Digital maps"
        case .experience: "Experiences"
        }
    }
    var short: String {
        switch self {
        case .mtb: "MTB"; case .dirt: "Dirt"; case .offroad: "4x4"; case .digital: "Maps"; case .experience: "Guided"
        }
    }
    var icon: String {
        switch self {
        case .mtb: "bicycle"
        case .dirt: "figure.outdoor.cycle"
        case .offroad: "truck.pickup.side.fill"
        case .digital: "map.fill"
        case .experience: "person.2.wave.2.fill"
        }
    }
    /// Suggested kinds of product for the listing form.
    var examples: String {
        switch self {
        case .mtb: "Trail guide, XC loop, downhill guide, bike park day, guided ride"
        case .dirt: "Legal riding area guide, GPS ride pack, private-land ride day"
        case .offroad: "Legal 4x4 route, overlanding route, camping guide"
        case .digital: "GPX or KML pack, offline guide, photo-spot guide"
        case .experience: "Guided ride, group ride, private-property day"
        }
    }
}

/// How the buyer gets what they paid for. Decides which payment path Apple allows.
enum DeliveryKind: String, Codable, CaseIterable, Identifiable {
    /// Route file and guide inside the app (Apple 3.1.1: IAP, or US web checkout).
    case digital
    /// Booked ride or day, used outside the app (Apple 3.1.3(e): card payment, never IAP).
    case booking
    var id: Self { self }
    var title: String { self == .digital ? "Digital guide" : "Booking" }
}

/// Access classification. Required on every location listing.
enum AccessClass: String, Codable, CaseIterable, Identifiable {
    case publicLegal, privateAuthorized, designatedArea, permissionRequired, unverified
    var id: Self { self }
    var title: String {
        switch self {
        case .publicLegal: "Public and legal"
        case .privateAuthorized: "Private land, authorized"
        case .designatedArea: "Official riding area"
        case .permissionRequired: "Permission required"
        case .unverified: "Unverified access"
        }
    }
    var icon: String {
        switch self {
        case .publicLegal: "checkmark.shield.fill"
        case .privateAuthorized: "key.fill"
        case .designatedArea: "flag.checkered"
        case .permissionRequired: "hand.raised.fill"
        case .unverified: "questionmark.diamond.fill"
        }
    }
    var explainer: String {
        switch self {
        case .publicLegal: "Open to the public for this use. The seller sells their guide, not access: anyone may ride here without buying."
        case .privateAuthorized: "On private land. The seller showed SpeedWatch proof of the owner's permission. Ride only on the booked date and terms."
        case .designatedArea: "A park or OHV area set aside for riding. Its own fees, hours and rules apply."
        case .permissionRequired: "You must get permission or a permit before riding. Buying this listing does not give you permission."
        case .unverified: "SpeedWatch has not confirmed this place is legal to ride. Check access yourself before going."
        }
    }
    /// Counts as "verified" for the verified-access filter.
    var isVerified: Bool { self == .publicLegal || self == .privateAuthorized || self == .designatedArea }
    /// Needs evidence (and an admin's review) before it can be published.
    var needsEvidence: Bool { self == .privateAuthorized }
}

enum MarketVehicle: String, Codable, CaseIterable, Identifiable {
    case mtb, dirtBike, atv, fourByFour, motorcycle, car
    var id: Self { self }
    var title: String {
        switch self {
        case .mtb: "Mountain bike"; case .dirtBike: "Dirt bike"; case .atv: "ATV / SxS"
        case .fourByFour: "4x4"; case .motorcycle: "Street bike"; case .car: "Car"
        }
    }
    var icon: String {
        switch self {
        case .mtb: "bicycle"; case .dirtBike: "figure.outdoor.cycle"; case .atv: "car.side.rear.open"
        case .fourByFour: "truck.pickup.side"; case .motorcycle: "motorcycle"; case .car: "car.side"
        }
    }
}

enum Difficulty: Int, Codable, CaseIterable, Identifiable {
    case easy = 1, intermediate, advanced, expert
    var id: Int { rawValue }
    var title: String {
        switch self { case .easy: "Easy"; case .intermediate: "Intermediate"; case .advanced: "Advanced"; case .expert: "Expert" }
    }
}

enum ListingStatus: String, Codable {
    /// Waiting for an admin (private-land evidence, or reported).
    case inReview
    case published
    /// Taken down by the seller, an admin, or because access changed.
    case removed
}

struct RoutePoint: Codable, Hashable {
    var lat: Double
    var lng: Double
    /// Feet above sea level, when the GPX has it.
    var eleFt: Double?
    var coordinate: CLLocationCoordinate2D { .init(latitude: lat, longitude: lng) }
}

struct Listing: Codable, Identifiable, Hashable {
    var id = UUID()
    var sellerID: UUID
    var sellerHandle: String
    var title: String
    var category: ListingCategory
    var delivery: DeliveryKind
    var summary: String
    var region: String
    /// Rough area shown to everyone, rounded to about a mile.
    var areaLat: Double?
    var areaLng: Double?
    /// The full route. Only buyers and the seller ever see it.
    var route: [RoutePoint] = []
    var priceCents: Int
    var vehicles: [MarketVehicle]
    var difficulty: Difficulty
    var terrain: String = ""
    var surface: String = ""
    var distanceMi: Double?
    var durationMin: Int?
    var elevGainFt: Int?
    var elevLossFt: Int?
    var season: String = ""
    var restrictions: String = ""
    var equipment: String = ""
    var hazards: String = ""
    var whatYouGet: [String] = []
    var access: AccessClass
    /// The seller's note on their right to sell or host here (shown to admins only).
    var accessEvidence: String = ""
    /// Sensitive place (wildlife, closures): route never exported, map stays approximate even after purchase.
    var sensitive = false
    var lastVerified: Date
    /// Booking only: places per date.
    var capacity: Int?
    var photos: [String] = []
    var status: ListingStatus = .inReview
    var createdAt = Date()
    var views = 0
    var reports = 0
    /// Example listing made by the test build's demo button. Never in the real marketplace.
    var isDemo = false

    var area: CLLocationCoordinate2D? {
        guard let areaLat, let areaLng else { return nil }
        return .init(latitude: areaLat, longitude: areaLng)
    }
    var start: CLLocationCoordinate2D? { route.first?.coordinate }
}

struct SellerProfile: Codable, Identifiable, Hashable {
    var id: UUID
    var handle: String
    var bio: String
    var region: String
    /// Test build: a simulated Stripe Connect account. Real build: Stripe's account id, kept on the server.
    var payoutsConnected = false
    var verified = false
    var agreedRulesAt: Date
    var createdAt = Date()
    var suspended = false
}

enum OrderStatus: String, Codable {
    case pending, paid, refunded
}

enum PayoutState: String, Codable {
    /// Held while the refund window is open.
    case held
    case available
    case paidOut
    /// Refunded before payout: nothing owed.
    case cancelled
}

struct Order: Codable, Identifiable, Hashable {
    var id = UUID()
    /// One order per key: a double tap on Pay never charges twice.
    var idempotencyKey: String
    var listingID: UUID
    var listingTitle: String
    var buyerID: UUID
    var sellerID: UUID
    var quote: CommissionQuote
    var status: OrderStatus = .pending
    var payout: PayoutState = .held
    var createdAt = Date()
    var paidAt: Date?
    var refundedAt: Date?
    var availableAt: Date?
    /// Bookings: the day booked.
    var bookingDate: Date?
    var isTest = true
    var isDemo = false
}

/// Ledger accounts. Seller money and SpeedWatch money are never mixed.
enum LedgerAccount: String, Codable {
    case sellerBalance, platformCommission, processor, buyer
}

enum LedgerKind: String, Codable {
    case sale, commission, processingFee, refund, commissionReversal, payout
}

/// Append-only. Corrections are new entries, never edits.
struct LedgerEntry: Codable, Identifiable, Hashable {
    var id = UUID()
    var at = Date()
    var orderID: UUID?
    var sellerID: UUID?
    var kind: LedgerKind
    var account: LedgerAccount
    /// Positive = money into the account, negative = out.
    var cents: Int
    var note: String = ""
}

struct AdminAction: Codable, Identifiable, Hashable {
    var id = UUID()
    var at = Date()
    var actor: String
    var action: String
    var detail: String
}

struct ListingReport: Codable, Identifiable, Hashable {
    var id = UUID()
    var at = Date()
    var listingID: UUID
    var reason: String
    var note: String
    var open = true
}

extension Int {
    /// 1250 -> "$12.50"
    var dollars: String {
        let sign = self < 0 ? "-" : ""
        let v = abs(self)
        return "\(sign)$\(v / 100).\(String(format: "%02d", v % 100))"
    }
    /// 1250 -> "$12.50", 1200 -> "$12"
    var dollarsShort: String { self % 100 == 0 ? "$\(self / 100)" : dollars }
}
