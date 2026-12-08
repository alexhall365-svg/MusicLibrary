import Foundation

/// One look at the face from the front camera. Head angles come from either the
/// plain camera (Vision) or face tracking (ARKit); expressions only from face
/// tracking. Kept free of the camera so gestures can be tested.
struct FaceReading: Sendable {
    /// How far the head is turned to one side, in radians (positive: right).
    var yaw: Double?
    /// How far the head is tilted towards one shoulder, in radians (positive: right).
    var roll: Double?
    /// Expression amounts, each 0…1. Empty without face tracking.
    var shapes: [FaceShape: Double] = [:]

    func shape(_ shape: FaceShape) -> Double? {
        shapes.isEmpty ? nil : (shapes[shape] ?? 0)
    }
}

/// The face-tracking expressions the gestures use.
enum FaceShape: Hashable, CaseIterable {
    case blinkLeft, blinkRight, mouthLeft, mouthRight, browInnerUp, jawOpen,
         pucker, cheekPuff, smileLeft, smileRight, tongueOut
}

/// A face movement that can turn the page.
enum FaceGesture: String, CaseIterable, Identifiable {
    case turnHeadRight, turnHeadLeft, tiltHeadRight, tiltHeadLeft
    case mouthRight, mouthLeft, winkRight, winkLeft
    case raiseEyebrows, closeEyes, openMouth, puckerLips, puffCheeks, smile, tongueOut

    var id: String { rawValue }

    var label: String {
        switch self {
        case .turnHeadRight: "Turn Head Right"
        case .turnHeadLeft: "Turn Head Left"
        case .tiltHeadRight: "Tilt Head Right"
        case .tiltHeadLeft: "Tilt Head Left"
        case .mouthRight: "Mouth to the Right"
        case .mouthLeft: "Mouth to the Left"
        case .winkRight: "Wink Right Eye"
        case .winkLeft: "Wink Left Eye"
        case .raiseEyebrows: "Raise Eyebrows"
        case .closeEyes: "Close Both Eyes"
        case .openMouth: "Open Mouth"
        case .puckerLips: "Purse Lips"
        case .puffCheeks: "Puff Cheeks"
        case .smile: "Smile"
        case .tongueOut: "Tongue Out"
        }
    }

    var systemImage: String {
        switch self {
        case .turnHeadRight: "arrow.turn.up.right"
        case .turnHeadLeft: "arrow.turn.up.left"
        case .tiltHeadRight: "arrow.clockwise"
        case .tiltHeadLeft: "arrow.counterclockwise"
        case .mouthRight: "arrow.right"
        case .mouthLeft: "arrow.left"
        case .winkRight, .winkLeft: "eye"
        case .raiseEyebrows: "eyebrow"
        case .closeEyes: "eye.slash"
        case .openMouth: "mouth"
        case .puckerLips: "mouth.fill"
        case .puffCheeks: "circle.circle"
        case .smile: "face.smiling"
        case .tongueOut: "face.smiling.inverse"
        }
    }

    /// How to do it, for the settings page.
    var instructions: String {
        switch self {
        case .turnHeadRight:
            "Turn your head to the right, about as far as the edge of the music stand, then back to the middle."
        case .turnHeadLeft:
            "Turn your head to the left, about as far as the edge of the music stand, then back to the middle."
        case .tiltHeadRight:
            "Tip your head towards your right shoulder, keeping your eyes on the music, then straighten up."
        case .tiltHeadLeft:
            "Tip your head towards your left shoulder, keeping your eyes on the music, then straighten up."
        case .mouthRight:
            "With your lips together, pull your mouth over to the right side of your face for a moment, then relax."
        case .mouthLeft:
            "With your lips together, pull your mouth over to the left side of your face for a moment, then relax."
        case .winkRight:
            "Close your right eye, keeping the left one open, for about a third of a second. Ordinary blinks don't count."
        case .winkLeft:
            "Close your left eye, keeping the right one open, for about a third of a second. Ordinary blinks don't count."
        case .raiseEyebrows:
            "Raise both eyebrows, as if surprised, and hold for a moment."
        case .closeEyes:
            "Close both eyes and keep them closed for about half a second, longer than a blink."
        case .openMouth:
            "Drop your jaw and open your mouth wide, then close it."
        case .puckerLips:
            "Push your lips forward into a small round shape, as if whistling, then relax."
        case .puffCheeks:
            "Fill both cheeks with air, then let it out."
        case .smile:
            "Give a broad smile, showing your teeth, and hold it for a moment."
        case .tongueOut:
            "Stick your tongue out, then back in."
        }
    }

    /// When it might go off by accident, for the settings page.
    var caution: String? {
        switch self {
        case .turnHeadRight, .turnHeadLeft:
            "You'll also turn your head to look at the stops, the conductor or other players, which can turn the page by mistake."
        case .mouthRight, .mouthLeft, .openMouth, .puckerLips, .puffCheeks, .tongueOut:
            "Not for singers or wind and brass players: you'll make this shape while playing or singing."
        case .raiseEyebrows:
            "Some people raise their eyebrows without noticing when concentrating or reading high notes."
        case .smile:
            "A smile at a friend will turn the page too."
        default:
            nil
        }
    }

    /// Turning or tilting the head works with any front camera. Expressions need
    /// face tracking (A12 chip or later).
    var needsFaceTracking: Bool {
        switch self {
        case .turnHeadRight, .turnHeadLeft, .tiltHeadRight, .tiltHeadLeft: false
        default: true
        }
    }

    /// The same gesture on the other side, for gestures with a side.
    var mirrored: FaceGesture {
        switch self {
        case .turnHeadRight: .turnHeadLeft
        case .turnHeadLeft: .turnHeadRight
        case .tiltHeadRight: .tiltHeadLeft
        case .tiltHeadLeft: .tiltHeadRight
        case .mouthRight: .mouthLeft
        case .mouthLeft: .mouthRight
        case .winkRight: .winkLeft
        case .winkLeft: .winkRight
        default: self
        }
    }

    /// How strongly the face is making this gesture now (0 for not at all), or nil
    /// when the reading can't tell (no face, or an expression without face tracking).
    func amount(in reading: FaceReading) -> Double? {
        func side(_ right: FaceShape, _ left: FaceShape) -> Double? {
            guard let r = reading.shape(right), let l = reading.shape(left) else { return nil }
            return max(0, r - l)
        }
        switch self {
        case .turnHeadRight: return reading.yaw.map { max(0, $0) }
        case .turnHeadLeft: return reading.yaw.map { max(0, -$0) }
        case .tiltHeadRight: return reading.roll.map { max(0, $0) }
        case .tiltHeadLeft: return reading.roll.map { max(0, -$0) }
        case .mouthRight: return side(.mouthRight, .mouthLeft)
        case .mouthLeft: return side(.mouthLeft, .mouthRight)
        // A blink closes both eyes, so only a wink makes a big difference.
        case .winkRight: return side(.blinkRight, .blinkLeft)
        case .winkLeft: return side(.blinkLeft, .blinkRight)
        case .raiseEyebrows: return reading.shape(.browInnerUp)
        case .closeEyes:
            guard let l = reading.shape(.blinkLeft), let r = reading.shape(.blinkRight) else { return nil }
            return min(l, r)
        case .openMouth: return reading.shape(.jawOpen)
        case .puckerLips: return reading.shape(.pucker)
        case .puffCheeks: return reading.shape(.cheekPuff)
        case .smile:
            guard let l = reading.shape(.smileLeft), let r = reading.shape(.smileRight) else { return nil }
            return (l + r) / 2
        case .tongueOut: return reading.shape(.tongueOut)
        }
    }

    /// How far the gesture must go, and for how long, at a sensitivity from 0
    /// (a big, deliberate movement) to 1 (the smallest movement counts).
    func trigger(sensitivity: Double) -> GestureTrigger {
        let s = min(max(sensitivity, 0), 1)
        func between(_ low: Double, _ high: Double) -> Double { low + (high - low) * s }
        switch self {
        case .turnHeadRight, .turnHeadLeft:
            return GestureTrigger(threshold: between(0.5, 0.22), hold: 0.15)       // radians
        case .tiltHeadRight, .tiltHeadLeft:
            return GestureTrigger(threshold: between(0.45, 0.18), hold: 0.15)      // radians
        case .mouthRight, .mouthLeft:
            return GestureTrigger(threshold: between(0.6, 0.22), hold: 0.1)
        case .winkRight, .winkLeft:
            // Held a little longer than a blink lasts.
            return GestureTrigger(threshold: between(0.7, 0.4), hold: between(0.35, 0.18))
        case .raiseEyebrows:
            return GestureTrigger(threshold: between(0.8, 0.4), hold: 0.15)
        case .closeEyes:
            return GestureTrigger(threshold: between(0.85, 0.6), hold: between(0.8, 0.45))
        case .openMouth:
            return GestureTrigger(threshold: between(0.7, 0.3), hold: 0.15)
        case .puckerLips:
            return GestureTrigger(threshold: between(0.8, 0.4), hold: 0.15)
        case .puffCheeks:
            return GestureTrigger(threshold: between(0.7, 0.3), hold: 0.15)
        case .smile:
            return GestureTrigger(threshold: between(0.8, 0.45), hold: 0.3)
        case .tongueOut:
            return GestureTrigger(threshold: between(0.7, 0.3), hold: 0.15)
        }
    }
}

/// Fires once when a gesture goes past its threshold and is held there; the face
/// must relax (below half the threshold) before it fires again. Time-based, so it
/// behaves the same whatever the camera's frame rate.
struct GestureTrigger {
    var threshold: Double
    var hold: TimeInterval
    var release: Double { threshold * 0.5 }

    private var armed = true
    private var heldSince: TimeInterval?

    init(threshold: Double, hold: TimeInterval) {
        self.threshold = threshold
        self.hold = hold
    }

    /// True when the gesture should turn the page now.
    mutating func update(_ amount: Double?, at time: TimeInterval) -> Bool {
        guard let amount else {
            heldSince = nil
            return false
        }
        if amount < release {
            armed = true
            heldSince = nil
            return false
        }
        guard armed, amount >= threshold else {
            heldSince = nil
            return false
        }
        let since = heldSince ?? time
        heldSince = since
        guard time - since >= hold else { return false }
        armed = false
        heldSince = nil
        return true
    }
}

/// Watches for the next-page and previous-page gestures in each reading.
struct FaceGestureEngine {
    let next: FaceGesture
    let previous: FaceGesture?
    /// Swaps left and right for gestures with a side, in case the camera's idea
    /// of left and right is the mirror of the player's.
    let swapped: Bool

    private var nextTrigger: GestureTrigger
    private var previousTrigger: GestureTrigger?

    /// How close each gesture is to turning the page: 1 or more turns it.
    private(set) var nextLevel = 0.0
    private(set) var previousLevel = 0.0

    init(next: FaceGesture, previous: FaceGesture?, sensitivity: Double, swapped: Bool = false) {
        self.next = next
        self.previous = previous == next ? nil : previous
        self.swapped = swapped
        nextTrigger = next.trigger(sensitivity: sensitivity)
        previousTrigger = self.previous?.trigger(sensitivity: sensitivity)
    }

    /// +1 for the next page, -1 for the previous one, 0 for nothing.
    mutating func update(_ reading: FaceReading?, at time: TimeInterval) -> Int {
        let nextAmount = reading.flatMap { (swapped ? next.mirrored : next).amount(in: $0) }
        let previousAmount = reading.flatMap { r in previous.flatMap { (swapped ? $0.mirrored : $0).amount(in: r) } }
        nextLevel = (nextAmount ?? 0) / nextTrigger.threshold
        previousLevel = previousTrigger.map { (previousAmount ?? 0) / $0.threshold } ?? 0
        let goNext = nextTrigger.update(nextAmount, at: time)
        let goBack = previousTrigger?.update(previousAmount, at: time) ?? false
        // Both at once (e.g. a wink while turning away) is ambiguous: do nothing.
        if goNext && goBack { return 0 }
        return goNext ? 1 : goBack ? -1 : 0
    }
}
