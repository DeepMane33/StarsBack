//
//  SkyRenderer.swift
//  StarsBack — paints the entire sky into a bitmap: background glow,
//  Milky Way, stars (magnitude-faithful), Moon (real phase), planets,
//  and mission markers. The masked-in "replacement sky".
//
//  Draws at HALF resolution then upscales — stars are tiny points, this
//  costs a quarter of the pixels, and the softening looks natural.
//
//  Coordinate note: the bitmap context is flipped once (y-down) so it
//  matches screen space AND UIKit text drawing. All projection maths
//  produces y-down points, so everything agrees.
//

import CoreGraphics
import UIKit
import SwiftUI
import Foundation

struct SkyRenderParams {
    var date: Date
    var latitude: Double
    var longitude: Double
    var pointing: Pointing          // raw device pointing
    var calibration: CalibrationOffsets
    var darkness: Double            // 0 = city sky, 1 = no light pollution
    var fieldOfView: Double         // degrees (sensor long side)
    var extent: CGRect              // full-res frame the mask lives in

    /// Device pointing with calibration folded in.
    var effectivePointing: Pointing {
        Pointing(alt: pointing.alt + calibration.pitch,
                 az: (pointing.az + calibration.yaw + 360).truncatingRemainder(dividingBy: 360),
                 roll: pointing.roll)
    }

    /// Full-resolution projection (used for tap hit-testing).
    func projection() -> CameraProjection {
        let longSide = max(extent.width, extent.height)
        return CameraProjection(pointing: effectivePointing,
                                focal: focalPixels(fieldOfViewDeg: fieldOfView, bufferLongSide: longSide),
                                width: extent.width, height: extent.height)
    }
}

/// What the mission system wants emphasised inside the sky layer.
struct SkyHighlights {
    var traceSequence: [Star] = []
    var traceFound: Int = 0
    var target: (ra: Double, dec: Double, label: String)? = nil
    static let none = SkyHighlights()
}

final class SkyRenderer {

    private struct Drawn {
        let ctx: CGContext
        let proj: CameraProjection
        let lst: Double
        let lat: Double
        let darkness: Double
        let date: Date
    }

    private var bitmap: CGContext?
    private var bitmapSize = CGSize.zero
    private var glowCache: [UInt32: CGGradient] = [:]

    // Highlight state, set by the mission system before each render.
    private var pendingTrace: [Star] = []
    private var pendingFound = 0
    private var pendingTarget: (ra: Double, dec: Double, label: String)?

    func setHighlights(_ h: SkyHighlights) {
        pendingTrace = h.traceSequence
        pendingFound = h.traceFound
        pendingTarget = h.target
    }

    // MARK: - Public entry

    /// Renders the sky for `params` at FULL extent, ready to be blended
    /// through the sky mask.
    func render(_ params: SkyRenderParams, highlights: SkyHighlights = .none) -> CIImage {
        setHighlights(highlights)
        let full = params.extent
        guard full.width >= 4, full.height >= 4 else {
            return CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 0)).cropped(to: full)
        }

        let scale = 0.5
        let halfSize = CGSize(width: Int(full.width * scale), height: Int(full.height * scale))
        let ctx = context(size: halfSize)
        ctx.clear(CGRect(origin: .zero, size: halfSize))

        let longSide = max(full.width, full.height)
        let proj = CameraProjection(
            pointing: params.effectivePointing,
            focal: focalPixels(fieldOfViewDeg: params.fieldOfView, bufferLongSide: longSide) * scale,
            width: halfSize.width, height: halfSize.height
        )

        let jd = julianDate(from: params.date)
        let lst = localSiderealDegrees(jd: jd, longitudeEast: params.longitude)

        let d = Drawn(ctx: ctx, proj: proj, lst: lst, lat: params.latitude,
                      darkness: params.darkness, date: params.date)

        drawBackground(d)
        drawMilkyWay(d)
        drawStars(d, params: params)
        drawPlanets(d, params: params)
        drawMoon(d, params: params)
        drawHighlights(d)

        guard let image = ctx.makeImage() else {
            return CIImage(color: CIColor(red: 0, green: 0, blue: 0, alpha: 0)).cropped(to: full)
        }
        return CIImage(cgImage: image)
            .transformed(by: CGAffineTransform(scaleX: 1 / scale, y: 1 / scale))
            .cropped(to: full)
    }

    // MARK: - Background (city glow → dark night)

    private func drawBackground(_ d: Drawn) {
        let t = d.darkness
        let top = mix((0.14, 0.10, 0.20), (0.025, 0.016, 0.055), t)
        let bottom = mix((0.30, 0.23, 0.38), (0.075, 0.055, 0.13), t)
        let rect = CGRect(origin: .zero, size: CGSize(width: d.ctx.width, height: d.ctx.height))
        let space = CGColorSpaceCreateDeviceRGB()

        if let grad = CGGradient(colorsSpace: space,
                                 colors: [UIColor(red: top.0, green: top.1, blue: top.2, alpha: 1).cgColor,
                                          UIColor(red: bottom.0, green: bottom.1, blue: bottom.2, alpha: 1).cgColor] as CFArray,
                                 locations: [0, 1]) {
            d.ctx.drawLinearGradient(grad, start: CGPoint(x: rect.midX, y: 0),
                                     end: CGPoint(x: rect.midX, y: rect.maxY), options: [])
        }

        // Light-pollution band hugging the horizon — strong when darkness is low.
        let glowAlpha = (1 - t) * 0.55
        if glowAlpha > 0.01,
           let glow = CGGradient(colorsSpace: space,
                                 colors: [UIColor(red: 0.55, green: 0.38, blue: 0.34, alpha: glowAlpha).cgColor,
                                          UIColor(red: 0.55, green: 0.38, blue: 0.34, alpha: 0).cgColor] as CFArray,
                                 locations: [0, 1]) {
            let h = rect.height * 0.35
            d.ctx.saveGState()
            d.ctx.clip(to: CGRect(x: 0, y: rect.maxY - h, width: rect.width, height: h))
            d.ctx.drawLinearGradient(glow, start: CGPoint(x: rect.midX, y: rect.maxY),
                                     end: CGPoint(x: rect.midX, y: rect.maxY - h), options: [])
            d.ctx.restoreGState()
        }
    }

    // MARK: - Milky Way (procedural → zero licence issues)

    private func drawMilkyWay(_ d: Drawn) {
        let strength = smoothstep(0.35, 0.85, d.darkness)
        guard strength > 0.02 else { return }

        // Galactic equator as a great circle: G = direction of the galactic
        // centre, node = pole × G; points are G·cos l + node·sin l.
        let g = equatorialVector(ra: 266.40, dec: -28.94)
        let n = equatorialVector(ra: 192.85948, dec: 27.12825)
        let node = n.cross(g).normalized

        let radius = d.proj.focal * 0.16
        d.ctx.setBlendMode(.plusLighter)      // light accumulates, never clips
        defer { d.ctx.setBlendMode(.normal); d.ctx.setAlpha(1) }

        var l = 0.0
        while l < 360 {
            let p = g * cos(l.radians) + node * sin(l.radians)
            let ra = atan2(p.y, p.x).degrees
            let dec = asin(min(max(p.z, -1), 1)).degrees
            let (alt, az) = equatorialToHorizontal(raDeg: ra, decDeg: dec,
                                                   latitudeDeg: d.lat, lstDeg: d.lst)
            // Project via alt/az (world N-E-U frame) — NOT the raw
            // equatorial vector, which lives in a different frame.
            if alt > -4, let pt = d.proj.project(dirFromAltAz(alt: alt, az: az)) {
                let fade = smoothstep(-2, 12, alt)
                d.ctx.setAlpha(0.05 * strength * fade)
                glow(at: pt, radius: radius, color: (0.72, 0.70, 0.85), in: d.ctx)
            }
            l += 2.5
        }
    }

    // MARK: - Stars

    private func drawStars(_ d: Drawn, params: SkyRenderParams) {
        // Faintness limit comes from the slider AND the Moon:
        // moonlight lifts the sky background → faint stars vanish.
        let baseLimit = 3.6 + (7.0 - 3.6) * d.darkness
        let moon = Ephemeris.moon(date: params.date)
        let moonAlt = equatorialToHorizontal(raDeg: moon.ra, decDeg: moon.dec,
                                             latitudeDeg: d.lat, lstDeg: d.lst).alt
        let moonCut = moonAlt > 0 ? moon.illumination * min(1, moonAlt / 40) * 2.0 : 0
        let limit = baseLimit - moonCut

        for star in StarCatalogue.stars {
            let (alt, az) = equatorialToHorizontal(raDeg: star.ra, decDeg: star.dec,
                                                   latitudeDeg: d.lat, lstDeg: d.lst)
            guard alt > -0.5 else { continue }                    // below horizon
            let vis = clamp((limit - star.mag) / 1.5, 0, 1)       // fades at the limit
            guard vis > 0.01 else { continue }

            let horizonFade = smoothstep(0, 6, alt)               // haze near horizon
            let brightness = pow(10, -0.4 * (star.mag - 1.0))
            let alpha = pow(brightness, 0.35) * vis * horizonFade * (0.35 + 0.65 * d.darkness)
            guard alpha > 0.02,
                  let pt = d.proj.project(dirFromAltAz(alt: alt, az: az)) else { continue }

            let color = starColor(bv: star.bv)
            let radius = 0.9 + 2.4 * pow(alpha, 0.7)

            if alpha > 0.45 {
                d.ctx.setAlpha(alpha * 0.45)                      // soft glare halo
                glow(at: pt, radius: radius * 3.2, color: color, in: d.ctx)
            }
            d.ctx.setAlpha(alpha)
            fillCircle(at: pt, radius: radius, color: color, in: d.ctx)
        }
        d.ctx.setAlpha(1)
    }

    // MARK: - Planets

    private func drawPlanets(_ d: Drawn, params: SkyRenderParams) {
        for planet in Planet.allCases {
            let (ra, dec) = Ephemeris.planet(planet, date: params.date)
            let (alt, az) = equatorialToHorizontal(raDeg: ra, decDeg: dec,
                                                   latitudeDeg: d.lat, lstDeg: d.lst)
            guard alt > 0, let pt = d.proj.project(dirFromAltAz(alt: alt, az: az)) else { continue }

            let color = planetColor(planet)
            let radius = 2.2 + max(0, 1.0 - planet.displayMagnitude) * 0.8

            d.ctx.setAlpha(0.4)
            glow(at: pt, radius: radius * 3.5, color: color, in: d.ctx)
            d.ctx.setAlpha(1)
            fillCircle(at: pt, radius: radius, color: color, in: d.ctx)
            drawLabel(planet.displayName, at: pt, radius: radius, in: d.ctx)
        }
    }

    // MARK: - Moon (real phase, exaggerated size for touch)

    private func drawMoon(_ d: Drawn, params: SkyRenderParams) {
        let moon = Ephemeris.moon(date: params.date)
        let (alt, az) = equatorialToHorizontal(raDeg: moon.ra, decDeg: moon.dec,
                                               latitudeDeg: d.lat, lstDeg: d.lst)
        guard alt > -2, let pt = d.proj.project(dirFromAltAz(alt: alt, az: az)) else { return }

        // Real Moon ≈ 0.5° across; we draw ~2.5× so kids can SEE and DRAG it.
        let r = max(7.0, d.proj.focal * 0.014)

        d.ctx.setAlpha(0.10 + moon.illumination * 0.22)
        glow(at: pt, radius: r * 4.5, color: (0.85, 0.83, 0.75), in: d.ctx)
        d.ctx.setAlpha(1)

        drawLimb(ctx: d.ctx, center: pt, radius: r,
                 illumination: moon.illumination, waxing: moon.waxing)
        drawLabel("Moon", at: pt, radius: r, in: d.ctx)
    }

    /// Draws the lunar disc with its terminator (the phase line).
    /// Geometry: dark base disc → clip → lit half-disc + terminator ellipse.
    private func drawLimb(ctx: CGContext, center: CGPoint, radius: Double,
                          illumination k: Double, waxing: Bool) {
        let r = CGFloat(radius)
        let dark = UIColor(red: 0.16, green: 0.14, blue: 0.20, alpha: 1)
        let lit = UIColor(red: 0.93, green: 0.90, blue: 0.80, alpha: 1)
        let litRight = waxing   // northern hemisphere: waxing lights the right side

        ctx.saveGState()
        ctx.addEllipse(in: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
        ctx.clip()

        ctx.setFillColor(dark.cgColor)
        ctx.fill(CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))

        // Lit half: from the top pole around the lit side to the bottom pole.
        let top = CGPoint(x: center.x, y: center.y - r)
        ctx.move(to: top)
        ctx.addArc(center: center, radius: r,
                   startAngle: -.pi / 2, endAngle: .pi / 2,
                   clockwise: litRight)

        // Terminator: elliptical arc back up. rx shrinks toward full moon.
        // Bulges toward the lit side when a crescent, away when gibbous.
        let rx = max(0.0001, r * CGFloat(abs(1 - 2 * k)))
        let bulgesLeft = litRight ? (k > 0.5) : (k < 0.5)
        ctx.saveGState()
        ctx.translateBy(x: center.x, y: center.y)
        ctx.scaleBy(x: rx / r, y: 1)
        ctx.addArc(center: .zero, radius: r,
                   startAngle: .pi / 2, endAngle: -.pi / 2,
                   clockwise: bulgesLeft)
        ctx.restoreGState()

        ctx.setFillColor(lit.cgColor)
        ctx.fillPath()
        ctx.restoreGState()

        ctx.setStrokeColor(UIColor.white.withAlphaComponent(0.25).cgColor)
        ctx.setLineWidth(0.8)
        ctx.strokeEllipse(in: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
    }

    // MARK: - Mission markers (drawn INSIDE the sky so the mask hides
    //          anything actually standing behind a building)

    private func drawHighlights(_ d: Drawn) {
        for (i, star) in pendingTrace.enumerated() {
            let (alt, az) = equatorialToHorizontal(raDeg: star.ra, decDeg: star.dec,
                                                   latitudeDeg: d.lat, lstDeg: d.lst)
            guard alt > 0, let pt = d.proj.project(dirFromAltAz(alt: alt, az: az)) else { continue }
            let found = i < pendingFound
            ring(at: pt, radius: 7, color: found ? .gold : .lavender, filled: found, in: d.ctx)
            drawLabel("\(i + 1)", at: pt, radius: 7, in: d.ctx, small: true)
        }

        if let target = pendingTarget {
            let (alt, az) = equatorialToHorizontal(raDeg: target.ra, decDeg: target.dec,
                                                   latitudeDeg: d.lat, lstDeg: d.lst)
            guard alt > 0, let pt = d.proj.project(dirFromAltAz(alt: alt, az: az)) else { return }
            ring(at: pt, radius: 16, color: .gold, filled: false, in: d.ctx, width: 1.6)
            d.ctx.setStrokeColor(UIColor(Theme.gold).withAlphaComponent(0.8).cgColor)
            d.ctx.setLineWidth(1.4)
            for dir in [CGPoint(x: 1, y: 0), CGPoint(x: -1, y: 0),
                        CGPoint(x: 0, y: 1), CGPoint(x: 0, y: -1)] {
                d.ctx.move(to: CGPoint(x: pt.x + dir.x * 20, y: pt.y + dir.y * 20))
                d.ctx.addLine(to: CGPoint(x: pt.x + dir.x * 26, y: pt.y + dir.y * 26))
            }
            d.ctx.strokePath()
            drawLabel(target.label, at: pt, radius: 26, in: d.ctx)
        }
    }

    // MARK: - Drawing primitives

    private func dirFromAltAz(alt: Double, az: Double) -> Vec3 {
        let ca = cos(alt.radians)
        return Vec3(x: ca * cos(az.radians), y: ca * sin(az.radians), z: sin(alt.radians))
    }

    private func fillCircle(at p: CGPoint, radius: Double,
                            color: (Double, Double, Double), in ctx: CGContext) {
        let r = CGFloat(radius)
        ctx.setFillColor(red: CGFloat(color.0), green: CGFloat(color.1),
                         blue: CGFloat(color.2), alpha: 1)
        ctx.fillEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
    }

    /// Soft radial glow. Gradients are cached by colour — alpha comes from
    /// the context, so the cache stays tiny.
    private func glow(at p: CGPoint, radius: Double, color: (Double, Double, Double),
                      in ctx: CGContext) {
        let key = UInt32(color.0 * 255) << 16 | UInt32(color.1 * 255) << 8 | UInt32(color.2 * 255)
        let grad: CGGradient
        if let cached = glowCache[key] {
            grad = cached
        } else {
            let c0 = UIColor(red: color.0, green: color.1, blue: color.2, alpha: 1).cgColor
            let c1 = UIColor(red: color.0, green: color.1, blue: color.2, alpha: 0).cgColor
            grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                              colors: [c0, c1] as CFArray, locations: [0, 1])!
            glowCache[key] = grad
        }
        let r = CGFloat(radius)
        ctx.drawRadialGradient(grad,
                               startCenter: p, startRadius: 0,
                               endCenter: p, endRadius: r,
                               options: .drawsAfterEndLocation)
    }

    private func ring(at p: CGPoint, radius: CGFloat, color: RingColor,
                      filled: Bool, in ctx: CGContext, width: CGFloat = 1.4) {
        let uiColor = UIColor(color == .gold ? Theme.gold : Theme.lavender)
        let rect = CGRect(x: p.x - radius, y: p.y - radius,
                          width: radius * 2, height: radius * 2)
        if filled {
            ctx.setFillColor(uiColor.withAlphaComponent(0.9).cgColor)
            ctx.fillEllipse(in: rect)
        } else {
            ctx.setStrokeColor(uiColor.cgColor)
            ctx.setLineWidth(width)
            ctx.strokeEllipse(in: rect)
        }
    }
    enum RingColor { case gold, lavender }

    private func drawLabel(_ text: String, at p: CGPoint, radius: Double,
                           in ctx: CGContext, small: Bool = false) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: small ? 9 : 11, weight: .semibold),
            .foregroundColor: UIColor.white.withAlphaComponent(small ? 0.9 : 0.7)
        ]
        let str = NSString(string: text)
        let size = str.size(withAttributes: attrs)
        // NSString.draw renders into the CURRENT UIKit context — push ours
        // so the text lands in the sky bitmap, not wherever UIKit last drew.
        UIGraphicsPushContext(ctx)
        str.draw(at: CGPoint(x: p.x - size.width / 2, y: p.y + CGFloat(radius) + 3),
                 withAttributes: attrs)
        UIGraphicsPopContext()
    }

    // MARK: - Colour mapping

    private func starColor(bv: Double) -> (Double, Double, Double) {
        // B−V anchors: blue-white (−0.3) → white (0) → yellow (0.6) → orange (1.6)
        if bv <= 0 { return (0.78, 0.84, 1.0) }
        if bv < 0.6 { return mix((0.95, 0.95, 1.0), (1.0, 0.94, 0.80), bv / 0.6) }
        return mix((1.0, 0.94, 0.80), (1.0, 0.78, 0.60), min(1, (bv - 0.6) / 1.0))
    }

    private func planetColor(_ p: Planet) -> (Double, Double, Double) {
        switch p {
        case .mercury: return (0.85, 0.84, 0.80)
        case .venus:   return (1.00, 0.96, 0.84)
        case .mars:    return (1.00, 0.72, 0.55)
        case .jupiter: return (0.94, 0.87, 0.75)
        case .saturn:  return (0.95, 0.90, 0.72)
        }
    }

    // MARK: - Math utilities

    private func mix(_ a: (Double, Double, Double), _ b: (Double, Double, Double),
                     _ t: Double) -> (Double, Double, Double) {
        (a.0 + (b.0 - a.0) * t, a.1 + (b.1 - a.1) * t, a.2 + (b.2 - a.2) * t)
    }

    private func clamp(_ v: Double, _ lo: Double, _ hi: Double) -> Double {
        min(max(v, lo), hi)
    }

    private func smoothstep(_ edge0: Double, _ edge1: Double, _ x: Double) -> Double {
        let t = clamp((x - edge0) / (edge1 - edge0), 0, 1)
        return t * t * (3 - 2 * t)
    }

    private func equatorialVector(ra: Double, dec: Double) -> Vec3 {
        let cd = cos(dec.radians)
        return Vec3(x: cd * cos(ra.radians), y: cd * sin(ra.radians), z: sin(dec.radians))
    }

    /// Half-res bitmap, created once and reused. Flipped to y-down so
    /// projection maths and UIKit text share one coordinate space.
    private func context(size: CGSize) -> CGContext {
        if let bitmap, bitmapSize == size { return bitmap }
        let ctx = CGContext(data: nil, width: Int(size.width), height: Int(size.height),
                            bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.translateBy(x: 0, y: size.height)
        ctx.scaleBy(x: 1, y: -1)
        ctx.setShouldAntialias(true)
        bitmap = ctx
        bitmapSize = size
        return ctx
    }
}
