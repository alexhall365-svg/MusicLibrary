import XCTest
@testable import MusicLibrary

final class FaceGestureDetectorTests: XCTestCase {
    func testAHeldMovementTurnsOnceUntilBackAtRest() {
        var detector = SideGestureDetector(trigger: 0.5, release: 0.2, hold: 0.1)
        XCTAssertEqual(detector.update(0.0, at: 0.0), 0)
        XCTAssertEqual(detector.update(0.6, at: 0.05), 0)
        XCTAssertEqual(detector.update(0.6, at: 0.16), 1)
        // Still held: nothing more until back at rest.
        XCTAssertEqual(detector.update(0.7, at: 0.3), 0)
        XCTAssertEqual(detector.update(0.7, at: 0.6), 0)
        XCTAssertEqual(detector.update(0.1, at: 0.7), 0)
        XCTAssertEqual(detector.update(-0.6, at: 0.8), 0)
        XCTAssertEqual(detector.update(-0.6, at: 0.95), -1)
    }

    func testABriefMovementDoesntCount() {
        var detector = SideGestureDetector(trigger: 0.5, release: 0.2, hold: 0.2)
        XCTAssertEqual(detector.update(0.8, at: 0.0), 0)
        XCTAssertEqual(detector.update(0.8, at: 0.1), 0)
        XCTAssertEqual(detector.update(0.0, at: 0.15), 0)
        XCTAssertEqual(detector.update(0.8, at: 0.2), 0)
        XCTAssertEqual(detector.update(nil, at: 0.3), 0)
        XCTAssertEqual(detector.update(0.8, at: 0.35), 0)
    }

    func testSwitchingSidesRestartsTheHold() {
        var detector = SideGestureDetector(trigger: 0.5, release: 0.2, hold: 0.1)
        XCTAssertEqual(detector.update(0.6, at: 0.0), 0)
        XCTAssertEqual(detector.update(-0.6, at: 0.08), 0)
        XCTAssertEqual(detector.update(-0.6, at: 0.15), 0)
        XCTAssertEqual(detector.update(-0.6, at: 0.2), -1)
    }

    func testABlinkIsNotAWink() {
        // Both eyes close together, so right − left stays small.
        var detector = SideGestureDetector.make(for: .wink, sensitivity: 1, reversed: false)
        var time = 0.0
        for (left, right) in [(0.0, 0.0), (0.6, 0.7), (0.95, 0.9), (0.9, 0.95), (0.3, 0.2), (0.0, 0.0)] {
            XCTAssertEqual(detector.update(right - left, at: time), 0)
            time += 0.05
        }
        // A held wink does count.
        var turns = 0
        for _ in 0..<12 {
            turns += detector.update(0.9 - 0.05, at: time)
            time += 0.05
        }
        XCTAssertEqual(turns, 1)
    }

    func testSensitivityLowersTheThreshold() {
        for gesture in FaceGesture.allCases {
            let less = SideGestureDetector.make(for: gesture, sensitivity: 0, reversed: false)
            let more = SideGestureDetector.make(for: gesture, sensitivity: 1, reversed: false)
            XCTAssertLessThan(more.trigger, less.trigger, gesture.rawValue)
            XCTAssertLessThan(more.release, more.trigger, gesture.rawValue)
        }
        XCTAssertLessThan(HeadTurnDetector(sensitivity: 1).threshold, HeadTurnDetector(sensitivity: 0).threshold)
    }

    func testReversed() {
        var detector = SideGestureDetector.make(for: .mouth, sensitivity: 0.5, reversed: true)
        XCTAssertEqual(detector.update(0.8, at: 0), 0)
        XCTAssertEqual(detector.update(0.8, at: 0.2), -1)
    }
}
