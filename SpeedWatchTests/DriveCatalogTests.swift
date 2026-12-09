import CoreLocation
import XCTest
@testable import SpeedWatch

final class DriveCatalogTests: XCTestCase {
    @MainActor
    func testBundledCatalogLoadsWithLines() {
        let c = DriveCatalog()
        XCTAssertGreaterThan(c.drives.count, 30)
        for d in c.drives where d.verified != "unverified" {
            XCTAssertFalse(c.line(d).isEmpty, "\(d.id) has no line for \(d.survey)")
            XCTAssertNotNil(c.stats[d.id], "\(d.id) has no measured shape")
            XCTAssertFalse(d.types.isEmpty, "\(d.id) has no drive type")
        }
        XCTAssertFalse(c.unverified.isEmpty)
    }

    @MainActor
    func testEveryTypeHasRecommendationsNearSanJose() {
        let c = DriveCatalog()
        let sj = CLLocationCoordinate2D(latitude: 37.3382, longitude: -121.8863)
        for t in DriveType.allCases {
            XCTAssertFalse(c.recommendations(t, from: sj, maxMi: 30).isEmpty, "no \(t) drives within 30 mi")
        }
    }

    @MainActor
    func testHicksPulloffIsJohnsPoint() {
        let c = DriveCatalog()
        let hicks = c.drives.first { $0.id == "hicks" }
        let p = hicks?.pullouts.first { $0.name == "Hicks pull-off" }
        XCTAssertEqual(p?.lat ?? 0, 37.195600, accuracy: 1e-6)
        XCTAssertEqual(p?.lng ?? 0, -121.876285, accuracy: 1e-6)
        XCTAssertTrue(c.recommendations(.tight, from: CLLocationCoordinate2D(latitude: 37.3382, longitude: -121.8863), maxMi: 30).contains { $0.id == "hicks" })
    }
}
