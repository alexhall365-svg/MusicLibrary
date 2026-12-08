import AVFoundation
import Vision
import UIKit

/// Turns pages when you turn your head, using the front camera. Frames are
/// looked at on the device, a few times a second, and never stored.
final class HeadGestureCamera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    static let reverseKey = ReaderSettings.faceGestureReversedKey

    /// Called on the main thread: +1 next page, -1 previous page.
    var onTurn: ((Int) -> Void)?

    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "HeadGestureCamera", qos: .userInitiated)
    private var detector = HeadTurnDetector()
    private var configured = false
    private let request: VNDetectFaceRectanglesRequest = {
        let request = VNDetectFaceRectanglesRequest()
        if #available(iOS 15.0, *) { request.revision = VNDetectFaceRectanglesRequestRevision3 }
        return request
    }()

    var isRunning: Bool { session.isRunning }

    /// How the camera's pictures are turned relative to the face, from how the
    /// device is held (front camera, as in Apple's face-tracking sample).
    private var imageOrientation: CGImagePropertyOrientation = .leftMirrored
    private var orientationObserver: NSObjectProtocol?

    private static func orientation(for device: UIDeviceOrientation) -> CGImagePropertyOrientation? {
        switch device {
        case .portrait: return .leftMirrored
        case .portraitUpsideDown: return .rightMirrored
        case .landscapeLeft: return .downMirrored
        case .landscapeRight: return .upMirrored
        default: return nil
        }
    }

    @MainActor
    private func followDeviceOrientation() {
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        let update = { [weak self] in
            guard let self else { return }
            if let orientation = Self.orientation(for: UIDevice.current.orientation) {
                self.queue.async { self.imageOrientation = orientation }
            }
        }
        update()
        if orientationObserver == nil {
            orientationObserver = NotificationCenter.default.addObserver(
                forName: UIDevice.orientationDidChangeNotification, object: nil, queue: .main) { _ in update() }
        }
    }

    deinit {
        if let orientationObserver { NotificationCenter.default.removeObserver(orientationObserver) }
    }

    /// Asks for the camera the first time. Returns false if it can't be used.
    func start() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: break
        case .notDetermined:
            guard await AVCaptureDevice.requestAccess(for: .video) else { return false }
        default:
            return false
        }
        let reversed = ReaderSettings.faceGestureReversed
        let sensitivity = ReaderSettings.faceGestureSensitivity
        await followDeviceOrientation()
        return await withCheckedContinuation { continuation in
            queue.async { [self] in
                detector = HeadTurnDetector(reversed: reversed, sensitivity: sensitivity)
                if !configured { configured = configure() }
                guard configured else {
                    continuation.resume(returning: false)
                    return
                }
                if !session.isRunning { session.startRunning() }
                continuation.resume(returning: true)
            }
        }
    }

    func stop() {
        queue.async { [session] in
            if session.isRunning { session.stopRunning() }
        }
    }

    private func configure() -> Bool {
        guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front),
              let input = try? AVCaptureDeviceInput(device: camera) else { return false }
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        // Small frames are plenty to see which way a face points, and save battery.
        session.sessionPreset = session.canSetSessionPreset(.vga640x480) ? .vga640x480 : .low
        guard session.canAddInput(input) else { return false }
        session.addInput(input)
        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)
        guard session.canAddOutput(output) else { return false }
        session.addOutput(output)
        // Only a frame rate the camera supports (anything else would crash).
        let supported = camera.activeFormat.videoSupportedFrameRateRanges.contains { $0.minFrameRate <= 12 && 12 <= $0.maxFrameRate }
        if supported, (try? camera.lockForConfiguration()) != nil {
            camera.activeVideoMinFrameDuration = CMTime(value: 1, timescale: 12)
            camera.unlockForConfiguration()
        }
        return true
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let handler = VNImageRequestHandler(cvPixelBuffer: pixels, orientation: imageOrientation, options: [:])
        try? handler.perform([request])
        // The largest face is the person reading.
        let face = request.results?.max { $0.boundingBox.width < $1.boundingBox.width }
        let turn = detector.update(yaw: face?.yaw?.doubleValue)
        guard turn != 0 else { return }
        DispatchQueue.main.async { [weak self] in self?.onTurn?(turn) }
    }
}
