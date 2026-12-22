//
//  RenderView.swift
//  StarsBack — draws the composited frame to screen and handles touch.
//
//  Touch does two different jobs depending on mode:
//   • LIVE: dragging near the drawn Moon = calibration (yaw/pitch offsets)
//   • DEMO: dragging anywhere = look around (ManualPointing)
//
//  Rendering: MTKView + CIContext.render into the drawable. Metal is the
//  fastest way to blit Core Image output; no intermediate UIImage needed.
//

import MetalKit
import SwiftUI
import UIKit

final class SkyMTKView: MTKView {

    var pipeline: Pipeline?

    /// Set by the UI each frame: current mode & interaction state.
    var mode: AppMode = .live
    var moonDragEnabled = true
    var onMoonDrag: ((Double, Double) -> Void)? = nil   // dx, dy in points
    var onSkyDrag: ((Double, Double) -> Void)? = nil    // demo look-around
    var onTap: ((CGPoint, CGSize) -> Void)? = nil      // tap in view coords

    private let ciContext: CIContext?
    private var commandQueue: MTLCommandQueue?

    init(pipeline: Pipeline, context: CIContext) {
        self.pipeline = pipeline
        self.ciContext = context
        super.init(frame: .zero, device: MTLCreateSystemDefaultDevice())
        configure()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    private func configure() {
        guard let device else { return }
        commandQueue = device.makeCommandQueue()
        framebufferOnly = false
        colorPixelFormat = .bgra8Unorm
        isPaused = false
        enableSetNeedsDisplay = false
        preferredFramesPerSecond = 60
        backgroundColor = UIColor(Theme.ink)
        contentMode = .scaleAspectFill
        // MTKView's render loop calls the DELEGATE, not UIView.draw(_:).
        delegate = self
    }

    // MARK: - Drawing (MTKViewDelegate)

    fileprivate func renderFrame() {
        guard let pipeline,
              let drawable = currentDrawable,
              let queue = commandQueue,
              let commandBuffer = queue.makeCommandBuffer(),
              let ciContext else { return }

        guard let (image, _) = pipeline.frame else {
            // Nothing yet: clear to the theme background.
            if let pass = currentRenderPassDescriptor,
               let cmd = commandBuffer.makeRenderCommandEncoder(descriptor: pass) {
                cmd.endEncoding()
            }
            commandBuffer.present(drawable)
            commandBuffer.commit()
            return
        }

        // CIImage is in buffer pixel coords; fit it to the drawable with
        // UNIFORM scale, centred (aspect-FILL): cover the drawable and crop
        // the overflow. The old non-uniform scale stretched the frame —
        // round stars became ovals and the horizon tilted.
        let scaleX = drawableSize.width / max(1, image.extent.width)
        let scaleY = drawableSize.height / max(1, image.extent.height)
        let scale = max(scaleX, scaleY)
        let tx = (drawableSize.width - image.extent.width * scale) / 2
        let ty = (drawableSize.height - image.extent.height * scale) / 2
        let fit = CGAffineTransform(translationX: tx, y: ty).scaledBy(x: scale, y: scale)
        let scaled = image.transformed(by: fit)

        ciContext.render(scaled,
                         to: drawable.texture,
                         commandBuffer: commandBuffer,
                         bounds: CGRect(origin: .zero,
                                        size: CGSize(width: drawableSize.width,
                                                     height: drawableSize.height)),
                         colorSpace: CGColorSpaceCreateDeviceRGB())

        commandBuffer.present(drawable)
        commandBuffer.commit()
    }

    // MARK: - Gestures (handled by the SwiftUI overlay above us)

    /// Touch routing is done by the SwiftUI overlay so that buttons and
    /// panels keep priority; these helpers exist for that overlay.
    func dragMoved(location: CGPoint, translation: CGSize) {
        if mode == .live && moonDragEnabled {
            onMoonDrag?(Double(translation.width), Double(translation.height))
        } else {
            onSkyDrag?(Double(translation.width), Double(translation.height))
        }
    }

    func tap(at point: CGPoint) {
        onTap?(point, bounds.size)
    }
}

// MARK: - MTKViewDelegate (this is what actually drives rendering)

extension SkyMTKView: MTKViewDelegate {
    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        // Nothing to do: we scale the CIImage to the drawable each frame.
    }

    func draw(in view: MTKView) {
        renderFrame()
    }
}

// MARK: - SwiftUI wrapper

struct SkyView: UIViewRepresentable {
    var pipeline: Pipeline
    /// Our Core Image context — deliberately NOT named `context`, because
    /// `makeUIView(context:)` receives SwiftUI's representable context of
    /// the same name, and shadowing it once passed the wrong type.
    var ciContext: CIContext
    var mode: AppMode
    var onMoonDrag: (Double, Double) -> Void
    var onSkyDrag: (Double, Double) -> Void
    var onTap: (CGPoint, CGSize) -> Void

    func makeUIView(context: Self.Context) -> SkyMTKView {
        let view = SkyMTKView(pipeline: pipeline, context: ciContext)
        view.mode = mode
        view.onMoonDrag = onMoonDrag
        view.onSkyDrag = onSkyDrag
        view.onTap = onTap
        return view
    }

    func updateUIView(_ view: SkyMTKView, context: Self.Context) {
        view.mode = mode
        view.onMoonDrag = onMoonDrag
        view.onSkyDrag = onSkyDrag
        view.onTap = onTap
    }
}
