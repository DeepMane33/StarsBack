//
//  SkySegmenter.swift
//  SkySwap — on-device sky masking with the SkySegSmall Core ML model.
//
//  Teaches:
//   • Vision framework request lifecycle
//   • DROP-IF-BUSY: never let inference queue up (latency = enemy)
//   • TEMPORAL SMOOTHING: blend masks across frames to stop edge flicker
//   • Handling both possible model output types (image vs tensor)
//

import AVFoundation
import CoreML
import Vision
import ImageIO
import CoreImage
import QuartzCore

enum SegmenterError: LocalizedError {
    case modelMissing
    case modelLoadFailed(Error)

    var errorDescription: String? {
        switch self {
        case .modelMissing:
            return "SkySegSmall.mlpackage is missing from the app bundle."
        case .modelLoadFailed(let e):
            return "Sky model failed to load: \(e.localizedDescription)"
        }
    }
}

final class SkySegmenter {
    private let model: VNCoreMLModel
    private let queue = DispatchQueue(label: "segmenter")
    private let stateLock = NSLock()
    private var busy = false
    private var previousMask: CIImage?
    /// 0.5 = half new, half previous frame. Higher = steadier but more trail.
    private let smoothing: Double = 0.5

    init() throws {
        guard let url = Bundle.main.url(forResource: "SkySegSmall", withExtension: "mlpackage") else {
            throw SegmenterError.modelMissing
        }
        do {
            let config = MLModelConfiguration()
            config.computeUnits = .all            // let Core ML pick the Neural Engine
            let mlModel = try MLModel(contentsOf: url, configuration: config)
            self.model = try VNCoreMLModel(for: mlModel)
        } catch {
            throw SegmenterError.modelLoadFailed(error)
        }
    }

    /// Returns false when we're already busy (frame skipped — that's by design).
    @discardableResult
    func submit(_ buffer: CVPixelBuffer,
                completion: @escaping (CIImage, Double) -> Void) -> Bool {
        stateLock.lock()
        if busy { stateLock.unlock(); return false }
        busy = true
        stateLock.unlock()

        let extent = CGRect(x: 0, y: 0,
                            width: CVPixelBufferGetWidth(buffer),
                            height: CVPixelBufferGetHeight(buffer))

        queue.async { [weak self] in
            guard let self else { return }
            let t0 = CACurrentMediaTime()
            var mask: CIImage?

            let request = VNCoreMLRequest(model: self.model) { req, _ in
                mask = Self.maskImage(from: req)
            }
            // .scaleFill = squash the frame onto the model's square input
            // (no crop). We stretch the mask back by the exact inverse,
            // so the geometry stays honest.
            request.imageCropAndScaleOption = .scaleFill

            do {
                try VNImageRequestHandler(cvPixelBuffer: buffer, orientation: .up)
                    .perform([request])
            } catch { mask = nil }

            let ms = (CACurrentMediaTime() - t0) * 1000
            self.stateLock.lock(); self.busy = false; self.stateLock.unlock()

            if let mask {
                let full = Self.scale(mask, to: extent)
                let smoothed = self.smooth(full)
                completion(smoothed, ms)
            }
        }
        return true
    }

    /// Models declare outputs differently: image outputs arrive as pixel
    /// buffers, tensors as MLMultiArray. Handle BOTH — this must work
    /// no matter how the model was converted.
    private static func maskImage(from request: VNCoreMLRequest) -> CIImage? {
        if let obs = request.results?.first as? VNPixelBufferObservation {
            return CIImage(cvPixelBuffer: obs.pixelBuffer)
        }
        if let obs = request.results?.first as? VNCoreMLFeatureValueObservation,
           let array = obs.featureValue.multiArrayValue {
            return ciImage(from: array)
        }
        return nil
    }

    /// [1,1,H,W] float probabilities → opaque grayscale CIImage.
    /// Opaque matters: CIBlendWithMask reads the mask's LUMINANCE,
    /// so RGB = probability and alpha = 255.
    private static func ciImage(from array: MLMultiArray) -> CIImage {
        let shape = array.shape.map(\.intValue)
        let h = shape[shape.count - 2]
        let w = shape[shape.count - 1]
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        for i in 0..<(w * h) {
            let v = min(max(array[i].floatValue, 0), 1)     // clamp probability
            let g = UInt8(v * 255)
            let o = i * 4
            bytes[o] = g; bytes[o + 1] = g; bytes[o + 2] = g; bytes[o + 3] = 255
        }
        return CIImage(bitmapData: Data(bytes), bytesPerRow: w * 4,
                       size: CGSize(width: w, height: h),
                       format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
    }

    /// Stretch the model's small square mask back over the full camera frame.
    private static func scale(_ mask: CIImage, to extent: CGRect) -> CIImage {
        guard mask.extent.width > 0, mask.extent != extent else { return mask }
        let sx = extent.width / mask.extent.width
        let sy = extent.height / mask.extent.height
        return mask
            .transformed(by: CGAffineTransform(scaleX: sx, y: sy))
            .cropped(to: extent)
    }

    /// Anti-flicker: dissolve the new mask into the old one. Edges steadier,
    /// at the price of a small trail during fast motion.
    private func smooth(_ mask: CIImage) -> CIImage {
        guard let prev = previousMask, prev.extent == mask.extent else {
            previousMask = mask
            return mask
        }
        let out = mask
            .applyingFilter("CIDissolveTransition", parameters: [
                kCIInputTargetImageKey: prev,
                kCIInputTimeKey: smoothing
            ])
            .cropped(to: mask.extent)
        previousMask = out
        return out
    }
}
