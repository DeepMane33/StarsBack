//
//  AppModel.swift
//  StarsBack — the app's brain: modes, location, wiring, mission scoring.
//
//  Owns:
//   • camera feed + Core Location (offline after first fix; graceful fallback)
//   • live vs demo mode (demo = still photo + drag-to-look, full engine)
//   • the per-frame loop that feeds Pipeline and ticks MissionEngine
//

import AVFoundation
import Combine
import CoreLocation
import Foundation
import ImageIO
import SwiftUI

enum AppMode: String { case live, demo }

final class AppModel: NSObject, ObservableObject {

    // MARK: - Published UI state

    @Published var mode: AppMode = .live
    @Published var darkness: Double = 0.6           // 0 = city, 1 = pristine
    @Published var cameraAuthorized: Bool? = nil    // nil = not yet asked
    @Published var modelReady = false
    @Published var modelError: String? = nil
    @Published var locationKnown = false
    @Published var showCalibrationHint = false
    /// True until the user has seen (and answered) the permission primer.
    @Published var showPrimer: Bool = !UserDefaults.standard.bool(forKey: "starsback.primed.v1")

    // MARK: - Engines

    let missions = MissionEngine()
    var calibration = CalibrationOffsets()

    private var segmenter: SkySegmenter?
    let pipeline: Pipeline
    private let camera = CameraFeed()
    private let motion = MotionPointing()
    private let manual = ManualPointing()
    private let locationManager = CLLocationManager()

    // MARK: - Location (offline once fixed; fallback = dark-friendly default)

    private(set) var latitude = 37.7749        // fallback: San Francisco
    private(set) var longitude = -122.4194
    private var locationOverride: Bool { mode == .demo }

    // MARK: - Demo assets

    private var demoBuffer: CVPixelBuffer?
    private var demoTimer: Timer?
    private var missionTimer: Timer?

    // Gesture bookkeeping
    private var lastDragTranslation = CGSize.zero
    private var pendingTap: CGPoint?
    private var moonDragAccumulated: Double = 0
    /// Live-mode Moon grab (finger-following calibration): where the finger
    /// and the drawn Moon were when the grab began, in view points.
    private var moonGrab: (finger: CGPoint, moon: CGPoint)? = nil

    private var cancellables = Set<AnyCancellable>()

    // MARK: - Init

    override init() {
        // The sky model is compiled + loaded in the background (first
        // run compiles the .mlpackage, which can take a second or two).
        // Until it lands, the pipeline renders with its horizon-mask
        // fallback, so the app is usable from frame one.
        segmenter = nil
        pipeline = Pipeline(segmenter: nil)
        super.init()

        modelReady = false
        modelError = nil
        loadSegmenter()

        // NOTE: nothing permission-related happens here. The system prompts
        // must only appear AFTER the primer screen (see PermissionPrimerView),
        // so the user always knows why they're being asked.
        startLoops()

        // Forward mission-engine changes so SwiftUI re-renders the card.
        missions.objectWillChange
            .sink { [weak self] in self?.objectWillChange.send() }
            .store(in: &cancellables)
    }

    /// Phase 1 step 3: compile (first run) + load the model OFF the main
    /// thread, then hand it to the pipeline.
    private func loadSegmenter() {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var loaded: SkySegmenter?
            var errText: String?
            do {
                loaded = try SkySegmenter()
            } catch {
                // App still runs: pipeline keeps the horizon-mask fallback.
                loaded = nil
                errText = error.localizedDescription
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.segmenter = loaded
                self.pipeline.attachSegmenter(loaded)
                self.modelReady = loaded != nil
                self.modelError = errText
            }
        }
    }

    // MARK: - Permission flow

    /// Called from ContentView.onAppear. Returning users (already primed)
    /// go straight in; first-time users see the primer instead.
    func startOnAppear() {
        if showPrimer { return }          // primer will trigger startLive()
        startLive()
    }

    /// User tapped "Allow & start" — now it's safe to hit the system prompts.
    func primerAccepted() {
        UserDefaults.standard.set(true, forKey: "starsback.primed.v1")
        showPrimer = false
        startLive()
    }

    /// User chose demo mode — no camera, no location, no motion needed.
    func primerSkipped() {
        UserDefaults.standard.set(true, forKey: "starsback.primed.v1")
        showPrimer = false
        setMode(.demo)
    }

    private func startLive() {
        configureLocation()
        startCamera()
    }

    // MARK: - Camera

    func startCamera() {
        camera.onFrame = { [weak self] buffer in
            self?.ingestCameraFrame(buffer)
        }
        camera.start { [weak self] granted in
            DispatchQueue.main.async { self?.cameraAuthorized = granted }
        }
        motion.start()   // device attitude feeds the star field's pointing
    }

    func stopCamera() { camera.stop() }

    private func ingestCameraFrame(_ buffer: CVPixelBuffer) {
        let input = makeInput()
        pipeline.ingest(buffer, input: input)
    }

    // MARK: - Location

    private func configureLocation() {
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyKilometer
        locationManager.requestWhenInUseAuthorization()
        locationManager.startUpdatingLocation()
    }

    // MARK: - Loops

    private func startLoops() {
        // Mission scoring at 10 Hz — plenty for taps and thresholds.
        missionTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            self?.tickMissions()
        }
        missionTimer?.tolerance = 0.02
    }

    func setMode(_ newMode: AppMode) {
        guard newMode != mode else { return }
        mode = newMode

        if newMode == .demo {
            stopCamera()
            motion.stop()
            prepareDemo()
            startDemoLoop()
        } else {
            stopDemoLoop()
            motion.start()
            startCamera()
        }
    }

    // MARK: - Demo mode

    private func prepareDemo() {
        guard demoBuffer == nil else { return }
        // Load the bundled still photo (placeholder art) into a pixel buffer.
        var url = Bundle.main.url(forResource: "DemoPhoto", withExtension: "jpg")
        if url == nil { url = Bundle.main.url(forResource: "DemoPhoto", withExtension: nil) }

        var image: CGImage?
        if let u = url, let src = CGImageSourceCreateWithURL(u as CFURL, nil) {
            image = CGImageSourceCreateImageAtIndex(src, 0, nil)
        }

        if let cg = image {
            let ci = CIImage(cgImage: cg)
            demoBuffer = Pipeline.pixelBuffer(from: ci, context: CIContext())
        }
        // If the photo is missing entirely, pipeline renders with mask = nil;
        // the sky engine still runs, so demo mode never dies.
    }

    private func startDemoLoop() {
        stopDemoLoop()
        demoTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 15.0, repeats: true) { [weak self] _ in
            guard let self, let buf = self.demoBuffer else { return }
            self.pipeline.ingestStill(buf, input: self.makeInput())
        }
        demoTimer?.tolerance = 0.03
    }

    private func stopDemoLoop() {
        demoTimer?.invalidate()
        demoTimer = nil
    }

    // MARK: - Input assembly

    private func makeInput() -> PipelineInput {
        let pointing = mode == .live ? motion.pointing : manual.pointing
        return PipelineInput(
            date: Date(),
            latitude: locationOverride ? 37.7749 : latitude,
            longitude: locationOverride ? -122.4194 : longitude,
            pointing: pointing,
            calibration: calibration,
            darkness: darkness,
            fieldOfView: camera.fieldOfView,
            highlights: makeHighlights()
        )
    }

    private func makeHighlights() -> SkyHighlights {
        var h = SkyHighlights()
        if missions.isActiveTrace,
           let mission = missionListTrace(missions.active) {
            h.traceSequence = StarCatalogue.resolvedTrace(mission)
            h.traceFound = missions.currentTraceFound
        }
        if case .findObject(let obj) = missions.active.kind, !missions.celebrated {
            h.target = targetFor(obj)
        }
        return h
    }

    private func missionListTrace(_ m: Mission) -> Constellation? {
        guard case .traceConstellation(let id) = m.kind else { return nil }
        return StarCatalogue.constellations.first { $0.id == id }
    }

    private func targetFor(_ obj: MissionKind.ObjectKind) -> (ra: Double, dec: Double, label: String)? {
        let date = Date()
        switch obj {
        case .moon:
            let m = Ephemeris.moon(date: date)
            return (m.ra, m.dec, "Moon")
        case .venus:
            let p = Ephemeris.planet(.venus, date: date)
            return (p.ra, p.dec, "Venus")
        case .jupiter:
            let p = Ephemeris.planet(.jupiter, date: date)
            return (p.ra, p.dec, "Jupiter")
        case .brightestStar:
            let s = StarCatalogue.stars.first!
            return (s.ra, s.dec, s.name.isEmpty ? "Star" : s.name)
        }
    }

    // MARK: - Mission scoring

    private func tickMissions() {
        // Surface the "drag the Moon" hint only while that mission is live.
        if case .calibrateDrag = missions.active.kind {
            showCalibrationHint = !missions.celebrated
        } else if showCalibrationHint {
            showCalibrationHint = false
        }

        let extent = pipeline.frame?.extent ?? CGRect(x: 0, y: 0, width: 720, height: 1280)
        let params = SkyRenderParams(
            date: Date(),
            latitude: locationOverride ? 37.7749 : latitude,
            longitude: locationOverride ? -122.4194 : longitude,
            pointing: mode == .live ? motion.pointing : manual.pointing,
            calibration: calibration,
            darkness: darkness,
            fieldOfView: camera.fieldOfView,
            extent: extent
        )
        let proj = params.projection()

        var ctx = MissionContext(
            darkness: darkness,
            skyVisible: pipeline.frame != nil,
            moonDragDistance: moonDragAccumulated,
            tapPoint: pendingTap,
            viewSize: extent.size
        )
        pendingTap = nil

        // Screen positions of mission objects (view = buffer coords here;
        // the SwiftUI overlay converts to its own space on hit-test).
        if let t = targetFor(.moon), let p = project(ra: t.ra, dec: t.dec, params: params, proj: proj) {
            ctx.objectPositions[.moon] = p
        }
        if let t = targetFor(.venus), let p = project(ra: t.ra, dec: t.dec, params: params, proj: proj) {
            ctx.objectPositions[.venus] = p
        }
        if let t = targetFor(.jupiter), let p = project(ra: t.ra, dec: t.dec, params: params, proj: proj) {
            ctx.objectPositions[.jupiter] = p
        }
        if let t = targetFor(.brightestStar), let p = project(ra: t.ra, dec: t.dec, params: params, proj: proj) {
            ctx.objectPositions[.brightestStar] = p
        }

        // Trace positions in order
        if missions.isActiveTrace, let con = missionListTrace(missions.active) {
            for star in StarCatalogue.resolvedTrace(con) {
                if let p = project(ra: star.ra, dec: star.dec, params: params, proj: proj) {
                    ctx.tracePositions.append(p)
                } else {
                    ctx.tracePositions.append(CGPoint(x: -9999, y: -9999)) // offscreen: un-tappable
                }
            }
        }

        missions.tick(ctx)
    }

    private func project(ra: Double, dec: Double, params: SkyRenderParams, proj: CameraProjection) -> CGPoint? {
        let lst = localSiderealDegrees(jd: julianDate(from: params.date), longitudeEast: params.longitude)
        let (alt, az) = equatorialToHorizontal(raDeg: ra, decDeg: dec,
                                               latitudeDeg: params.latitude, lstDeg: lst)
        guard alt > 0 else { return nil }
        let ca = cos(alt.radians)
        let v = Vec3(x: ca * cos(az.radians), y: ca * sin(az.radians), z: sin(alt.radians))
        guard let p = proj.project(v) else { return nil }
        return CGPoint(x: p.x, y: p.y)
    }

    // MARK: - Gestures (called from the SwiftUI overlay)

    func dragChanged(location: CGPoint, translation: CGSize, viewSize: CGSize) {
        let dx = translation.width - lastDragTranslation.width
        let dy = translation.height - lastDragTranslation.height
        lastDragTranslation = translation

        if mode == .demo {
            manual.drag(dx: Double(dx), dy: Double(dy))
            moonDragAccumulated += Double(abs(dx) + abs(dy))
            return
        }

        // LIVE: calibration only starts by grabbing the drawn Moon — a stray
        // swipe across the sky must not move the sky. `translation == .zero`
        // is true only on the gesture's first event, so the grab decision is
        // made once, at touch-down.
        if moonGrab == nil {
            guard translation == .zero,
                  let moon = moonScreenPoint(viewSize: viewSize),
                  hypot(location.x - moon.x, location.y - moon.y) < 55 else { return }
            moonGrab = (location, moon)
            return
        }
        guard let grab = moonGrab else { return }

        // Finger-following: the Moon sticks under the finger. Aim for the
        // Moon's start position + how far the finger has travelled, then step
        // yaw/pitch so the drawn Moon lands there (one Newton step per event).
        let target = CGPoint(x: grab.moon.x + (location.x - grab.finger.x),
                             y: grab.moon.y + (location.y - grab.finger.y))
        guard let cur = moonScreenPoint(viewSize: viewSize) else { return }
        let ex = target.x - cur.x, ey = target.y - cur.y
        let (dYaw, dPitch) = moonFollowStep(errorX: ex, errorY: ey, viewSize: viewSize)
        calibration.yaw = wrapDegrees(calibration.yaw + dYaw)
        calibration.pitch = min(max(calibration.pitch + dPitch, -60), 60)
        moonDragAccumulated += Double(abs(dx) + abs(dy))
    }

    func dragEnded() {
        lastDragTranslation = .zero
        moonGrab = nil
    }

    /// Where the drawn Moon sits, in view points — the same projection the
    /// renderer uses (calibration folded in), then buffer → view mapping,
    /// the inverse of tap()'s. Matches drawMoon's `alt > -2` so everything
    /// the kid can see is grabbable.
    private func moonScreenPoint(viewSize: CGSize) -> CGPoint? {
        guard let extent = pipeline.frame?.extent else { return nil }
        let date = Date()
        let params = SkyRenderParams(
            date: date,
            latitude: locationOverride ? 37.7749 : latitude,
            longitude: locationOverride ? -122.4194 : longitude,
            pointing: mode == .live ? motion.pointing : manual.pointing,
            calibration: calibration,
            darkness: darkness,
            fieldOfView: camera.fieldOfView,
            extent: extent
        )
        let moon = Ephemeris.moon(date: date)
        let lst = localSiderealDegrees(jd: julianDate(from: date), longitudeEast: params.longitude)
        let (alt, az) = equatorialToHorizontal(raDeg: moon.ra, decDeg: moon.dec,
                                               latitudeDeg: params.latitude, lstDeg: lst)
        guard alt > -2 else { return nil }
        let ca = cos(alt.radians)
        let v = Vec3(x: ca * cos(az.radians), y: ca * sin(az.radians), z: sin(alt.radians))
        guard let p = params.projection().project(v) else { return nil }
        return bufferToView(CGPoint(x: p.x, y: p.y), viewSize: viewSize, extent: extent)
    }

    /// One Newton step toward moving the drawn Moon by (errorX, errorY) view
    /// points: nudge yaw/pitch by 1° each to see how many pixels per degree
    /// the Moon moves, solve the 2×2, and clamp so a bad frame can't fling
    /// the sky across the screen.
    private func moonFollowStep(errorX: Double, errorY: Double,
                                viewSize: CGSize) -> (Double, Double) {
        let yaw0 = calibration.yaw, pitch0 = calibration.pitch
        guard let p0 = moonScreenPoint(viewSize: viewSize) else { return (0, 0) }
        calibration.yaw = yaw0 + 1
        let px = moonScreenPoint(viewSize: viewSize)
        calibration.yaw = yaw0
        calibration.pitch = pitch0 + 1
        let py = moonScreenPoint(viewSize: viewSize)
        calibration.pitch = pitch0
        guard let px, let py else { return (0, 0) }

        let ax = px.x - p0.x, ay = px.y - p0.y      // pixels per ° yaw
        let bx = py.x - p0.x, by = py.y - p0.y      // pixels per ° pitch
        let det = ax * by - ay * bx
        guard abs(det) > 1e-6 else { return (0, 0) }
        let dYaw = (errorX * by - errorY * bx) / det
        let dPitch = (ax * errorY - ay * errorX) / det
        return (max(-15, min(15, dYaw)), max(-15, min(15, dPitch)))
    }

    private func wrapDegrees(_ a: Double) -> Double {
        let w = (a + 360).truncatingRemainder(dividingBy: 360)
        return w < 0 ? w + 360 : w
    }

    func tap(at viewPoint: CGPoint, viewSize: CGSize) {
        // Aspect-fill inverse: uniform scale, centred, overflow cropped —
        // the exact inverse of how RenderView fits the frame to the view.
        guard let extent = pipeline.frame?.extent else { return }
        pendingTap = viewToBuffer(viewPoint, viewSize: viewSize, extent: extent)
    }

    /// View points → buffer coords (aspect-fill inverse).
    private func viewToBuffer(_ p: CGPoint, viewSize: CGSize, extent: CGRect) -> CGPoint {
        let s = fitScale(viewSize, extent)
        let tx = (viewSize.width - extent.width * s) / 2
        let ty = (viewSize.height - extent.height * s) / 2
        return CGPoint(x: (p.x - tx) / s, y: (p.y - ty) / s)
    }

    /// Buffer coords → view points (RenderView's aspect-fill fit).
    private func bufferToView(_ p: CGPoint, viewSize: CGSize, extent: CGRect) -> CGPoint {
        let s = fitScale(viewSize, extent)
        let tx = (viewSize.width - extent.width * s) / 2
        let ty = (viewSize.height - extent.height * s) / 2
        return CGPoint(x: p.x * s + tx, y: p.y * s + ty)
    }

    /// Uniform cover-scale: the larger of the two axis scales.
    private func fitScale(_ viewSize: CGSize, _ extent: CGRect) -> CGFloat {
        max(viewSize.width / max(1, extent.width),
            viewSize.height / max(1, extent.height))
    }
}

// MARK: - CLLocationManagerDelegate

extension AppModel: CLLocationManagerDelegate {
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.last, !locationOverride else { return }
        latitude = loc.coordinate.latitude
        longitude = loc.coordinate.longitude
        if !locationKnown {
            locationKnown = true
            locationManager.stopUpdatingLocation()   // one good fix is enough
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // No fix (simulator, denied): keep the fallback city — app still works.
    }
}
