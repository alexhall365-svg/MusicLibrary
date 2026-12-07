import XCTest
@testable import MusicLibrary

final class HeadTurnDetectorTests: XCTestCase {
    func testATurnHeldForTwoFramesTurnsOnce() {
        var detector = HeadTurnDetector()
        XCTAssertEqual(detector.update(yaw: 0.0), 0)
        XCTAssertEqual(detector.update(yaw: 0.5), 0)
        XCTAssertEqual(detector.update(yaw: 0.5), 1)
        // Still turned: nothing more until the head comes back.
        XCTAssertEqual(detector.update(yaw: 0.5), 0)
        XCTAssertEqual(detector.update(yaw: 0.5), 0)
        XCTAssertEqual(detector.update(yaw: 0.05), 0)
        XCTAssertEqual(detector.update(yaw: -0.5), 0)
        XCTAssertEqual(detector.update(yaw: -0.5), -1)
    }

    func testGlancesAndSmallMovementsDontCount() {
        var detector = HeadTurnDetector()
        XCTAssertEqual(detector.update(yaw: 0.5), 0)
        XCTAssertEqual(detector.update(yaw: 0.0), 0)
        XCTAssertEqual(detector.update(yaw: 0.25), 0)
        XCTAssertEqual(detector.update(yaw: 0.25), 0)
        XCTAssertEqual(detector.update(yaw: nil), 0)
    }

    func testReversed() {
        var detector = HeadTurnDetector(reversed: true)
        _ = detector.update(yaw: 0.6)
        XCTAssertEqual(detector.update(yaw: 0.6), -1)
    }
}
