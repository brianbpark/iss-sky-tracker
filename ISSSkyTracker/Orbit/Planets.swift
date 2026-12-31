import Foundation

/// The five planets you can see without a telescope.
enum Planet: String, CaseIterable, Identifiable, Hashable {
    case mercury, venus, mars, jupiter, saturn

    var id: String { rawValue }
    var name: String { rawValue.capitalized }

    /// Keplerian elements and their rates per Julian century (JPL "Approximate Positions of the Planets",
    /// table 1, valid 1800–2050): a (AU), e, I, L, ϖ, Ω (degrees). Good to a few arcminutes.
    fileprivate var elements: OrbitalElements {
        switch self {
        case .mercury:
            return OrbitalElements(a: (0.38709927, 0.00000037), e: (0.20563593, 0.00001906), i: (7.00497902, -0.00594749),
                                   l: (252.25032350, 149_472.67411175), peri: (77.45779628, 0.16047689), node: (48.33076593, -0.12534081))
        case .venus:
            return OrbitalElements(a: (0.72333566, 0.00000390), e: (0.00677672, -0.00004107), i: (3.39467605, -0.00078890),
                                   l: (181.97909950, 58_517.81538729), peri: (131.60246718, 0.00268329), node: (76.67984255, -0.27769418))
        case .mars:
            return OrbitalElements(a: (1.52371034, 0.00001847), e: (0.09339410, 0.00007882), i: (1.84969142, -0.00813131),
                                   l: (-4.55343205, 19_140.30268499), peri: (-23.94362959, 0.44441088), node: (49.55953891, -0.29257343))
        case .jupiter:
            return OrbitalElements(a: (5.20288700, -0.00011607), e: (0.04838624, -0.00013253), i: (1.30439695, -0.00183714),
                                   l: (34.39644051, 3_034.74612775), peri: (14.72847983, 0.21252668), node: (100.47390909, 0.20469106))
        case .saturn:
            return OrbitalElements(a: (9.53667594, -0.00125060), e: (0.05386179, -0.00050991), i: (2.48599187, 0.00193609),
                                   l: (49.95424423, 1_222.49362201), peri: (92.59887831, -0.41897216), node: (113.66242448, -0.28867794))
        }
    }

    fileprivate static let earth = OrbitalElements(
        a: (1.00000261, 0.00000562), e: (0.01671123, -0.00004392), i: (-0.00001531, -0.01294668),
        l: (100.46457166, 35_999.37244981), peri: (102.93768193, 0.32327364), node: (0, 0))
}

fileprivate struct OrbitalElements {
    var a, e, i, l, peri, node: (Double, Double)

    /// Heliocentric position in the J2000 ecliptic frame (AU).
    func position(centuries t: Double) -> Vec3 {
        let deg = Astro.deg
        let a = self.a.0 + self.a.1 * t, e = self.e.0 + self.e.1 * t
        let inc = (i.0 + i.1 * t) * deg
        let L = l.0 + l.1 * t, varpi = peri.0 + peri.1 * t, Omega = node.0 + node.1 * t
        let omega = (varpi - Omega) * deg, bigOmega = Omega * deg
        var m = Astro.normalized(L - varpi)
        if m > 180 { m -= 360 }
        let M = m * deg
        var E = M + e * sin(M)
        for _ in 0..<8 { E -= (E - e * sin(E) - M) / (1 - e * cos(E)) }
        let xp = a * (cos(E) - e), yp = a * sqrt(1 - e * e) * sin(E)
        let cw = cos(omega), sw = sin(omega), cO = cos(bigOmega), sO = sin(bigOmega), ci = cos(inc), si = sin(inc)
        return Vec3(x: (cw * cO - sw * sO * ci) * xp + (-sw * cO - cw * sO * ci) * yp,
                    y: (cw * sO + sw * cO * ci) * xp + (-sw * sO + cw * cO * ci) * yp,
                    z: (sw * si) * xp + (cw * si) * yp)
    }
}

/// A planet as seen from one place at one moment.
struct PlanetState: Identifiable, Hashable {
    let planet: Planet
    let date: Date
    /// Geometric altitude (no refraction), azimuth from true north.
    let position: Horizontal
    /// Visual magnitude: smaller is brighter (Venus about −4, Saturn about +1).
    let magnitude: Double
    /// Angle from the Sun (degrees).
    let elongation: Double
    /// Distance from Earth (AU).
    let distanceAU: Double

    var id: Planet { planet }
    var isUp: Bool { position.altitude > 0 }
}

/// When a planet can be seen during the next 24 hours.
struct PlanetWindow: Hashable {
    let start: Date
    let end: Date
    /// Highest point while it can be seen.
    let best: Date
    let bestPosition: Horizontal
}

/// Whether a planet can be seen now and during the coming night.
struct PlanetForecast: Identifiable, Hashable {
    enum Reason: Hashable { case nearSun, lowInTwilight }

    let now: PlanetState
    let isVisibleNow: Bool
    let window: PlanetWindow?
    /// Why it can't be seen in the next 24 hours (nil when it can).
    let reason: Reason?
    /// Next time it comes over a flat horizon.
    let nextRise: Date?

    var id: Planet { now.planet }
    var planet: Planet { now.planet }
}

enum Planets {
    /// J2000 mean obliquity of the ecliptic.
    private static let obliquity = 23.43928 * Astro.deg
    /// Light travel time for 1 AU, in days.
    private static let lightDaysPerAU = 0.0057755183
    /// Lower than this and it's lost in the haze near the horizon (geometric altitude, degrees).
    static let minAltitude = 5.0
    /// Closer to the Sun than this (degrees) and it's lost in the glare.
    static let nearSunLimit = 15.0

    /// J2000 equatorial vector from Earth to the planet (AU), corrected for light travel time.
    private static func geocentric(_ planet: Planet, _ date: Date) -> (vector: Vec3, sunDistance: Double, earth: Vec3) {
        let t = Astro.centuries(date)
        let earth = Planet.earth.position(centuries: t)
        var helio = planet.elements.position(centuries: t)
        let tau = (helio - earth).length * lightDaysPerAU / 36_525
        helio = planet.elements.position(centuries: t - tau)
        return (toEquatorial(helio - earth), helio.length, toEquatorial(earth))
    }

    private static func toEquatorial(_ v: Vec3) -> Vec3 {
        Vec3(x: v.x, y: cos(obliquity) * v.y - sin(obliquity) * v.z, z: sin(obliquity) * v.y + cos(obliquity) * v.z)
    }

    /// Where the planet is in the sky (equinox of date) and how bright it is.
    static func equatorial(_ planet: Planet, date: Date) -> (position: Equatorial, magnitude: Double, elongation: Double, distance: Double) {
        let g = geocentric(planet, date)
        let delta = g.vector.length, r = g.sunDistance, R = g.earth.length
        // Phase angle: Sun–planet–Earth.
        let cosI = max(-1, min(1, (r * r + delta * delta - R * R) / (2 * r * delta)))
        let i = acos(cosI) / Astro.deg
        let base = 5 * log10(r * delta)
        let magnitude: Double
        switch planet {
        case .mercury: magnitude = -0.42 + base + 0.0380 * i - 0.000273 * i * i + 0.000002 * i * i * i
        case .venus: magnitude = -4.40 + base + 0.0009 * i + 0.000239 * i * i - 0.00000065 * i * i * i
        case .mars: magnitude = -1.52 + base + 0.016 * i
        case .jupiter: magnitude = -9.40 + base + 0.005 * i
        case .saturn:
            // Rings: brighter the more they're tilted toward us (ring pole RA 40.589°, Dec 83.537°).
            let pr = 40.589 * Astro.deg, pd = 83.537 * Astro.deg
            let pole = Vec3(x: cos(pd) * cos(pr), y: cos(pd) * sin(pr), z: sin(pd))
            let sinB = abs(g.vector.dot(pole) / delta)
            magnitude = -8.88 + base - 2.60 * sinB + 1.25 * sinB * sinB
        }
        // Elongation: angle between the planet and the Sun (the Sun is at −earth).
        let sun = g.earth * -1
        let cosE = g.vector.dot(sun) / (delta * sun.length)
        let elongation = acos(max(-1, min(1, cosE))) / Astro.deg
        let j2000 = Astro.equatorial(g.vector)
        return (Astro.precessFromJ2000(j2000, to: date), magnitude, elongation, delta)
    }

    static func state(_ planet: Planet, observer: Observer, date: Date) -> PlanetState {
        let e = equatorial(planet, date: date)
        return PlanetState(planet: planet, date: date,
                           position: Astro.horizontal(e.position, observer: observer, date: date),
                           magnitude: e.magnitude, elongation: e.elongation, distanceAU: e.distance)
    }

    /// How far the Sun must be below the horizon before a planet this bright shows:
    /// Venus at −4 shows soon after sunset, Saturn at +1 needs real twilight.
    static func sunLimit(magnitude: Double) -> Double {
        max(-12, min(-3, -3 - 1.5 * (magnitude + 4)))
    }

    static func isVisible(_ state: PlanetState, sunAltitude: Double) -> Bool {
        state.position.altitude >= minAltitude && sunAltitude <= sunLimit(magnitude: state.magnitude)
    }

    /// Visibility now and the first stretch of the next 24 hours when the planet can be seen.
    static func forecast(_ planet: Planet, observer: Observer, from date: Date) -> PlanetForecast {
        func visible(_ t: Date) -> (Bool, PlanetState) {
            let s = state(planet, observer: observer, date: t)
            return (isVisible(s, sunAltitude: Astro.sunHorizontal(observer: observer, date: t).altitude), s)
        }
        func edge(_ lo: Date, _ hi: Date, visibleAtLo: Bool) -> Date {
            var lo = lo, hi = hi
            while hi.timeIntervalSince(lo) > 20 {
                let mid = lo.addingTimeInterval(hi.timeIntervalSince(lo) / 2)
                if visible(mid).0 == visibleAtLo { lo = mid } else { hi = mid }
            }
            return visibleAtLo ? lo : hi
        }

        let (nowVisible, nowState) = visible(date)
        // −0.57°: refraction lifts it onto the horizon.
        let nextRise = Astro.nextCrossing(from: date, within: 90_000, threshold: -0.57, rising: true) {
            state(planet, observer: observer, date: $0).position.altitude
        }
        let step: TimeInterval = 300
        var start: Date? = nowVisible ? date : nil
        var end: Date?
        var best: PlanetState? = nowVisible ? nowState : nil
        var prev = date, prevVisible = nowVisible
        var t = date.addingTimeInterval(step)
        let limit = date.addingTimeInterval(86_400)
        while t <= limit {
            let (v, s) = visible(t)
            if v {
                if start == nil { start = edge(prev, t, visibleAtLo: false) }
                if s.position.altitude > (best?.position.altitude ?? -90) { best = s }
            } else if start != nil {
                end = edge(prev, t, visibleAtLo: true)
                break
            }
            prev = t; prevVisible = v
            t = t.addingTimeInterval(step)
        }
        if let start, let best {
            let window = PlanetWindow(start: start, end: end ?? (prevVisible ? limit : prev),
                                      best: best.date, bestPosition: best.position)
            return PlanetForecast(now: nowState, isVisibleNow: nowVisible, window: window, reason: nil, nextRise: nextRise)
        }
        return PlanetForecast(now: nowState, isVisibleNow: false, window: nil,
                              reason: nowState.elongation < nearSunLimit ? .nearSun : .lowInTwilight, nextRise: nextRise)
    }

    static func forecasts(observer: Observer, from date: Date) -> [PlanetForecast] {
        Planet.allCases.map { forecast($0, observer: observer, from: date) }
    }
}
