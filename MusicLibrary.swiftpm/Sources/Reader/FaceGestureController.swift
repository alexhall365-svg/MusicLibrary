import Foundation
import Observation

/// Runs the front camera and turns face readings into page turns, for the reader
/// and for trying gestures out in Settings. Uses face tracking where the device
/// has it, otherwise the plain camera (head turns and tilts only).
@MainActor
@Observable
final class FaceGestureController {
    /// +1 next page, -1 previous page. Called on the main thread.
    @ObservationIgnored var onTurn: ((Int) -> Void)?

    /// Live levels for the try-it meters (1 or more turns the page). Only kept up
    /// to date when `showsLevels` is on, to save work while reading.
    private(set) var nextLevel = 0.0
    private(set) var previousLevel = 0.0
    private(set) var faceInView = false
    /// How many times each gesture has turned the page since starting.
    private(set) var nextCount = 0
    private(set) var previousCount = 0
    private(set) var isRunning = false

    var showsLevels = false {
        didSet { box.setShowsLevels(showsLevels) }
    }

    static var hasFaceTracking: Bool { FaceTrackingCamera.isSupported }

    /// The gestures this device can recognise.
    static var availableGestures: [FaceGesture] {
        FaceGesture.allCases.filter { hasFaceTracking || !$0.needsFaceTracking }
    }

    @ObservationIgnored private var source: FaceReadingSource?
    @ObservationIgnored private let box = EngineBox()

    /// Starts with the saved gestures and sensitivity. False if the camera can't
    /// be used.
    func start() async -> Bool {
        applySettings()
        if isRunning { return true }
        let source: FaceReadingSource = Self.hasFaceTracking ? FaceTrackingCamera() : HeadGestureCamera()
        source.onReading = { [box, weak self] reading, time in
            let result = box.process(reading, at: time)
            guard result.turn != 0 || result.levels != nil else { return }
            Task { @MainActor in self?.receive(result) }
        }
        self.source = source
        isRunning = true
        guard await source.start() else {
            stop()
            return false
        }
        // Stopped while the camera was starting.
        if !isRunning { source.stop() }
        return true
    }

    func stop() {
        source?.stop()
        source = nil
        isRunning = false
        faceInView = false
        nextLevel = 0
        previousLevel = 0
    }

    /// Picks up changed gestures or sensitivity without restarting the camera.
    func applySettings() {
        var next = ReaderSettings.faceGestureNext
        var previous = ReaderSettings.faceGesturePrevious
        if !Self.hasFaceTracking {
            if next.needsFaceTracking { next = .turnHeadRight }
            if previous?.needsFaceTracking == true { previous = .turnHeadLeft }
        }
        box.reset(FaceGestureEngine(
            next: next, previous: previous,
            sensitivity: ReaderSettings.faceGestureSensitivity,
            swapped: ReaderSettings.faceGestureReversed))
    }

    func resetCounts() {
        nextCount = 0
        previousCount = 0
    }

    private func receive(_ result: EngineBox.Result) {
        guard isRunning else { return }
        if let levels = result.levels {
            nextLevel = levels.next
            previousLevel = levels.previous
            faceInView = levels.faceInView
        }
        if result.turn > 0 { nextCount += 1 }
        if result.turn < 0 { previousCount += 1 }
        if result.turn != 0 { onTurn?(result.turn) }
    }
}

/// The engine, shared between the camera's queue and the main thread.
private final class EngineBox: @unchecked Sendable {
    struct Result: Sendable {
        var turn = 0
        var levels: (next: Double, previous: Double, faceInView: Bool)?
    }

    private let lock = NSLock()
    private var engine = FaceGestureEngine(next: .turnHeadRight, previous: .turnHeadLeft, sensitivity: 0.5)
    private var showsLevels = false
    private var lastLevelsTime: TimeInterval = 0

    func reset(_ engine: FaceGestureEngine) {
        lock.withLock { self.engine = engine }
    }

    func setShowsLevels(_ on: Bool) {
        lock.withLock { showsLevels = on }
    }

    func process(_ reading: FaceReading?, at time: TimeInterval) -> Result {
        lock.withLock {
            var result = Result()
            result.turn = engine.update(reading, at: time)
            // About 15 updates a second is smooth enough for the meters.
            if showsLevels && (time - lastLevelsTime >= 1.0 / 15 || result.turn != 0) {
                lastLevelsTime = time
                result.levels = (engine.nextLevel, engine.previousLevel, reading != nil)
            }
            return result
        }
    }
}
