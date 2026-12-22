//
//  Orientation.swift
//  StarsBack — "where is the phone pointing?" in two interchangeable ways.
//
//  LIVE mode  → MotionPointing: Core Motion attitude (gravity + compass).
//               We chose Core Motion over ARKit deliberately: no extra
//               permission, works in app playgrounds, and the reference
//               frame is already gravity-aligned with a north reference —
//               the Moon-drag calibration absorbs any residual offset.
//  DEMO mode  → ManualPointing: the user drags to look around.
//
//  Both publish a `Pointing` (alt / az / roll of the camera axis).
//

import CoreMotion
import Foundation

protocol PointingProvider: AnyObject {
    var pointing: Pointing { get }
}

/// Residual offset learned by dragging the drawn Moon onto the real one.
/// yaw moves the sky east/west, pitch moves it up/down.
struct CalibrationOffsets {
    var yaw: Double = 0     // degrees
    var pitch: Double = 0   // degrees
}

// MARK: - Live device attitude

final class MotionPointing: PointingProvider {
    private let motion = CMMotionManager()
    private let lock = NSLock()
    private var current = Pointing(alt: 0, az: 180, roll: 0)
    private var fellBack = false

    var available: Bool { motion.isDeviceMotionAvailable }

    var pointing: Pointing {
        lock.lock(); defer { lock.unlock() }
        return current
    }

    func start() {
        guard available, !motion.isDeviceMotionActive else { return }
        motion.deviceMotionUpdateInterval = 1.0 / 60.0
        // Preferred frame: x = true north, z = vertical. If the device can't
        // provide it (no compass fix yet), we fall back to the magnetometer-
        // corrected arbitrary frame — the calibration drag makes up the rest.
        motion.startDeviceMotionUpdates(using: .xTrueNorthZVertical, to: .main) { [weak self] m, _ in
            guard let self else { return }
            if m == nil && !self.fellBack {
                self.fellBack = true
                self.restart(.xArbitraryCorrectedZVertical)
                return
            }
            self.handle(m)
        }
    }

    private func restart(_ frame: CMAttitudeReferenceFrame) {
        motion.stopDeviceMotionUpdates()
        motion.startDeviceMotionUpdates(using: frame, to: .main) { [weak self] m, _ in
            self?.handle(m)
        }
    }

    func stop() {
        motion.stopDeviceMotionUpdates()
    }

    /// Converts the attitude rotation matrix into (alt, az, roll) of the
    /// BACK camera axis. Device frame: x = right edge, y = top edge,
    /// z = out of the screen. World frame (xTrueNorthZVertical): x = North,
    /// y = **West**, z = Up — with z up and x north, y must be west for the
    /// triad to stay right-handed (North × West = Up). The back camera looks
    /// along −z. v_world = R · v_device.
    private func handle(_ m: CMDeviceMotion?) {
        guard let m else { return }
        let r = m.attitude.rotationMatrix      // v_world = R · v_device

        // Camera axis in world (components: North, West, Up)
        let fN = -r.m13
        let fW = -r.m23
        let fU = -r.m33

        let alt = asin(min(max(fU, -1), 1)).degrees
        // Azimuth runs north → east → south → west, but +y here is west,
        // so the east component is −fW.
        let az = (atan2(-fW, fN).degrees + 360).truncatingRemainder(dividingBy: 360)

        // Device "up" (top edge) in world:
        let uN = r.m12, uW = r.m22, uU = r.m32

        // Natural image up = world-up projected perpendicular to the view axis.
        let f = Vec3(x: fN, y: fW, z: fU)
        let naturalUp = (Vec3.up - f * f.dot(Vec3.up)).normalized
        let naturalRight = Vec3.up.cross(f).normalized

        let roll = atan2(uN * naturalRight.x + uW * naturalRight.y + uU * naturalRight.z,
                         uN * naturalUp.x + uW * naturalUp.y + uU * naturalUp.z).degrees

        lock.lock()
        current = Pointing(alt: alt, az: az, roll: roll)
        lock.unlock()
    }
}

// MARK: - Demo / indoor manual looking-around

final class ManualPointing: PointingProvider {
    private let lock = NSLock()
    private var alt: Double = 30
    private var az: Double = 180      // start facing south
    private var roll: Double = 0

    var pointing: Pointing {
        lock.lock(); defer { lock.unlock() }
        return Pointing(alt: alt, az: az, roll: roll)
    }

    /// Finger drag → look around. Content follows the finger, so dragging
    /// right turns the view west (azimuth decreases).
    func drag(dx: Double, dy: Double) {
        lock.lock(); defer { lock.unlock() }
        az = (az - dx * 0.15 + 360).truncatingRemainder(dividingBy: 360)
        alt = min(max(alt - dy * 0.15, -20), 85)
    }
}
