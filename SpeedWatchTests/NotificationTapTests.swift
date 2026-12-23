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
        waitForExpectations(timeout: 5)
    }
}
