import AVFoundation
import SwiftUI

/// The selfie camera: shown on screen, and handed to the recorder.
final class Camera: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "camera")
    private let output = AVCaptureVideoDataOutput()
    private let recorder: Recorder
    private var turning: AVCaptureDevice.RotationCoordinator?
    private var device: AVCaptureDevice?
    /// Told when the picture turns too dark, or bright enough again.
    var onDark: (@MainActor (Bool) -> Void)?
    private var isDark = false
    private var frameCount = 0
    private var changedLooks = 0

    static var isAvailable: Bool {
        Access.cameraOK && AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front) != nil
    }

    init(recorder: Recorder) { self.recorder = recorder }

    /// `layer` tells which way is up on screen; the video is turned the same way.
    @MainActor func start(layer: AVCaptureVideoPreviewLayer) {
        layer.session = session
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front) else { return }
        let turning = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: layer)
        self.turning = turning
        queue.async { [self] in
            guard session.inputs.isEmpty, let input = try? AVCaptureDeviceInput(device: device) else { return session.startRunning() }
            self.device = device
            session.beginConfiguration()
            session.sessionPreset = session.canSetSessionPreset(.hd1280x720) ? .hd1280x720 : .high
            // The singing screen looks after the sound.
            session.automaticallyConfiguresApplicationAudioSession = false
            if session.canAddInput(input) { session.addInput(input) }
            output.setSampleBufferDelegate(self, queue: queue)
            if session.canAddOutput(output) { session.addOutput(output) }
            session.commitConfiguration()
            session.startRunning()
        }
    }

    /// Called as each turn begins, once the screen has settled.
    @MainActor func levelVideo() {
        let angle = turning?.videoRotationAngleForHorizonLevelPreview ?? 90
        queue.async { [self] in
            guard let link = output.connection(with: .video) else { return }
            if link.isVideoRotationAngleSupported(angle), link.videoRotationAngle != angle { link.videoRotationAngle = angle }
            if link.isVideoMirroringSupported {
                link.automaticallyAdjustsVideoMirroring = false
                link.isVideoMirrored = true
            }
        }
    }

    func stop() { queue.async { [self] in session.stopRunning() } }

    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let frame = CMSampleBufferGetImageBuffer(sample) else { return }
        var time = CMSampleBufferGetPresentationTimeStamp(sample)
        if let clock = session.synchronizationClock { time = clock.convertTime(time, to: CMClockGetHostTimeClock()) }
        recorder.add(frame: frame, at: time)
        frameCount += 1
        // Twice a second, once the camera has had a moment to adjust.
        if frameCount > 30, frameCount % 15 == 0 { checkLight(frame) }
    }

    private func checkLight(_ frame: CVPixelBuffer) {
        let bright = Self.brightness(frame)
        // Below zero, the camera itself says it can't get the picture as bright as it wants.
        let struggling = (device?.exposureTargetOffset ?? 0) < -0.7
        // A bit brighter is needed to call it light again, so the message doesn't flicker.
        let extra = isDark ? 0.06 : 0
        let dark = bright < 0.18 + extra || (struggling && bright < 0.32 + extra)
        changedLooks = dark == isDark ? 0 : changedLooks + 1
        guard changedLooks >= 2 else { return }
        changedLooks = 0
        isDark = dark
        DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.onDark?(dark) } }
    }

    /// 0 is black, 1 is white, averaged over the whole picture.
    static func brightness(_ frame: CVPixelBuffer) -> Double {
        CVPixelBufferLockBaseAddress(frame, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(frame, .readOnly) }
        let planar = CVPixelBufferIsPlanar(frame)
        guard let base = planar ? CVPixelBufferGetBaseAddressOfPlane(frame, 0) : CVPixelBufferGetBaseAddress(frame) else { return 1 }
        let bytes = base.assumingMemoryBound(to: UInt8.self)
        let row = planar ? CVPixelBufferGetBytesPerRowOfPlane(frame, 0) : CVPixelBufferGetBytesPerRow(frame)
        var sum = 0.0, count = 0.0
        for y in stride(from: 0, to: CVPixelBufferGetHeight(frame), by: 16) {
            for x in stride(from: 0, to: CVPixelBufferGetWidth(frame), by: 16) {
                if planar {
                    sum += Double(bytes[y * row + x])
                } else {
                    let p = bytes + y * row + x * 4
                    sum += 0.114 * Double(p[0]) + 0.587 * Double(p[1]) + 0.299 * Double(p[2])
                }
                count += 1
            }
        }
        return count > 0 ? sum / count / 255 : 1
    }
}

struct CameraView: UIViewRepresentable {
    var camera: Camera

    final class Screen: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }

    func makeUIView(context: Context) -> Screen {
        let view = Screen()
        view.preview.videoGravity = .resizeAspectFill
        camera.start(layer: view.preview)
        return view
    }

    func updateUIView(_ view: Screen, context: Context) {}
}
