//
//  Astronomy.swift
//  StarsBack — the math that puts the sky in the right place.
//
//  The chain, end to end:
//     UTC time + longitude  →  Local Sidereal Time
//     star (RA, Dec) + LST + latitude  →  alt/az (where it is in *your* sky)
//     device pointing (alt, az, roll)  →  camera basis  →  pixel on screen
//
//  Everything here is pure functions — no state, easy to reason about,
//  easy to unit-test. Angles are DEGREES unless marked otherwise.
//

import CoreGraphics
import Foundation

extension Double {
    var radians: Double { self * .pi / 180 }
    var degrees: Double { self * 180 / .pi }
}

// MARK: - Small vector (world frame: x = North, y = East, z = Up)

struct Vec3 {
    var x: Double, y: Double, z: Double

    static let north = Vec3(x: 1, y: 0, z: 0)
    static let up    = Vec3(x: 0, y: 0, z: 1)

    static func + (a: Vec3, b: Vec3) -> Vec3 { Vec3(x: a.x + b.x, y: a.y + b.y, z: a.z + b.z) }
    static func - (a: Vec3, b: Vec3) -> Vec3 { Vec3(x: a.x - b.x, y: a.y - b.y, z: a.z - b.z) }
    static func * (a: Vec3, s: Double) -> Vec3 { Vec3(x: a.x * s, y: a.y * s, z: a.z * s) }

    func dot(_ o: Vec3) -> Double { x * o.x + y * o.y + z * o.z }

    func cross(_ o: Vec3) -> Vec3 {
        Vec3(x: y * o.z - z * o.y,
             y: z * o.x - x * o.z,
             z: x * o.y - y * o.x)
    }

    var length: Double { (x * x + y * y + z * z).squareRoot() }

    var normalized: Vec3 {
        let l = length
        return l > 1e-9 ? self * (1 / l) : Vec3(x: 0, y: 0, z: 1)
    }
}

// MARK: - Where the camera is pointing

/// The camera's optical axis in the sky, plus roll (how the image is rotated).
/// alt: -90…90 (negative = underground), az:0…360 measured from North → East.
struct Pointing {
    var alt: Double
    var az: Double
    var roll: Double   // degrees,0 = phone upright

    /// Direction vector in the North-East-Up world frame.
    var forward: Vec3 {
        let ca = cos(alt.radians)
        return Vec3(x: ca * cos(az.radians),
                    y: ca * sin(az.radians),
                    z: sin(alt.radians))
    }
}

// MARK: - Time → Sidereal Time

/// Julian Date from any Date (UTC). JD2440587.5 =1970-01-0100:00 UTC.
func julianDate(from date: Date) -> Double {
    date.timeIntervalSince1970 / 86400.0 + 2440587.5
}

/// Greenwich Mean Sidereal Time in DEGREES (low-precision formula,
/// plenty accurate for a game — error «1 arcminute over decades).
func gmstDegrees(jd: Double) -> Double {
    let d = jd - 2451545.0
    let g = 280.46061837 + 360.98564736629 * d
    return g.truncatingRemainder(dividingBy: 360)
}

/// Local Sidereal Time in degrees. `longitudeEast` positive east of Greenwich.
func localSiderealDegrees(jd: Double, longitudeEast: Double) -> Double {
    let lst = gmstDegrees(jd: jd) + longitudeEast
    return (lst + 360).truncatingRemainder(dividingBy: 360)
}

// MARK: - Equatorial → Horizontal

/// Where a star (RA/Dec) sits in *your* sky right now.
/// - Parameters:
///   - raDeg: right ascension, degrees0…360
///   - decDeg: declination, degrees
///   - latitudeDeg: observer latitude, north positive
///   - lstDeg: local sidereal time, degrees
/// - Returns: (altitude, azimuth-from-north-toward-east), both degrees.
func equatorialToHorizontal(raDeg: Double, decDeg: Double,
                            latitudeDeg: Double, lstDeg: Double) -> (alt: Double, az: Double) {
    let h = (lstDeg - raDeg).radians          // hour angle, west-positive
    let dec = decDeg.radians
    let lat = latitudeDeg.radians

    let sinAlt = sin(dec) * sin(lat) + cos(dec) * cos(lat) * cos(h)
    let alt = asin(min(max(sinAlt, -1), 1))

    let cosAlt = max(cos(alt), 1e-7)
    let sinAz = -cos(dec) * sin(h) / cosAlt
    let cosAz = (sin(dec) - sin(lat) * sinAlt) / (cos(lat) * cosAlt)
    let az = atan2(sinAz, cosAz)
    let azDeg = az.degrees
    return (alt.degrees, (azDeg + 360).truncatingRemainder(dividingBy: 360))
}

// MARK: - Projection into camera pixels

/// Projects sky directions onto the camera image using a pinhole model.
/// Built from the device's pointing + roll; `focal` in pixels.
struct CameraProjection {
    let focal: Double
    let cx: Double
    let cy: Double
    let forward: Vec3
    let right: Vec3
    let up: Vec3

    init(pointing: Pointing, focal: Double, width: Double, height: Double) {
        self.focal = focal
        self.cx = width / 2
        self.cy = height / 2

        let f = pointing.forward
        var r0 = Vec3.up.cross(f).normalized       // "east of view" = image right
        if r0.length < 1e-6 { r0 = Vec3(x: 0, y: 1, z: 0) }   // pointing straight up
        let u0 = f.cross(r0).normalized           // natural image up

        // Roll rotates the image basis around the optical axis.
        let t = pointing.roll.radians
        self.forward = f
        self.right = r0 * cos(t) + u0 * sin(t)
        self.up = u0 * cos(t) - r0 * sin(t)
    }

    /// Project a unit direction (world frame). Returns nil when the point
    /// is behind or nearly on the camera axis edge (depth too small).
    func project(_ d: Vec3) -> (x: Double, y: Double, depth: Double)? {
        let depth = d.dot(forward)
        guard depth > 0.05 else { return nil }
        let x = cx + focal * d.dot(right) / depth
        let y = cy - focal * d.dot(up) / depth     // screen y grows downward
        return (x, y, depth)
    }

    /// Same projection, as a drawable screen point (depth discarded).
    func point(_ d: Vec3) -> CGPoint? {
        guard let p = project(d) else { return nil }
        return CGPoint(x: p.x, y: p.y)
    }
}

/// Focal length in pixels from the sensor's long-side FOV.
/// Portrait buffers are the sensor rotated: the buffer's LONG side maps to
/// the sensor width that `videoFieldOfView` describes — focal is identical
/// on both pixel axes, so we derive it once.
func focalPixels(fieldOfViewDeg: Double, bufferLongSide: Double) -> Double {
    (bufferLongSide / 2) / tan((fieldOfViewDeg / 2).radians)
}
