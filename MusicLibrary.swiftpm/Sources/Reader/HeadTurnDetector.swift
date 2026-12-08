import Foundation

/// Decides when a head turn means "turn the page", from the face's yaw (how far
/// it's turned left or right, in radians) in successive camera frames.
/// Kept free of the camera so it can be tested.
struct HeadTurnDetector {
    /// How far to turn (about 20° at middle sensitivity).
    var threshold = 0.35
    /// How close to facing forward counts as back to the middle (about 9°).
    var resetThreshold = 0.15
    /// Frames the turn must last, so a glance doesn't count.
    var framesNeeded = 2
    /// Swaps which way is "next".
    var reversed = false

    /// `sensitivity` from 0 (a big, deliberate turn) to 1 (a small one).
    init(reversed: Bool = false, sensitivity: Double = 0.5) {
        self.reversed = reversed
        let s = min(max(sensitivity, 0), 1)
        threshold = 0.5 - 0.28 * s
        resetThreshold = threshold * 0.43
    }

    private var armed = true
    private var streak = 0
    private var streakDirection = 0

    /// +1 for the next page, -1 for the previous one, 0 for nothing. After a turn,
    /// the head must come back to the middle before the next one counts.
    mutating func update(yaw: Double?) -> Int {
        guard let yaw else {
            streak = 0
            return 0
        }
        if abs(yaw) < resetThreshold {
            armed = true
            streak = 0
            return 0
        }
        guard armed, abs(yaw) >= threshold else {
            streak = 0
            return 0
        }
        let direction = yaw > 0 ? 1 : -1
        if direction == streakDirection {
            streak += 1
        } else {
            streakDirection = direction
            streak = 1
        }
        guard streak >= framesNeeded else { return 0 }
        armed = false
        streak = 0
        return reversed ? -direction : direction
    }
}
