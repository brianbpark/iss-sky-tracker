import Foundation

// MARK: - Catalog

/// One shower from the IMO Working List of Visual Meteor Showers.
struct MeteorShower: Codable, Hashable, Identifiable {
    var code: String
    var name: String
    var activeFrom: String          // as printed by the IMO, e.g. "Dec 4"
    var activeTo: String
    var beginLongitude: Double      // solar longitude (J2000) where activity starts, degrees
    var endLongitude: Double
    var peakLongitude: Double       // λmax
    var zhr: Double?                // ZHRmax; nil for variable showers
    var radiantRA: Double           // at the peak, J2000, degrees
    var radiantDec: Double
    var speed: Double               // V∞, km/s
    var populationIndex: Double     // r
    var driftRA: Double             // degrees per day
    var driftDec: Double
    var slopeRise: Double           // B before the peak
    var slopeFall: Double           // B after the peak

    var id: String { code }
    var isVariable: Bool { zhr == nil }

    func isActive(atSolarLongitude lambda: Double) -> Bool {
        let span = Astro.normalized(endLongitude - beginLongitude)
        return Astro.normalized(lambda - beginLongitude) <= span
    }

    /// Degrees of solar longitude from the peak (negative before it).
    func offsetFromPeak(_ lambda: Double) -> Double {
        Astro.angleDifference(lambda, peakLongitude)
    }

    /// ZHR(λ) = ZHRmax · 10^(−B·|λ − λmax|), with separate slopes before and after the peak. 0 when inactive.
    func zhr(atSolarLongitude lambda: Double) -> Double {
        guard let zhr, isActive(atSolarLongitude: lambda) else { return 0 }
        let d = offsetFromPeak(lambda)
        return zhr * pow(10, -(d < 0 ? slopeRise : slopeFall) * abs(d))
    }

    /// Radiant (J2000) shifted by the daily drift for the given solar longitude.
    func radiantJ2000(atSolarLongitude lambda: Double) -> Equatorial {
        let days = offsetFromPeak(lambda) / 0.9856
        return Equatorial(ra: Astro.normalized(radiantRA + driftRA * days),
                          dec: max(-90, min(90, radiantDec + driftDec * days)))
    }

    func radiant(at date: Date, observer: Observer) -> Horizontal {
        let lambda = Astro.solarLongitude(date)
        let ofDate = Astro.precessFromJ2000(radiantJ2000(atSolarLongitude: lambda), to: date)
        return Astro.horizontal(ofDate, observer: observer, date: date)
    }

    /// The time of the peak nearest to `date`.
    func peakDate(near date: Date) -> Date {
        var t = date
        for _ in 0..<3 {
            let d = Astro.angleDifference(peakLongitude, Astro.solarLongitude(t))
            t = t.addingTimeInterval(d / 0.9856 * 86_400)
        }
        return t
    }
}

struct ShowerCatalog: Codable {
    var source: String
    var year: Int
    var notes: [String]
    var showers: [MeteorShower]

    private final class BundleToken {}

    /// The catalog bundled with the app (Resources/meteor_showers.json).
    static let bundled: ShowerCatalog = {
        guard let url = Bundle(for: BundleToken.self).url(forResource: "meteor_showers", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let catalog = try? JSONDecoder().decode(ShowerCatalog.self, from: data) else {
            return ShowerCatalog(source: "missing", year: 0, notes: [], showers: [])
        }
        return catalog
    }()
}

// MARK: - Observing conditions

enum SkyQuality: String, CaseIterable, Identifiable, Codable {
    case darkRural, ruralSuburban, suburban, urban
    var id: String { rawValue }

    /// Naked-eye limiting magnitude on a clear moonless night.
    var limitingMagnitude: Double {
        switch self {
        case .darkRural: return 6.5
        case .ruralSuburban: return 5.8
        case .suburban: return 5.0
        case .urban: return 4.0
        }
    }

    var title: String {
        switch self {
        case .darkRural: return "Dark rural"
        case .ruralSuburban: return "Rural/suburban"
        case .suburban: return "Suburban"
        case .urban: return "City"
        }
    }
}

struct MeteorConditions: Hashable {
    var sky: SkyQuality = .suburban
    var cloudFraction: Double = 0          // 0 clear … 1 overcast
}

/// How dark the sky is, and how faint a star you can see.
struct SkyDarkness {
    var sunAltitude: Double
    var moon: MoonState
    var limitingMagnitude: Double
    var twilightLoss: Double                // magnitudes lost to twilight
    var moonLoss: Double                    // magnitudes lost to moonlight
    var isTooBright: Bool { sunAltitude >= MeteorForecaster.tooBrightSunAltitude }
}

// MARK: - Forecast

struct RadiantSample: Hashable {
    var date: Date
    var position: Horizontal
}

struct ShowerForecast: Identifiable {
    var shower: MeteorShower
    var zhrAtStart: Double
    var radiantPath: [RadiantSample]        // every 10 minutes across the hour
    var expected: Double                    // meteors expected in the hour
    var peak: Date
    var radiantRises: Date?                 // when the radiant next rises, if it is down at the start
    var reasons: [String]
    var isWorthLooking: Bool

    var id: String { shower.code }
    var radiantAtStart: Horizontal { radiantPath[0].position }
    var radiantAtEnd: Horizontal { radiantPath[radiantPath.count - 1].position }
    var maxRadiantAltitude: Double { radiantPath.map(\.position.altitude).max() ?? -90 }
    var isRising: Bool { radiantAtEnd.altitude > radiantAtStart.altitude }
}

struct MeteorForecast {
    var observer: Observer
    var start: Date
    var end: Date
    var conditions: MeteorConditions
    var darkness: SkyDarkness
    var showers: [ShowerForecast]           // active showers, most meteors first
    var sporadic: Double
    var moonRise: Date?
    var moonSet: Date?
    var moonLastSet: Date?                  // when the Moon set, if it set in the 14 hours before the start
    var darkFrom: Date?                     // when it gets dark enough, if it is too bright at the start
    var bestTime: (date: Date, perHour: Double)?

    var worthLooking: [ShowerForecast] { showers.filter(\.isWorthLooking) }
    var unlikely: [ShowerForecast] { showers.filter { !$0.isWorthLooking } }
    var total: Double { showers.reduce(sporadic) { $0 + $1.expected } }
}

/// Predicts how many meteors an observer will see from each active shower over an hour.
struct MeteorForecaster {
    static let tooBrightSunAltitude = -12.0
    static let fullDarkSunAltitude = -18.0
    static let minWorthAltitude = 10.0
    static let step: TimeInterval = 600

    var catalog: ShowerCatalog = .bundled
    var observer: Observer

    // MARK: Sky brightness

    func darkness(at date: Date, conditions: MeteorConditions) -> SkyDarkness {
        let sun = Astro.sunHorizontal(observer: observer, date: date).altitude
        let moon = Astro.moon(observer: observer, date: date)
        let loss = Self.magnitudeLosses(base: conditions.sky.limitingMagnitude, sunAltitude: sun,
                                        moonAltitude: moon.position.altitude, moonIllumination: moon.illumination)
        return SkyDarkness(sunAltitude: sun, moon: moon,
                           limitingMagnitude: max(2.5, conditions.sky.limitingMagnitude - loss.twilight - loss.moon),
                           twilightLoss: loss.twilight, moonLoss: loss.moon)
    }

    /// Magnitudes of limiting magnitude lost to twilight and to moonlight.
    /// Twilight: none below −18°, rising linearly to 1.5 mag at −12° (above that it's too bright to count).
    /// Moon: illuminated fraction × √sin(altitude), scaled by how dark the sky would otherwise be
    /// (a full Moon high up costs ~1.4 mag at a dark site, ~0.9 in the suburbs).
    static func magnitudeLosses(base: Double, sunAltitude: Double, moonAltitude: Double,
                                moonIllumination: Double) -> (twilight: Double, moon: Double) {
        let twilight = max(0, min(1, (sunAltitude - fullDarkSunAltitude) / 6)) * 1.5
        var moon = 0.0
        if moonAltitude > 0 {
            moon = moonIllumination * sqrt(sin(moonAltitude * Astro.deg)) * (0.6 + 0.3 * max(0, base - 4))
        }
        return (twilight, moon)
    }

    // MARK: Rates

    /// Hourly rate an observer sees: HR = ZHR · sin(h) · r^−(6.5 − LM) · (1 − clouds); 0 with the radiant down.
    static func hourlyRate(zhr: Double, radiantAltitude: Double, populationIndex: Double,
                           limitingMagnitude: Double, cloudFraction: Double) -> Double {
        guard radiantAltitude > 0, zhr > 0 else { return 0 }
        return zhr * sin(radiantAltitude * Astro.deg)
            * pow(populationIndex, -(6.5 - limitingMagnitude)) * (1 - max(0, min(1, cloudFraction)))
    }

    /// Random (non-shower) meteors per hour: about 9 at LM 6.5, fewer in the evening, more before dawn.
    func sporadicRate(at date: Date, darkness: SkyDarkness, conditions: MeteorConditions) -> Double {
        guard !darkness.isTooBright else { return 0 }
        let utcHours = date.timeIntervalSince1970.truncatingRemainder(dividingBy: 86_400) / 3600
        let solarHour = utcHours + observer.longitude / 15
        let diurnal = 1 + 0.5 * cos((solarHour - 6) / 24 * 2 * .pi)
        return 9 * diurnal * pow(3.0, -(6.5 - darkness.limitingMagnitude)) * (1 - conditions.cloudFraction)
    }

    func showerRate(_ shower: MeteorShower, at date: Date, darkness: SkyDarkness, conditions: MeteorConditions) -> Double {
        guard !darkness.isTooBright else { return 0 }
        return Self.hourlyRate(zhr: shower.zhr(atSolarLongitude: Astro.solarLongitude(date)),
                               radiantAltitude: shower.radiant(at: date, observer: observer).altitude,
                               populationIndex: shower.populationIndex,
                               limitingMagnitude: darkness.limitingMagnitude,
                               cloudFraction: conditions.cloudFraction)
    }

    func activeShowers(at date: Date) -> [MeteorShower] {
        let lambda = Astro.solarLongitude(date)
        return catalog.showers.filter { $0.isActive(atSolarLongitude: lambda) }
    }

    // MARK: Forecast

    func forecast(start: Date, conditions: MeteorConditions = .init(), includeBestTime: Bool = true) -> MeteorForecast {
        let end = start.addingTimeInterval(3600)
        let samples = (0...6).map { start.addingTimeInterval(Double($0) * Self.step) }
        let midpoints = (0..<6).map { start.addingTimeInterval((Double($0) + 0.5) * Self.step) }
        let darknessAt = midpoints.map { darkness(at: $0, conditions: conditions) }
        let startDarkness = darkness(at: start, conditions: conditions)

        var results: [ShowerForecast] = []
        for shower in activeShowers(at: start) {
            let path = samples.map { RadiantSample(date: $0, position: shower.radiant(at: $0, observer: observer)) }
            var expected = 0.0
            for (t, dk) in zip(midpoints, darknessAt) {
                expected += showerRate(shower, at: t, darkness: dk, conditions: conditions) * Self.step / 3600
            }
            let zhrNow = shower.zhr(atSolarLongitude: Astro.solarLongitude(start))
            var rises: Date?
            if path[0].position.altitude <= 0 {
                let obs = observer
                rises = Astro.nextCrossing(from: start, within: 18 * 3600, threshold: 0, rising: true,
                                           altitude: { shower.radiant(at: $0, observer: obs).altitude })
            }
            var forecast = ShowerForecast(shower: shower, zhrAtStart: zhrNow, radiantPath: path, expected: expected,
                                          peak: shower.peakDate(near: start), radiantRises: rises,
                                          reasons: [], isWorthLooking: false)
            forecast.isWorthLooking = expected >= 1 && forecast.maxRadiantAltitude > Self.minWorthAltitude
            forecast.reasons = reasons(for: forecast, darkness: startDarkness, conditions: conditions)
            results.append(forecast)
        }
        results.sort { ($0.expected, $0.zhrAtStart) > ($1.expected, $1.zhrAtStart) }

        var sporadic = 0.0
        for (t, dk) in zip(midpoints, darknessAt) {
            sporadic += sporadicRate(at: t, darkness: dk, conditions: conditions) * Self.step / 3600
        }

        let moonAlt: (Date) -> Double = { Astro.moon(observer: observer, date: $0).position.altitude }
        let sunAlt: (Date) -> Double = { Astro.sunHorizontal(observer: observer, date: $0).altitude }
        let darkFrom = startDarkness.isTooBright
            ? Astro.nextCrossing(from: start, threshold: Self.tooBrightSunAltitude, rising: false, altitude: sunAlt)
            : nil

        return MeteorForecast(
            observer: observer, start: start, end: end, conditions: conditions, darkness: startDarkness,
            showers: results, sporadic: sporadic,
            moonRise: Astro.nextCrossing(from: start, threshold: -0.8, rising: true, altitude: moonAlt),
            moonSet: Astro.nextCrossing(from: start, threshold: -0.8, rising: false, altitude: moonAlt),
            moonLastSet: Astro.nextCrossing(from: start.addingTimeInterval(-14 * 3600), within: 14 * 3600,
                                            threshold: -0.8, rising: false, altitude: moonAlt),
            darkFrom: darkFrom,
            bestTime: includeBestTime ? bestTime(around: start, conditions: conditions) : nil)
    }

    /// The time in tonight's dark hours (the dark spell containing or following `date`) with the highest total rate.
    func bestTime(around date: Date, conditions: MeteorConditions) -> (date: Date, perHour: Double)? {
        let stepTime: TimeInterval = 900
        // On a quarter-hour grid, so the answer reads "around 1:00 AM", not "around 12:58 AM".
        let first = date.addingTimeInterval(-12 * 3600).timeIntervalSince1970
        var t = Date(timeIntervalSince1970: (first / stepTime).rounded(.down) * stepTime)
        let limit = date.addingTimeInterval(18 * 3600)
        var spells: [[Date]] = [], current: [Date] = []
        while t <= limit {
            if Astro.sunHorizontal(observer: observer, date: t).altitude < Self.tooBrightSunAltitude {
                current.append(t)
            } else if !current.isEmpty {
                spells.append(current); current = []
            }
            t = t.addingTimeInterval(stepTime)
        }
        if !current.isEmpty { spells.append(current) }
        guard let night = spells.first(where: { ($0.last ?? .distantPast) >= date }) else { return nil }

        let showers = activeShowers(at: date)
        var best: (Date, Double)?
        for t in night {
            let dk = darkness(at: t, conditions: conditions)
            let rate = showers.reduce(sporadicRate(at: t, darkness: dk, conditions: conditions)) {
                $0 + showerRate($1, at: t, darkness: dk, conditions: conditions)
            }
            if rate > (best?.1 ?? -1) { best = (t, rate) }
        }
        return best
    }

    private func reasons(for f: ShowerForecast, darkness: SkyDarkness, conditions: MeteorConditions) -> [String] {
        var out: [String] = []
        if f.shower.isVariable {
            out.append("variable shower: usually quiet, outbursts possible")
        } else if let zhr = f.shower.zhr, zhr <= 5 {
            out.append("weak shower (ZHR \(Int(zhr)))")
        }
        if darkness.isTooBright {
            out.append("too bright: twilight")
        }
        if f.maxRadiantAltitude <= 0 {
            out.append("radiant below the horizon")
        } else if f.maxRadiantAltitude < 20 {
            out.append("radiant low")
        }
        if let zhr = f.shower.zhr, zhr > 5, f.zhrAtStart < 0.5 * zhr {
            out.append(f.shower.offsetFromPeak(Astro.solarLongitude(f.radiantPath[0].date)) < 0 ? "before the peak" : "past the peak")
        }
        if darkness.moonLoss >= 0.3 { out.append("bright Moon") }
        if darkness.twilightLoss > 0.1 && !darkness.isTooBright { out.append("twilight") }
        if conditions.sky.limitingMagnitude <= 5.0 { out.append("\(conditions.sky.title.lowercased()) sky") }
        if conditions.cloudFraction >= 0.25 { out.append("clouds") }
        return out
    }
}

// MARK: - Presentation helpers

extension Double {
    /// "about 6–12", "up to 2", "fewer than 1": a Poisson range (N ± √N) instead of a falsely precise count.
    var meteorCountText: String {
        if self < 0.5 { return "fewer than 1" }
        let lo = Int((self - sqrt(self)).rounded()), hi = Int((self + sqrt(self)).rounded())
        if lo <= 0 { return "up to \(max(1, hi))" }
        return lo == hi ? "about \(lo)" : "about \(lo)–\(hi)"
    }
}
