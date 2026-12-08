import ARKit
import AVFoundation
import QuartzCore

/// Somewhere face readings come from: the plain front camera, or face tracking.
protocol FaceReadingSource: AnyObject {
    /// Called on the source's own queue for each frame (nil reading: no face).
    var onReading: (@Sendable (FaceReading?, TimeInterval) -> Void)? { get set }
    @MainActor func start() async -> Bool
    @MainActor func stop()
}

/// Reports head angles and expressions using Apple's face tracking on the front
/// camera. Frames are looked at on the device and never stored.
final class FaceTrackingCamera: NSObject, ARSessionDelegate, FaceReadingSource {
    /// Face tracking needs an A12 chip or later (or a TrueDepth camera).
    static var isSupported: Bool { ARFaceTrackingConfiguration.isSupported }

    var onReading: (@Sendable (FaceReading?, TimeInterval) -> Void)?

    private let session = ARSession()
    private let queue = DispatchQueue(label: "FaceTrackingCamera", qos: .userInitiated)
    private var running = false

    /// Asks for the camera the first time. Returns false if it can't be used.
    @MainActor
    func start() async -> Bool {
        guard Self.isSupported else { return false }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: break
        case .notDetermined:
            guard await AVCaptureDevice.requestAccess(for: .video) else { return false }
        default:
            return false
        }
        let configuration = ARFaceTrackingConfiguration()
        configuration.isLightEstimationEnabled = false
        configuration.maximumNumberOfTrackedFaces = 1
        // Up is up whichever way the device is held, so head angles are measured
        // the same in portrait and landscape.
        configuration.worldAlignment = .gravity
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

    // Called on `queue`. Only numbers are kept from the frame, never the frame.
    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        let face = frame.anchors.lazy.compactMap { $0 as? ARFaceAnchor }.first
        guard let face, face.isTracked else {
            onReading?(nil, frame.timestamp)
            return
        }
        onReading?(Self.reading(face: face, camera: frame.camera.transform), frame.timestamp)
    }

    private static let shapeKeys: [FaceShape: ARFaceAnchor.BlendShapeLocation] = [
        .blinkLeft: .eyeBlinkLeft, .blinkRight: .eyeBlinkRight,
        .mouthLeft: .mouthLeft, .mouthRight: .mouthRight,
        .browInnerUp: .browInnerUp, .jawOpen: .jawOpen,
        .pucker: .mouthPucker, .cheekPuff: .cheekPuff,
        .smileLeft: .mouthSmileLeft, .smileRight: .mouthSmileRight,
        .tongueOut: .tongueOut,
    ]

    private static func reading(face: ARFaceAnchor, camera: simd_float4x4) -> FaceReading {
        var shapes: [FaceShape: Double] = [:]
        for (shape, key) in shapeKeys {
            shapes[shape] = face.blendShapes[key]?.doubleValue ?? 0
        }
        // Head angles relative to the line from the face to the camera, measured
        // around the vertical (world y is up), so holding the device in portrait
        // or landscape makes no difference.
        let t = face.transform
        let position = SIMD3<Float>(t.columns.3.x, t.columns.3.y, t.columns.3.z)
        let forward = SIMD3<Float>(t.columns.2.x, t.columns.2.y, t.columns.2.z)   // out of the face
        let across = SIMD3<Float>(t.columns.0.x, t.columns.0.y, t.columns.0.z)    // face's own x axis
        let cameraPosition = SIMD3<Float>(camera.columns.3.x, camera.columns.3.y, camera.columns.3.z)
        let toCamera = cameraPosition - position
        var yaw = Double(atan2(forward.x, forward.z) - atan2(toCamera.x, toCamera.z))
        if yaw > .pi { yaw -= 2 * .pi }
        if yaw < -.pi { yaw += 2 * .pi }
        let roll = Double(asin(max(-1, min(1, across.y))))
        return FaceReading(yaw: yaw, roll: roll, shapes: shapes)
    }
}
