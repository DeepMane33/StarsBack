//
//  Ephemeris.swift
//  StarsBack — where the Moon, Sun and planets are, right now.
//
//  Classic low-precision method: mean orbital elements (rates per day
//  since J2000) → Kepler's equation → heliocentric coordinates →
//  add (Earth → Sun) → geocentric → ecliptic → equatorial (RA/Dec).
//  The element table is defined for d = JD − 2451543.5 (NOT J2000 noon
//  2451545.0 — the sidereal-time formula in Astronomy.swift keeps that
//  one; mixing them shifts the Moon's mean anomaly by ~19°).
//  Accuracy is ~0.2° for the Moon (with main perturbations) and ~1° for
//  planets — far better than a dot on screen needs. No dependencies.
//

import Foundation

enum Planet: String, CaseIterable {
    case mercury, venus, mars, jupiter, saturn

    var displayName: String { rawValue.capitalized }

    /// How bright we draw it (game-visibility magnitudes, not photometry).
    var displayMagnitude: Double {
        switch self {
        case .mercury: return 0.4
        case .venus:   return -4.0
        case .mars:    return 0.7
        case .jupiter: return -2.4
        case .saturn:  return 0.6
        }
    }
}

/// Orbital elements at epoch J2000 + rates per day (classic element table).
private struct Elements {
    var n: Double   // longitude of ascending node (deg)
    var i: Double   // inclination (deg)
    var w: Double   // argument of perihelion (deg)
    var a: Double   // semi-major axis (AU; Moon in Earth radii)
    var e: Double   // eccentricity
    var m: Double   // mean anomaly (deg)
}

enum Ephemeris {

    // MARK: - Sun & Earth

    private static func earthElements(d: Double) -> Elements {
        Elements(n: 0, i: 0,
                 w: 282.9404 + 4.70935e-5 * d,
                 a: 1.0,
                 e: 0.016709 - 1.151e-9 * d,
                 m: 356.0470 + 0.9856002585 * d)
    }

    /// Geocentric Sun: (RA°, Dec°, ecliptic longitude°).
    static func sun(date: Date) -> (ra: Double, dec: Double, lon: Double) {
        let d = julianDate(from: date) - 2451543.5   // element-table epoch
        let el = earthElements(d: d)
        let E = solveKepler(meanAnomaly: el.m.radians, e: el.e)
        let xv = cos(E) - el.e
        let yv = sqrt(1 - el.e * el.e) * sin(E)
        let v = atan2(yv, xv).degrees
        let lon = v + el.w
        let (ra, dec) = eclipticToEquatorial(lon: lon, lat: 0, d: d)
        return (ra, dec, lon)
    }

    // MARK: - Moon

    /// Moon: (RA°, Dec°, illuminated fraction0…1, waxing?).
    static func moon(date: Date) -> (ra: Double, dec: Double, illumination: Double, waxing: Bool) {
        let jd = julianDate(from: date)
        let d = jd - 2451543.5                    // element-table epoch

        // Lunar orbital elements
        let n = 125.1228 - 0.0529538083 * d
        let i = 5.1454
        let w = 318.0634 + 0.1643573223 * d
        let a = 60.2666                      // Earth radii
        let e = 0.054900
        let m = 115.3654 + 13.0649929509 * d

        let E = solveKepler(meanAnomaly: m.radians, e: e)
        let xv = a * (cos(E) - e)
        let yv = a * sqrt(1 - e * e) * sin(E)
        let v = atan2(yv, xv)
        let r = sqrt(xv * xv + yv * yv)

        // Orbital → ecliptic
        let nr = n.radians, wr = w.radians, ir = i.radians
        let xh = r * (cos(nr) * cos(v + wr) - sin(nr) * sin(v + wr) * cos(ir))
        let yh = r * (sin(nr) * cos(v + wr) + cos(nr) * sin(v + wr) * cos(ir))
        let zh = r * (sin(v + wr) * sin(ir))

        var lon = atan2(yh, xh).degrees
        var lat = atan2(zh, sqrt(xh * xh + yh * yh)).degrees
        var dist = r

        // Main perturbation terms (classic lunar theory, degrees).
        // D = mean elongation (Moon − Sun), F = argument of latitude.
        let ms = earthElements(d: d).m.radians        // Sun mean anomaly
        let mm = m.radians
        let lsDeg = n + w + m                          // Moon mean longitude (deg)
        let sunLon = sun(date: date).lon
        let dm = (lsDeg - sunLon).radians              // D = mean elongation
        let f = (w + m).radians                        // F = argument of latitude (Lm − N)

        lon += (
            -1.274 * sin(mm - 2 * dm)
            + 0.658 * sin(2 * dm)
            - 0.186 * sin(ms)
            - 0.059 * sin(2 * mm - 2 * dm)
            - 0.057 * sin(mm - 2 * dm + ms)
            + 0.053 * sin(mm + 2 * dm)
            + 0.046 * sin(2 * dm - ms)
            + 0.041 * sin(mm - ms)
            - 0.035 * sin(dm)
            - 0.031 * sin(mm + ms)
            - 0.015 * sin(2 * f - 2 * dm)
            + 0.011 * sin(mm - 4 * dm)
        )

        lat += (
            -0.173 * sin(f - 2 * dm)
            - 0.055 * sin(mm - f - 2 * dm)
            - 0.046 * sin(mm + f - 2 * dm)
            + 0.033 * sin(f + 2 * dm)
            + 0.017 * sin(2 * mm + f)
        )

        dist += (
            -0.58 * cos(mm - 2 * dm)
            - 0.46 * cos(2 * dm)
        )

        // Ecliptic → equatorial
        let (ra, dec) = eclipticToEquatorial(lon: lon, lat: lat, d: d)

        // Illumination: angle between Sun and Moon as seen from Earth
        let sunDir = sunDirectionEcliptic(d: d)
        let moonDir = Vec3(x: cos(lon.radians) * cos(lat.radians),
                           y: sin(lon.radians) * cos(lat.radians),
                           z: sin(lat.radians))
        let elong = acos(min(max(moonDir.dot(sunDir), -1), 1))
        let illum = (1 - cos(elong)) / 2
        let waxing = sin((lon - sun(date: date).lon).radians) > 0

        _ = dist
        return (ra, dec, illum, waxing)
    }

    private static func sunDirectionEcliptic(d: Double) -> Vec3 {
        let lon = earthElements(d: d).w + sunTrueAnomaly(d: d)
        return Vec3(x: cos(lon.radians), y: sin(lon.radians), z: 0)
    }

    private static func sunTrueAnomaly(d: Double) -> Double {
        let el = earthElements(d: d)
        let E = solveKepler(meanAnomaly: el.m.radians, e: el.e)
        return atan2(sqrt(1 - el.e * el.e) * sin(E), cos(E) - el.e).degrees
    }

    // MARK: - Planets

    /// Planet: geocentric (RA°, Dec°).
    static func planet(_ p: Planet, date: Date) -> (ra: Double, dec: Double) {
        let d = julianDate(from: date) - 2451543.5   // element-table epoch
        let el: Elements
        switch p {
        case .mercury: el = Elements(n: 48.3313 + 3.24587e-5 * d,
                                     i: 7.0047 + 5.00e-8 * d,
                                     w: 29.1241 + 1.01444e-5 * d,
                                     a: 0.387098, e: 0.205630 + 5.59e-10 * d,
                                     m: 168.6562 + 4.0923344368 * d)
        case .venus:   el = Elements(n: 76.6799 + 2.46590e-5 * d,
                                     i: 3.3946 + 2.75e-8 * d,
                                     w: 54.8910 + 1.38374e-5 * d,
                                     a: 0.723330, e: 0.006773 - 1.302e-9 * d,
                                     m: 48.0052 + 1.6021302244 * d)
        case .mars:    el = Elements(n: 49.5574 + 2.11081e-5 * d,
                                     i: 1.8497 - 1.78e-8 * d,
                                     w: 286.5016 + 2.92961e-5 * d,
                                     a: 1.523688, e: 0.093405 + 2.516e-9 * d,
                                     m: 18.6021 + 0.5240207766 * d)
        case .jupiter: el = Elements(n: 100.4542 + 2.76854e-5 * d,
                                     i: 1.3030 - 1.557e-7 * d,
                                     w: 273.8777 + 1.64505e-5 * d,
                                     a: 5.20256, e: 0.048498 + 4.469e-9 * d,
                                     m: 19.8950 + 0.0830853001 * d)
        case .saturn:  el = Elements(n: 113.6634 + 2.38980e-5 * d,
                                     i: 2.4886 - 1.081e-7 * d,
                                     w: 339.3939 + 2.97661e-5 * d,
                                     a: 9.55475, e: 0.055546 - 9.499e-9 * d,
                                     m: 316.9670 + 0.0334442282 * d)
        }

        let helio = heliocentric(el: el, d: d)                     // Sun → planet
        let sunVec = heliocentric(el: earthElements(d: d), d: d)   // Earth → Sun

        // Arrow addition, exactly like walking directions on a line:
        //   Earth → planet = (Earth → Sun) + (Sun → planet)
        // CAREFUL: the element table's (w, M) pair is the SUN's
        // (Schlyter convention — w = 282.94° is the Sun's perihelion),
        // so this vector already points Earth → Sun, i.e. it IS the
        // geocentric Sun. Subtracting it (the naive "planet − Earth")
        // would flip every planet to the antisolar point — e.g. with
        // the Sun 10 steps right and the planet 4 further right, you'd
        // get 4 − 10 = −6 (left) instead of 10 + 4 = 14 (right).
        let gx = sunVec.x + helio.x
        let gy = sunVec.y + helio.y
        let gz = sunVec.z + helio.z

        let lon = atan2(gy, gx).degrees
        let lat = atan2(gz, sqrt(gx * gx + gy * gy)).degrees
        return eclipticToEquatorial(lon: lon, lat: lat, d: d)
    }

    // MARK: - Shared mechanics

    private static func solveKepler(meanAnomaly m: Double, e: Double) -> Double {
        // Newton-Raphson; starts at the mean anomaly, converges fast.
        var E = m
        for _ in 0..<6 {
            E = E - (E - e * sin(E) - m) / (1 - e * cos(E))
        }
        return E
    }

    private static func heliocentric(el: Elements, d: Double) -> (x: Double, y: Double, z: Double) {
        let E = solveKepler(meanAnomaly: el.m.radians, e: el.e)
        let xv = el.a * (cos(E) - el.e)
        let yv = el.a * sqrt(1 - el.e * el.e) * sin(E)

        let n = el.n.radians, w = el.w.radians, i = el.i.radians
        let x = (cos(n) * cos(w) - sin(n) * sin(w) * cos(i)) * xv
              + (-cos(n) * sin(w) - sin(n) * cos(w) * cos(i)) * yv
        let y = (sin(n) * cos(w) + cos(n) * sin(w) * cos(i)) * xv
              + (-sin(n) * sin(w) + cos(n) * cos(w) * cos(i)) * yv
        let z = (sin(w) * sin(i)) * xv + (cos(w) * sin(i)) * yv
        return (x, y, z)
    }

    /// Obliquity-corrected ecliptic → equatorial (degrees in/out).
    private static func eclipticToEquatorial(lon: Double, lat: Double, d: Double)
        -> (ra: Double, dec: Double) {
        let eps = (23.4393 - 3.563e-7 * d).radians
        let l = lon.radians, b = lat.radians
        let ra = atan2(sin(l) * cos(eps) - tan(b) * sin(eps), cos(l))
        let dec = asin(sin(b) * cos(eps) + cos(b) * sin(eps) * sin(l))
        let raDeg = (ra.degrees + 360).truncatingRemainder(dividingBy: 360)
        return (raDeg, dec.degrees)
    }
}
