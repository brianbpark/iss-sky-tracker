import Foundation

/// Time, reference-frame and sun-position helpers.
enum Astro {
    static let deg = Double.pi / 180
    static let wgs84A = 6378.137              // km
    static let wgs84F = 1 / 298.257223563
    static let auKm = 149_597_870.7

    static func julianDate(_ date: Date) -> Double {
        date.timeIntervalSince1970 / 86_400 + 2_440_587.5
    }

    /// Greenwich mean sidereal time (radians), IAU-82 model.
    static func gmst(_ date: Date) -> Double {
        let t = (julianDate(date) - 2_451_545.0) / 36_525
        var s = -6.2e-6 * t * t * t + 0.093104 * t * t
            + (876_600.0 * 3600 + 8_640_184.812866) * t + 67_310.54841
        s = fmod(s * deg / 240, 2 * Double.pi)
        return s < 0 ? s + 2 * Double.pi : s
    }

    /// Rotates an inertial (TEME) vector into the Earth-fixed frame (polar motion ignored).
    static func temeToEcef(_ r: Vec3, gmst g: Double) -> Vec3 {
        Vec3(x: cos(g) * r.x + sin(g) * r.y,
             y: -sin(g) * r.x + cos(g) * r.y,
             z: r.z)
    }

    /// Low-precision solar position (Astronomical Almanac), inertial frame, km. Good to ~0.01°.
    static func sunPosition(_ date: Date) -> Vec3 {
        let n = julianDate(date) - 2_451_545.0
        let L = (280.460 + 0.9856474 * n) * deg
        let g = (357.528 + 0.9856003 * n) * deg
        let lambda = L + (1.915 * sin(g) + 0.020 * sin(2 * g)) * deg
        let eps = (23.439 - 0.0000004 * n) * deg
        let rAU = 1.00014 - 0.01671 * cos(g) - 0.00014 * cos(2 * g)
        let r = rAU * auKm
        return Vec3(x: r * cos(lambda), y: r * cos(eps) * sin(lambda), z: r * sin(eps) * sin(lambda))
    }

    /// True if a satellite at inertial position `sat` is lit by the sun (cylindrical Earth-shadow model).
    static func isSunlit(sat: Vec3, sun: Vec3) -> Bool {
        let s = sun * (1 / sun.length)
        let along = sat.dot(s)
        if along >= 0 { return true }               // on the day side of Earth
        let perp = sat - s * along
        return perp.length > wgs84A
    }

    /// Converts an Earth-fixed position to geodetic latitude/longitude (degrees) and altitude (km).
    static func geodetic(_ r: Vec3) -> (latitude: Double, longitude: Double, altitudeKm: Double) {
        let e2 = wgs84F * (2 - wgs84F)
        let p = sqrt(r.x * r.x + r.y * r.y)
        let lon = atan2(r.y, r.x)
        var lat = atan2(r.z, p * (1 - e2))
        var h = 0.0
        for _ in 0..<5 {
            let n = wgs84A / sqrt(1 - e2 * sin(lat) * sin(lat))
            h = p / cos(lat) - n
            lat = atan2(r.z, p * (1 - e2 * n / (n + h)))
        }
        return (lat / deg, lon / deg, h)
    }

    /// 16-point compass name for an azimuth in degrees.
    static func compass(_ azimuth: Double) -> String {
        let names = ["N", "NNE", "NE", "ENE", "E", "ESE", "SE", "SSE",
                     "S", "SSW", "SW", "WSW", "W", "WNW", "NW", "NNW"]
        let i = Int((azimuth.truncatingRemainder(dividingBy: 360) + 360 + 11.25) / 22.5) % 16
        return names[i]
    }
}

/// A place on Earth from which the sky is observed.
struct Observer: Hashable {
    var latitude: Double      // degrees
    var longitude: Double     // degrees
    var altitudeKm: Double = 0

    /// Earth-fixed position (WGS-84), km.
    var ecef: Vec3 {
        let lat = latitude * Astro.deg, lon = longitude * Astro.deg
        let e2 = Astro.wgs84F * (2 - Astro.wgs84F)
        let n = Astro.wgs84A / sqrt(1 - e2 * sin(lat) * sin(lat))
        return Vec3(x: (n + altitudeKm) * cos(lat) * cos(lon),
                    y: (n + altitudeKm) * cos(lat) * sin(lon),
                    z: (n * (1 - e2) + altitudeKm) * sin(lat))
    }

    /// Azimuth (degrees from true north, clockwise), elevation (degrees) and range (km)
    /// of an Earth-fixed target as seen from this observer.
    func lookAngles(toEcef target: Vec3) -> (azimuth: Double, elevation: Double, rangeKm: Double) {
        let d = target - ecef
        let lat = latitude * Astro.deg, lon = longitude * Astro.deg
        let east = -sin(lon) * d.x + cos(lon) * d.y
        let north = -sin(lat) * cos(lon) * d.x - sin(lat) * sin(lon) * d.y + cos(lat) * d.z
        let up = cos(lat) * cos(lon) * d.x + cos(lat) * sin(lon) * d.y + sin(lat) * d.z
        let range = d.length
        var az = atan2(east, north) / Astro.deg
        if az < 0 { az += 360 }
        return (az, asin(up / range) / Astro.deg, range)
    }
}

// MARK: - Sky coordinates, Sun and Moon

/// A direction on the sky in equatorial coordinates (degrees).
struct Equatorial: Hashable {
    var ra: Double      // right ascension, 0–360°
    var dec: Double     // declination, −90…90°
}

/// A direction on the local sky (degrees): azimuth from true north, clockwise; altitude above the horizon.
struct Horizontal: Hashable {
    var azimuth: Double
    var altitude: Double
    var compass: String { Astro.compass(azimuth) }
}

/// The Moon as seen from one place at one moment.
struct MoonState {
    var position: Horizontal      // topocentric (parallax applied)
    var illumination: Double      // illuminated fraction, 0–1
    var isWaxing: Bool

    var phaseName: String {
        switch illumination {
        case ..<0.03: return "New Moon"
        case ..<0.40: return isWaxing ? "Waxing crescent" : "Waning crescent"
        case ..<0.60: return isWaxing ? "First quarter" : "Last quarter"
        case ..<0.97: return isWaxing ? "Waxing gibbous" : "Waning gibbous"
        default: return "Full Moon"
        }
    }
}

extension Astro {
    /// Julian centuries since J2000.0.
    static func centuries(_ date: Date) -> Double { (julianDate(date) - 2_451_545.0) / 36_525 }

    static func normalized(_ degrees: Double) -> Double {
        let d = degrees.truncatingRemainder(dividingBy: 360)
        return d < 0 ? d + 360 : d
    }

    /// Signed difference a − b folded into −180…180°.
    static func angleDifference(_ a: Double, _ b: Double) -> Double {
        var d = (a - b).truncatingRemainder(dividingBy: 360)
        if d > 180 { d -= 360 } else if d <= -180 { d += 360 }
        return d
    }

    /// Apparent ecliptic longitude of the Sun for the equinox of date (degrees). Good to ~0.01°.
    static func solarLongitudeOfDate(_ date: Date) -> Double {
        let n = julianDate(date) - 2_451_545.0
        let L = 280.460 + 0.9856474 * n
        let g = (357.528 + 0.9856003 * n) * deg
        return normalized(L + 1.915 * sin(g) + 0.020 * sin(2 * g))
    }

    /// Solar longitude referred to the J2000.0 equinox, the convention used by meteor-shower tables (degrees).
    static func solarLongitude(_ date: Date) -> Double {
        normalized(solarLongitudeOfDate(date) - 1.3969713 * centuries(date))
    }

    /// Equatorial direction of an inertial (equator-of-date) vector.
    static func equatorial(_ v: Vec3) -> Equatorial {
        Equatorial(ra: normalized(atan2(v.y, v.x) / deg), dec: asin(v.z / v.length) / deg)
    }

    /// Precesses J2000.0 coordinates to the equinox of `date` (Meeus ch. 21, low-accuracy form; fine for a few decades).
    static func precessFromJ2000(_ p: Equatorial, to date: Date) -> Equatorial {
        let years = centuries(date) * 100
        let a = p.ra * deg, d = p.dec * deg
        let dRA = (46.1244 + 20.0431 * sin(a) * tan(d)) * years / 3600
        let dDec = 20.0431 * cos(a) * years / 3600
        return Equatorial(ra: normalized(p.ra + dRA), dec: p.dec + dDec)
    }

    /// Local altitude/azimuth of an equatorial direction (equinox of date) for an observer.
    static func horizontal(_ p: Equatorial, observer: Observer, date: Date) -> Horizontal {
        let lst = gmst(date) + observer.longitude * deg
        let h = lst - p.ra * deg
        let lat = observer.latitude * deg, dec = p.dec * deg
        let east = -cos(dec) * sin(h)
        let north = cos(lat) * sin(dec) - sin(lat) * cos(dec) * cos(h)
        let up = sin(lat) * sin(dec) + cos(lat) * cos(dec) * cos(h)
        return Horizontal(azimuth: normalized(atan2(east, north) / deg),
                          altitude: asin(max(-1, min(1, up))) / deg)
    }

    static func sunHorizontal(observer: Observer, date: Date) -> Horizontal {
        horizontal(equatorial(sunPosition(date)), observer: observer, date: date)
    }

    /// Low-precision lunar position (Astronomical Almanac): ecliptic longitude/latitude of date and
    /// horizontal parallax, all in degrees. Good to ~0.3°.
    static func moonEcliptic(_ date: Date) -> (longitude: Double, latitude: Double, parallax: Double) {
        let t = centuries(date)
        func s(_ a: Double, _ b: Double) -> Double { sin((a + b * t) * deg) }
        func c(_ a: Double, _ b: Double) -> Double { cos((a + b * t) * deg) }
        let lon = 218.32 + 481_267.881 * t
            + 6.29 * s(135.0, 477_198.87) - 1.27 * s(259.3, -413_335.36)
            + 0.66 * s(235.7, 890_534.22) + 0.21 * s(269.9, 954_397.74)
            - 0.19 * s(357.5, 35_999.05) - 0.11 * s(186.5, 966_404.03)
        let lat = 5.13 * s(93.3, 483_202.02) + 0.28 * s(228.2, 960_400.89)
            - 0.28 * s(318.3, 6_003.15) - 0.17 * s(217.6, -407_332.21)
        let par = 0.9508 + 0.0518 * c(135.0, 477_198.87) + 0.0095 * c(259.3, -413_335.36)
            + 0.0078 * c(235.7, 890_534.22) + 0.0028 * c(269.9, 954_397.74)
        return (normalized(lon), lat, par)
    }

    static func moon(observer: Observer, date: Date) -> MoonState {
        let m = moonEcliptic(date)
        let eps = (23.439 - 0.0000004 * (julianDate(date) - 2_451_545.0)) * deg
        let l = m.longitude * deg, b = m.latitude * deg
        let v = Vec3(x: cos(b) * cos(l),
                     y: cos(eps) * cos(b) * sin(l) - sin(eps) * sin(b),
                     z: sin(eps) * cos(b) * sin(l) + cos(eps) * sin(b))
        var pos = horizontal(equatorial(v), observer: observer, date: date)
        pos.altitude -= m.parallax * cos(pos.altitude * deg)          // geocentric → topocentric
        let elongation = angleDifference(m.longitude, solarLongitudeOfDate(date))
        let cosPsi = cos(b) * cos(elongation * deg)
        return MoonState(position: pos, illumination: (1 - cosPsi) / 2, isWaxing: elongation > 0)
    }

    /// Points on the sky at a fixed angular distance (degrees) from a center direction.
    static func circle(around center: Horizontal, radius: Double, points: Int) -> [Horizontal] {
        func vector(_ h: Horizontal) -> Vec3 {
            let a = h.azimuth * deg, e = h.altitude * deg
            return Vec3(x: cos(e) * sin(a), y: cos(e) * cos(a), z: sin(e))       // east, north, up
        }
        let c = vector(center)
        let reference = abs(c.z) > 0.99 ? Vec3(x: 0, y: 1, z: 0) : Vec3(x: 0, y: 0, z: 1)
        // u = reference × c (normalized), v = c × u: two directions perpendicular to the center.
        var u = Vec3(x: reference.y * c.z - reference.z * c.y,
                     y: reference.z * c.x - reference.x * c.z,
                     z: reference.x * c.y - reference.y * c.x)
        u = u * (1 / u.length)
        let v = Vec3(x: c.y * u.z - c.z * u.y, y: c.z * u.x - c.x * u.z, z: c.x * u.y - c.y * u.x)
        let rho = radius * deg
        return (0...points).map { i in
            let beta = Double(i) / Double(points) * 2 * .pi
            let p = c * cos(rho) + (u * cos(beta) + v * sin(beta)) * sin(rho)
            return Horizontal(azimuth: normalized(atan2(p.x, p.y) / deg), altitude: asin(max(-1, min(1, p.z))) / deg)
        }
    }

    /// First time after `start` (within `within` seconds) at which `altitude` crosses `threshold`
    /// in the given direction, to about a minute. Nil if it doesn't.
    static func nextCrossing(from start: Date, within: TimeInterval = 86_400, step: TimeInterval = 600,
                             threshold: Double, rising: Bool, altitude: (Date) -> Double) -> Date? {
        var t0 = start, a0 = altitude(start)
        while t0.timeIntervalSince(start) < within {
            let t1 = t0.addingTimeInterval(step), a1 = altitude(t1)
            let crosses = rising ? (a0 < threshold && a1 >= threshold) : (a0 >= threshold && a1 < threshold)
            if crosses {
                var lo = t0, hi = t1
                while hi.timeIntervalSince(lo) > 30 {
                    let mid = lo.addingTimeInterval(hi.timeIntervalSince(lo) / 2)
                    let above = altitude(mid) >= threshold
                    if above == rising { hi = mid } else { lo = mid }
                }
                return hi
            }
            t0 = t1; a0 = a1
        }
        return nil
    }
}
