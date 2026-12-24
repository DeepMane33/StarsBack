//
//  Pipeline.swift
//  StarsBack — per-frame compositing: camera + mask + rendered sky.
//
//  The chain for every frame:
//     camera buffer ──► segmenter ──► mask (sky = white)
//     astronomy now ──► SkyRenderer ──► star bitmap
//     CIBlendWithMask(camera, sky, mask) ──► screen
//
//  Threading rule: the camera queue PRODUCES, the render queue CONSUMES.
//  If the consumer is still busy, the producer overwrites its slot —
//  we always show the freshest state, never a backlog.
//

import AVFoundation
import CoreImage
import CoreVideo
import Foundation
import QuartzCore
import UIKit

/// Everything the pipeline needs from the app state each frame.
struct PipelineInput {
    var date: Date
    var latitude: Double
    var longitude: Double
    var pointing: Pointing
    var calibration: CalibrationOffsets
    var darkness: Double
    var fieldOfView: Double
    var highlights: SkyHighlights
}

final class Pipeline: @unchecked Sendable {

    // MARK: - Outputs

    /// Latest composited frame, ready for the view to draw.
    private let outputLock = NSLock()
    private var latestOutput: CIImage?
    private var latestExtent = CGRect.zero

    var frame: (image: CIImage, extent: CGRect)? {
        outputLock.lock(); defer { outputLock.unlock() }
        guard let img = latestOutput else { return nil }
        return (img, latestExtent)
    }

    /// Rolling stats for the debug HUD (latency, fps).
    private let statsLock = NSLock()
    private var _segmentMs: Double = 0
    private var _fps: Double = 0
    private var lastFrameTime = CACurrentMediaTime()

    var segmentMs: Double { statsLock.lock(); defer { statsLock.unlock() }; return _segmentMs }
    var fps: Double { statsLock.lock(); defer { statsLock.unlock() }; return _fps }

    // MARK: - Components

    /// Loaded in the background after init (see AppModel.loadSegmenter);
    /// attached via attachSegmenter(). Until then the fallback mask runs.
    private var segmenter: SkySegmenter?
    private let renderer = SkyRenderer()
    private let ciContext = CIContext(options: [
        .cacheIntermediates: false,
        .workingColorSpace: CGColorSpaceCreateDeviceRGB()
    ])

    private let renderQueue = DispatchQueue(label: "sky.render", qos: .userInteractive)
    private let stateLock = NSLock()
    private var input: PipelineInput?
    private var rendering = false

    /// Latest camera frame waiting to be composited.
    private var pendingBuffer: CVPixelBuffer?
    private var pendingMask: CIImage?

    init(segmenter: SkySegmenter?) {
        self.segmenter = segmenter
    }

    /// Phase 1 step 3: hands the background-loaded model to the pipeline.
    /// Called from the main thread; ingest() runs on the camera queue,
    /// so the swap happens under stateLock.
    func attachSegmenter(_ newSegmenter: SkySegmenter?) {
        stateLock.lock()
        segmenter = newSegmenter
        stateLock.unlock()
    }

    // MARK: - Feeding the pipeline

    /// Called from the camera queue for every frame.
    func ingest(_ buffer: CVPixelBuffer, input: PipelineInput) {
        stateLock.lock()
        self.input = input
        pendingBuffer = buffer
        pendingMask = nil
        let seg = segmenter            // may be attached later from main
        stateLock.unlock()

        // Kick segmentation (drop-if-busy is inside SkySegmenter).
        seg?.submit(buffer) { [weak self] mask, ms in
            guard let self else { return }
            self.statsLock.lock()
            self._segmentMs = ms
            self.statsLock.unlock()

            self.stateLock.lock()
            self.pendingMask = mask
            let buf = self.pendingBuffer
            let inp = self.input
            self.stateLock.unlock()

            if let buf, let inp { self.render(buffer: buf, mask: mask, input: inp) }
        }

        // No model? Still render (fallback horizon-mask path).
        if seg == nil {
            stateLock.lock()
            let buf = pendingBuffer
            let inp: PipelineInput? = input
            stateLock.unlock()
            if let buf, let inp { render(buffer: buf, mask: nil, input: inp) }
        }
    }

    /// Demo mode: no camera, feed a still photo instead.
    func ingestStill(_ buffer: CVPixelBuffer, input: PipelineInput) {
        stateLock.lock()
        self.input = input
        pendingBuffer = buffer
        let buf = pendingBuffer
        let inp: PipelineInput? = input
        let seg = segmenter
        stateLock.unlock()

        seg?.submit(buffer) { [weak self] mask, ms in
            guard let self else { return }
            self.statsLock.lock(); self._segmentMs = ms; self.statsLock.unlock()
            if let buf, let inp { self.render(buffer: buf, mask: mask, input: inp) }
        }
        if seg == nil, let buf, let inp {
            render(buffer: buf, mask: nil, input: inp)
        }
    }

    // MARK: - Compositing

    private func render(buffer: CVPixelBuffer, mask: CIImage?, input: PipelineInput) {
        stateLock.lock()
        if rendering { stateLock.unlock(); return }   // drop if still drawing last frame
        rendering = true
        stateLock.unlock()

        renderQueue.async { [weak self] in
            guard let self else { return }
            defer {
                self.stateLock.lock(); self.rendering = false; self.stateLock.unlock()
            }

            let extent = CGRect(x: 0, y: 0,
                                width: CVPixelBufferGetWidth(buffer),
                                height: CVPixelBufferGetHeight(buffer))
            let camera = CIImage(cvPixelBuffer: buffer).cropped(to: extent)

            let params = SkyRenderParams(
                date: input.date,
                latitude: input.latitude,
                longitude: input.longitude,
                pointing: input.pointing,
                calibration: input.calibration,
                darkness: input.darkness,
                fieldOfView: input.fieldOfView,
                extent: extent
            )
            let sky = renderer.render(params, highlights: input.highlights)

            let composited: CIImage
            if let mask {
                // Mask luminance: white = sky → show replacement sky.
                composited = camera.applyingFilter(
                    "CIBlendWithMask",
                    parameters: [
                        kCIInputBackgroundImageKey: camera,
                        kCIInputMaskImageKey: mask,
                        kCIInputImageKey: sky
                    ]
                ).cropped(to: extent)
            } else {
                // No model: fall back to a "sky is the upper frame" gradient
                // mask, so the app still demos end-to-end.
                let fallback = Self.horizonMask(extent: extent)
                composited = camera.applyingFilter(
                    "CIBlendWithMask",
                    parameters: [
                        kCIInputBackgroundImageKey: camera,
                        kCIInputMaskImageKey: fallback,
                        kCIInputImageKey: sky
                    ]
                ).cropped(to: extent)
            }

            // FPS
            self.statsLock.lock()
            let now = CACurrentMediaTime()
            let dt = now - self.lastFrameTime
            self.lastFrameTime = now
            if dt > 0 { self._fps = self._fps * 0.9 + (1 / dt) * 0.1 }
            self.statsLock.unlock()

            self.outputLock.lock()
            self.latestOutput = composited
            self.latestExtent = extent
            self.outputLock.unlock()
        }
    }

    /// Fallback mask: white (sky) ABOVE the horizon, black (ground)
    /// below. Core Image puts y=0 at the BOTTOM of the image, so "up"
    /// means larger y — the old version had the colours reversed, which
    /// put the stars on the ground and left the real sky untouched.
    /// The demo photo's skyline: average roofs ≈ 35% up, dome ≈ 50%,
    /// so the cut at 56% keeps every silhouette black. The ±2.5% soft
    /// band avoids a razor-straight edge across the frame.
    private static func horizonMask(extent: CGRect) -> CIImage {
        let black = CIColor(red: 0, green: 0, blue: 0)
        guard let f = CIFilter(name: "CILinearGradient") else {
            return CIImage(color: black).cropped(to: extent)
        }
        let horizonY = extent.minY + extent.height * 0.56
        let soft = extent.height * 0.025
        f.setValue(CIVector(x: extent.midX, y: horizonY + soft), forKey: "inputPoint0")
        f.setValue(CIVector(x: extent.midX, y: horizonY - soft), forKey: "inputPoint1")
        f.setValue(CIColor(red: 1, green: 1, blue: 1), forKey: "inputColor0")  // sky
        f.setValue(black, forKey: "inputColor1")                              // ground
        return (f.outputImage ?? CIImage(color: black)).cropped(to: extent)
    }

    /// Convert a CIImage back to a CGImage once (for still/demo sources).
    static func pixelBuffer(from image: CIImage, context: CIContext) -> CVPixelBuffer? {
        let extent = image.extent
        var pb: CVPixelBuffer?
        let attrs: [CFString: Any] = [
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true
        ]
        let status = CVPixelBufferCreate(kCFAllocatorDefault,
                                         Int(extent.width), Int(extent.height),
                                         kCVPixelFormatType_32BGRA,
                                         attrs as CFDictionary, &pb)
        guard status == kCVReturnSuccess, let buffer = pb else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let ctx = CGContext(data: CVPixelBufferGetBaseAddress(buffer),
                                  width: Int(extent.width), height: Int(extent.height),
                                  bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue |
                                      CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        ctx.translateBy(x: 0, y: extent.height)
        ctx.scaleBy(x: 1, y: -1)
        if let cg = context.createCGImage(image, from: extent) {
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: extent.width, height: extent.height))
        }
        return buffer
    }
}
