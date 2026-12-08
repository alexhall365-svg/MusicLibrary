import Foundation

/// The face movement that turns pages. Head turns work on any device with a
/// front camera; mouth and wink need face tracking (A12 chip or later).
enum FaceGesture: String, CaseIterable, Identifiable {
    case headTurn, mouth, wink

    var id: String { rawValue }

    var label: String {
        switch self {
        case .headTurn: "Turn Your Head"
        case .mouth: "Move Your Mouth to the Side"
        case .wink: "Wink"
        }
    }

    /// For the reader's menu: "Turn Pages with …".
    var menuLabel: String {
        switch self {
        case .headTurn: "Head Turns"
        case .mouth: "Mouth to the Side"
        case .wink: "Winks"
        }
    }

    var systemImage: String {
        switch self {
        case .headTurn: "face.smiling"
        case .mouth: "mouth"
        case .wink: "eye"
        }
    }

    /// Whether it needs face tracking rather than just the camera.
    var needsFaceTracking: Bool { self != .headTurn }
}

/// Turns a signed measurement of one face movement (negative one way, positive
/// the other) into page turns. Time-based, so it behaves the same whatever the
/// camera's frame rate. Kept free of the camera so it can be tested.
struct SideGestureDetector {
    /// How far the movement must go to count.
    var trigger: Double
    /// How close to the middle counts as back to rest.
    var release: Double
    /// How long the movement must be held, so a blink or a glance doesn't count.
    var hold: TimeInterval
    /// Swaps which way is "next".
    var reversed = false

    private var armed = true
    private var heldSince: TimeInterval?
    private var heldDirection = 0

    init(trigger: Double, release: Double, hold: TimeInterval, reversed: Bool = false) {
        self.trigger = trigger
        self.release = release
        self.hold = hold
        self.reversed = reversed
    }

    /// +1 for the next page, -1 for the previous one, 0 for nothing. After a turn,
    /// the face must come back to rest before the next one counts.
    mutating func update(_ value: Double?, at time: TimeInterval) -> Int {
        guard let value else {
            heldSince = nil
            return 0
        }
        if abs(value) < release {
            armed = true
            heldSince = nil
            return 0
        }
        guard armed, abs(value) >= trigger else {
            heldSince = nil
            return 0
        }
        let direction = value > 0 ? 1 : -1
        if direction != heldDirection || heldSince == nil {
            heldDirection = direction
            heldSince = time
        }
        guard let since = heldSince, time - since >= hold else { return 0 }
        armed = false
        heldSince = nil
        return reversed ? -direction : direction
    }

    /// Settings for a gesture at a sensitivity from 0 (needs a big, deliberate
    /// movement) to 1 (the smallest movement counts).
    static func make(for gesture: FaceGesture, sensitivity: Double, reversed: Bool) -> SideGestureDetector {
        let s = min(max(sensitivity, 0), 1)
        func between(_ low: Double, _ high: Double) -> Double { low + (high - low) * s }
        switch gesture {
        case .mouth:
            // mouthRight − mouthLeft, each 0…1.
            let trigger = between(0.6, 0.22)
            return SideGestureDetector(trigger: trigger, release: trigger * 0.4, hold: 0.1, reversed: reversed)
        case .wink:
            // eyeBlinkRight − eyeBlinkLeft: a blink closes both eyes, so only a
            // wink makes a big difference. Held a little longer than a blink lasts.
            let trigger = between(0.7, 0.4)
            return SideGestureDetector(trigger: trigger, release: 0.2, hold: between(0.35, 0.18), reversed: reversed)
        case .headTurn:
            // Yaw in radians.
            let trigger = between(0.5, 0.22)
            return SideGestureDetector(trigger: trigger, release: trigger * 0.43, hold: 0.15, reversed: reversed)
        }
    }
}
