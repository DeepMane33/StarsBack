//
//  CameraFeed.swift
//  StarsBack — live camera capture.
//
//  Teaches: permissions, AVCaptureSession configuration, and the golden
//  rule of real-time video — "drop late frames" so latency never grows.
//

import AVFoundation
import CoreVideo

final class CameraFeed: NSObject {
    /// Called once per captured frame, on the camera's private queue.
    var onFrame: ((CVPixelBuffer) -> Void)?

    private let session = AVCaptureSession()
    private let output = AVCaptureVideoDataOutput()
    private let sessionQueue = DispatchQueue(label: "camera.session")
    private var configured = false

    /// Horizontal FOV of the active format, in degrees — the astronomy
    /// engine needs it to project stars into camera pixels.
    private(set) var fieldOfView: CGFloat = 65

    func start(onPermission: @escaping (Bool) -> Void) {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            onPermission(true)
            run()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                DispatchQueue.main.async { onPermission(granted) }
                if granted { self.run() }
            }
        default:
            onPermission(false)   // denied / restricted — UI shows fallback
        }
    }

    private func run() {
        sessionQueue.async { [self] in
            if !configured { configure(); configured = true }
            if !session.isRunning { session.startRunning() } // blocking — never on main
        }
    }

    private func configure() {
        session.beginConfiguration()
        // 720p: the model only sees 384×384 anyway; fewer pixels = faster
        // composite = closer to a locked 30 fps.
        if session.canSetSessionPreset(.hd1280x720) { session.sessionPreset = .hd1280x720 }

        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else {
            session.commitConfiguration()
            return
        }
        session.addInput(input)
        fieldOfView = CGFloat(device.activeFormat.videoFieldOfView)

        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        // ANTI-LAG: if we fall behind, throw the frame away instead of
        // queueing it. Queued frames → growing delay → stars feel detached.
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: DispatchQueue(label: "camera.frames"))
        if session.canAddOutput(output) { session.addOutput(output) }

        // Rotate buffers to portrait ONCE, here. Vision, Core Image and the
        // renderer then all agree — no rotation math anywhere else.
        output.connection(with: .video)?.videoOrientation = .portrait

        session.commitConfiguration()
    }

    func stop() {
        sessionQueue.async { [self] in
            if session.isRunning { session.stopRunning() }
        }
    }
}

extension CameraFeed: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput,
                       didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        guard let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        onFrame?(buffer)
    }
}
