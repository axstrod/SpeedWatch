import UserNotifications
import XCTest
@testable import SpeedWatch

/// UIKit crashes the app if a notification tap is finished off the main thread.
final class NotificationTapTests: XCTestCase {
    func testTapsFinishOnMainThread() {
        let taps = [(UNNotificationDefaultActionIdentifier, DriveNotifier.stillCategory),   // tapped "Still in traffic?"
                    (UNNotificationDefaultActionIdentifier, ""),                            // tapped any other notification
                    (DriveNotifier.keepAction, DriveNotifier.stillCategory),
                    (DriveNotifier.endAction, DriveNotifier.stillCategory)]
        for (action, category) in taps {
            let done = expectation(description: "\(action) \(category)")
            DispatchQueue.global().async {
                NotificationRouter.shared.handle(action: action, category: category) {
                    XCTAssertTrue(Thread.isMainThread)
                    done.fulfill()
                }
            }
        }
        waitForExpectations(timeout: 30)   // a slow test Mac kept the main thread busy for over 5 s
    }

    func testSavedDriveNotificationNamesThatDrive() {
        let id = UUID()
        XCTAssertEqual(DriveNotifier.savedDriveID("drive-saved-\(id.uuidString)"), id)
        XCTAssertNil(DriveNotifier.savedDriveID("drive-started"))
        XCTAssertNil(DriveNotifier.savedDriveID("drive-saved-nonsense"))
    }

    @MainActor
    func testSummaryShowsTheDrivesNumbers() {
        let start = Date(timeIntervalSince1970: 1_790_000_000)
        let t = TripRecord(start: start, end: start.addingTimeInterval(1500), miles: 12.34,
                           startLat: 37.3, startLng: -121.9, endLat: 37.4, endLng: -121.8,
                           maxSpeedMph: 61.2, movingSeconds: 1320, stoppedSeconds: 180)
        let stats = Dictionary(uniqueKeysWithValues: DriveSummaryView.headline(t, corners: 7).map { ($0.label, $0.value) })
        XCTAssertEqual(stats["Distance"], "12.3 mi")
        XCTAssertEqual(stats["Drive time"], "25 min")
        XCTAssertEqual(stats["Top speed"], "61 mph")
        XCTAssertEqual(stats["Average moving"], "34 mph")
        XCTAssertEqual(stats["Corners"], "7")
        XCTAssertEqual(stats["Time stopped"], "3:00")
    }
}
