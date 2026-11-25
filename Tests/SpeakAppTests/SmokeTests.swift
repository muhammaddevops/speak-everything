import XCTest
@testable import SpeakApp
import SpeakTestSupport

final class SmokeTests: XCTestCase {
    func testFakesBuild() {
        let (services, _) = SystemServices.fakes()
        XCTAssertTrue(services.permissions.accessibilityGranted)
    }
}
