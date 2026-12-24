//
//  SkySegmenter.swift
//  StarsBack — on-device sky masking with the SkySegSmall Core ML model.
//
//  Teaches:
//   • Vision framework request lifecycle
//   • DROP-IF-BUSY: never let inference queue up (latency = enemy)
//   • SMOOTHING CHAIN: feather the blocky mask (blur + contrast), then
//     blend across frames to stop edge flicker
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
    case modelCompileFailed(Error)
    case modelLoadFailed(Error)

    var errorDescription: String? {
        switch self {
        case .modelMissing:
            return "SkySegSmall.mlpackage is missing from the app bundle."
        case .modelCompileFailed(let e):
            return "Sky model failed to compile: \(e.localizedDescription)"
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
        // Prefer the precompiled .mlmodelc we ship: Xcode app playgrounds
        // can't set COREML_CODEGEN_LANGUAGE, so a bundled .mlpackage breaks
        // GUI builds ("No predominant language detected"). Fall back to an
        // .mlpackage if that's what's in the bundle (Playgrounds layout).
        let resourceURL: URL
        if let compiled = Bundle.main.url(forResource: "SkySegSmall", withExtension: "mlmodelc") {
            resourceURL = compiled
        } else if let package = Bundle.main.url(forResource: "SkySegSmall", withExtension: "mlpackage") {
            resourceURL = package
        } else {
            throw SegmenterError.modelMissing
        }
        do {
            // STEP: compile .mlpackage → .mlmodelc FIRST (explicitly),
            // then load the compiled artefact. Loading a raw mlpackage
            // makes Core ML compile lazily on first use — which would
            // stall the first camera frame instead of this background
            // init. See compileOnce for the caching details. An
            // .mlmodelc is already compiled and passes through untouched.
            let resolved: URL
            if resourceURL.pathExtension == "mlpackage" {
                resolved = try Self.compileOnce(resourceURL)
            } else {
                resolved = resourceURL
            }
            let config = MLModelConfiguration()
            config.computeUnits = .all            // let Core ML pick the Neural Engine
            let mlModel = try MLModel(contentsOf: resolved, configuration: config)
            self.model = try VNCoreMLModel(for: mlModel)
        } catch let e as SegmenterError {
            throw e
        } catch {
            throw SegmenterError.modelLoadFailed(error)
        }
    }

    /// Compiles the bundled .mlpackage exactly once and caches the
    /// .mlmodelc in Caches/, so launches 2…n skip compilation entirely.
    /// The cache name carries a version tag: rename it if the model file
    /// in the repo is ever replaced.
    private static func compileOnce(_ packageURL: URL) throws -> URL {
        let fm = FileManager.default
        guard let caches = fm.urls(for: .cachesDirectory, in: .userDomainMask).first else {
            // No caches directory (shouldn't happen): fall back to a
            // plain compile into the system temp location.
            do { return try MLModel.compileModel(at: packageURL) }
            catch { throw SegmenterError.modelCompileFailed(error) }
        }
        let cached = caches.appendingPathComponent("SkySegSmall.v1.mlmodelc")
        if fm.fileExists(atPath: cached.path) { return cached }
        do {
            let temporary = try MLModel.compileModel(at: packageURL)
            try? fm.removeItem(at: cached)        // stale partial, if any
            try fm.moveItem(at: temporary, to: cached)
            return cached
        } catch {
            throw SegmenterError.modelCompileFailed(error)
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
                let feathered = Self.feather(full, extent: extent)
                let smoothed = self.smooth(feathered)
                completion(smoothed, ms)
            }
        }
        return true
    }

    /// Models declare outputs differently: image outputs arrive as pixel
    /// buffers, tensors as MLMultiArray. Handle BOTH — this must work
    /// no matter how the model was converted.
    private static func maskImage(from request: VNRequest) -> CIImage? {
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

    /// Spatial stage of the smoothing chain: the upscaled mask is blocky
    /// (a small square stretched ~5× vertically), so blur it to antialias
    /// the sky edge, then push contrast to re-sharpen around 0.5 — a soft
    /// threshold. Two details matter: `clampedToExtent` stops the blur from
    /// pulling transparent border pixels into the frame edge, and the crop
    /// undoes the blur's grown extent so the blend geometry stays honest.
    private static func feather(_ mask: CIImage, extent: CGRect) -> CIImage {
        let radius = max(3, extent.height * 0.006)
        let blurred = mask.clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: radius])
            .cropped(to: extent)
        guard let contrast = CIFilter(name: "CIColorControls") else { return blurred }
        contrast.setValue(blurred, forKey: kCIInputImageKey)
        contrast.setValue(1.45, forKey: kCIInputContrastKey)
        return (contrast.outputImage ?? blurred).cropped(to: extent)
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
