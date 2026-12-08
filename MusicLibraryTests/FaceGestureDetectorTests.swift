import XCTest
@testable import MusicLibrary

final class FaceGestureDetectorTests: XCTestCase {
    private func face(yaw: Double = 0, roll: Double = 0, _ shapes: [FaceShape: Double] = [:]) -> FaceReading {
        var all = Dictionary(uniqueKeysWithValues: FaceShape.allCases.map { ($0, 0.0) })
        all.merge(shapes) { $1 }
        return FaceReading(yaw: yaw, roll: roll, shapes: all)
    }

    func testATriggerHeldFiresOnceUntilRelaxed() {
        var trigger = GestureTrigger(threshold: 0.5, hold: 0.1)
        XCTAssertFalse(trigger.update(0.0, at: 0.0))
        XCTAssertFalse(trigger.update(0.6, at: 0.05))
        XCTAssertTrue(trigger.update(0.6, at: 0.16))
        // Still held: nothing more until relaxed below half the threshold.
        XCTAssertFalse(trigger.update(0.7, at: 0.4))
        XCTAssertFalse(trigger.update(0.3, at: 0.5))
        XCTAssertFalse(trigger.update(0.7, at: 0.6))
        XCTAssertFalse(trigger.update(0.1, at: 0.7))
        XCTAssertFalse(trigger.update(0.7, at: 0.8))
        XCTAssertTrue(trigger.update(0.7, at: 0.95))
    }

    func testABriefMovementDoesntCount() {
        var trigger = GestureTrigger(threshold: 0.5, hold: 0.2)
        XCTAssertFalse(trigger.update(0.8, at: 0.0))
        XCTAssertFalse(trigger.update(0.8, at: 0.1))
        XCTAssertFalse(trigger.update(0.0, at: 0.15))
        XCTAssertFalse(trigger.update(0.8, at: 0.2))
        XCTAssertFalse(trigger.update(nil, at: 0.3))
        XCTAssertFalse(trigger.update(0.8, at: 0.35))
    }

    func testWinkOneWayMouthTheOther() {
        var engine = FaceGestureEngine(next: .winkRight, previous: .mouthLeft, sensitivity: 0.5)
        var time = 0.0
        func run(_ reading: FaceReading, for seconds: Double) -> [Int] {
            var turns: [Int] = []
            let end = time + seconds
            while time < end {
                let turn = engine.update(reading, at: time)
                if turn != 0 { turns.append(turn) }
                time += 1.0 / 30
            }
            return turns
        }
        XCTAssertEqual(run(face(), for: 0.3), [])
        XCTAssertEqual(run(face([.blinkRight: 0.95]), for: 0.6), [1])
        XCTAssertEqual(run(face(), for: 0.3), [])
        XCTAssertEqual(run(face([.mouthLeft: 0.8]), for: 0.4), [-1])
        XCTAssertEqual(run(face(), for: 0.3), [])
        // Not the chosen gestures: nothing.
        XCTAssertEqual(run(face([.blinkLeft: 0.95]), for: 0.6), [])
        XCTAssertEqual(run(face([.mouthRight: 0.8]), for: 0.6), [])
    }

    func testABlinkIsNotAWinkOrClosedEyes() {
        var engine = FaceGestureEngine(next: .winkRight, previous: .closeEyes, sensitivity: 1)
        var time = 0.0
        var turns = 0
        // A blink: both eyes together, for about a tenth of a second.
        for (left, right) in [(0.0, 0.0), (0.6, 0.7), (0.95, 0.9), (0.9, 0.95), (0.3, 0.2), (0.0, 0.0)] {
            turns += abs(engine.update(face([.blinkLeft: left, .blinkRight: right]), at: time))
            time += 1.0 / 30
        }
        XCTAssertEqual(turns, 0)
        // Eyes closed and held does count, as the previous-page gesture.
        var back = 0
        for _ in 0..<30 {
            back += engine.update(face([.blinkLeft: 0.95, .blinkRight: 0.95]), at: time)
            time += 1.0 / 30
        }
        XCTAssertEqual(back, -1)
    }

    func testExpressionsNeedFaceTracking() {
        // The plain camera gives head angles only.
        let plain = FaceReading(yaw: 0.6, roll: 0)
        XCTAssertNil(FaceGesture.winkRight.amount(in: plain))
        XCTAssertNil(FaceGesture.smile.amount(in: plain))
        XCTAssertEqual(FaceGesture.turnHeadRight.amount(in: plain), 0.6)
        XCTAssertEqual(FaceGesture.turnHeadLeft.amount(in: plain), 0)
        for gesture in FaceGesture.allCases {
            XCTAssertEqual(gesture.amount(in: plain) == nil, gesture.needsFaceTracking, gesture.rawValue)
        }
    }

    func testSwapUsesTheOtherSide() {
        var engine = FaceGestureEngine(next: .turnHeadRight, previous: .turnHeadLeft, sensitivity: 0.5, swapped: true)
        XCTAssertEqual(engine.update(face(yaw: 0.6), at: 0), 0)
        XCTAssertEqual(engine.update(face(yaw: 0.6), at: 0.2), -1)
        XCTAssertEqual(FaceGesture.winkLeft.mirrored, .winkRight)
        XCTAssertEqual(FaceGesture.smile.mirrored, .smile)
    }

    func testSensitivityLowersTheThreshold() {
        for gesture in FaceGesture.allCases {
            let less = gesture.trigger(sensitivity: 0)
            let more = gesture.trigger(sensitivity: 1)
            XCTAssertLessThan(more.threshold, less.threshold, gesture.rawValue)
            XCTAssertLessThanOrEqual(more.hold, less.hold, gesture.rawValue)
        }
    }

    func testLevelsShowHowCloseTheGestureIs() {
        var engine = FaceGestureEngine(next: .smile, previous: nil, sensitivity: 0.5)
        let threshold = FaceGesture.smile.trigger(sensitivity: 0.5).threshold
        _ = engine.update(face([.smileLeft: threshold / 2, .smileRight: threshold / 2]), at: 0)
        XCTAssertEqual(engine.nextLevel, 0.5, accuracy: 0.001)
        XCTAssertEqual(engine.previousLevel, 0)
    }

    func testTheSameGestureBothWaysOnlyGoesForward() {
        let engine = FaceGestureEngine(next: .smile, previous: .smile, sensitivity: 0.5)
        XCTAssertNil(engine.previous)
    }
}
