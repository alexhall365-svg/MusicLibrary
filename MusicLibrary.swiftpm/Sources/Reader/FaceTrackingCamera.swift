import ARKit
import AVFoundation
import QuartzCore

/// Turns pages with a mouth movement or a wink, using Apple's face tracking on
/// the front camera. Frames are looked at on the device and never stored.
final class FaceTrackingCamera: NSObject, ARSessionDelegate {
    /// Face tracking needs an A12 chip or later (or a TrueDepth camera).
    static var isSupported: Bool { ARFaceTrackingConfiguration.isSupported }

    /// Called on the main thread: +1 next page, -1 previous page.
    var onTurn: ((Int) -> Void)?

    private let session = ARSession()
    private let queue = DispatchQueue(label: "FaceTrackingCamera", qos: .userInitiated)
    private var detector = SideGestureDetector(trigger: 1, release: 0, hold: 0)
    private var gesture = FaceGesture.mouth
    private var running = false

    /// Asks for the camera the first time. Returns false if it can't be used.
    @MainActor
    func start(gesture: FaceGesture) async -> Bool {
        guard Self.isSupported, gesture.needsFaceTracking else { return false }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: break
        case .notDetermined:
            guard await AVCaptureDevice.requestAccess(for: .video) else { return false }
        default:
            return false
        }
        let detector = SideGestureDetector.make(
            for: gesture,
            sensitivity: ReaderSettings.faceGestureSensitivity,
            reversed: ReaderSettings.faceGestureReversed)
        queue.sync {
            self.gesture = gesture
            self.detector = detector
        }
        let configuration = ARFaceTrackingConfiguration()
        configuration.isLightEstimationEnabled = false
        configuration.maximumNumberOfTrackedFaces = 1
        // The slowest frame rate offered is plenty, and saves battery.
        if let format = ARFaceTrackingConfiguration.supportedVideoFormats.min(by: { $0.framesPerSecond < $1.framesPerSecond }) {
            configuration.videoFormat = format
        }
        session.delegate = self
        session.delegateQueue = queue
        session.run(configuration, options: [.resetTracking, .removeExistingAnchors])
        running = true
        return true
    }

    @MainActor
    func stop() {
        guard running else { return }
        running = false
        session.pause()
    }

    // Called on `queue`.
    func session(_ session: ARSession, didUpdate anchors: [ARAnchor]) {
        guard let face = anchors.lazy.compactMap({ $0 as? ARFaceAnchor }).first else { return }
        var value: Double?
        if face.isTracked {
            let shapes = face.blendShapes
            func amount(_ key: ARFaceAnchor.BlendShapeLocation) -> Double { shapes[key]?.doubleValue ?? 0 }
            switch gesture {
            case .mouth: value = amount(.mouthRight) - amount(.mouthLeft)
            case .wink: value = amount(.eyeBlinkRight) - amount(.eyeBlinkLeft)
            case .headTurn: value = nil
            }
        }
        let turn = detector.update(value, at: CACurrentMediaTime())
        guard turn != 0 else { return }
        DispatchQueue.main.async { [weak self] in self?.onTurn?(turn) }
    }
}
