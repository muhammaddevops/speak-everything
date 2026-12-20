import AppKit
import XCTest
@testable import SpeakApp
import SpeakTestSupport

final class SmokeTests: XCTestCase {
    func testFakesBuild() {
        let (services, _) = SystemServices.fakes()
        XCTAssertTrue(services.permissions.accessibilityGranted)
    }

    /// An app in full screen has a Space of its own, drawn above the status bar level. The pill
    /// must join that Space and sit above it, or you can't see that it's listening.
    func testThePillShowsOverFullScreenApps() {
        for behavior: NSWindow.CollectionBehavior in [.canJoinAllSpaces, .canJoinAllApplications, .fullScreenAuxiliary] {
            XCTAssertTrue(OverlayController.behavior.contains(behavior), "\(behavior)")
        }
        XCTAssertGreaterThanOrEqual(OverlayController.level.rawValue, NSWindow.Level.screenSaver.rawValue)
    }
}
