import Foundation

/// One point on the Moon's path across the low sky.
struct MoonPathPoint: Hashable {
    var date: Date
    /// Where you see it: topocentric, with atmospheric refraction.
    var position: Horizontal
}

/// A moonrise or moonset near full Moon, with when it looks best and how good it should look.
struct MoonHorizonEvent: Identifiable, Hashable {
    enum Kind: String { case rise, set }

    enum Rating: Int, Comparable {
        case fair, good, excellent
        static func < (a: Rating, b: Rating) -> Bool { a.rawValue < b.rawValue }
        var title: String {
            switch self {
            case .excellent: return "Excellent"
            case .good: return "Good"
            case .fair: return "Fair"
            }
        }
    }

    let kind: Kind
    /// Standard rise/set time: the top edge of the Moon on a flat horizon.
    let date: Date
    /// Where on the horizon it rises or sets (degrees from true north).
    let azimuth: Double
    let illumination: Double
    /// The full Moon this event belongs to.
    let fullMoon: Date
    let distanceKm: Double
    /// Sun altitude when the Moon is about 3° up: says how bright the sky is around it.
    let sunAltitude: Double
    /// From the horizon up to 15° (rise), or from 15° down to the horizon (set), every 2 minutes.
    let path: [MoonPathPoint]
    /// While the Moon is 1–10° up: low enough to look big and orange, high enough to clear the horizon haze.
    let bestStart: Date
    let bestEnd: Date
    /// 0–1, from how full the Moon is and how bright the sky is around it.
    let score: Double

    var id: String { "\(kind.rawValue)-\(Int(date.timeIntervalSince1970 / 60))" }
    var compass: String { Astro.compass(azimuth) }
    var isSupermoon: Bool { distanceKm < 362_000 }

    var rating: Rating {
        switch score {
        case 0.8...: return .excellent
        case 0.5...: return .good
        default: return .fair
        }
    }

    /// Point on the path where the Moon is lowest but clear of the horizon: where to aim the camera.
    var bestPoint: MoonPathPoint? {
        path.min { abs($0.position.altitude - MoonForecaster.bestAltitude) < abs($1.position.altitude - MoonForecaster.bestAltitude) }
    }

    /// Moonrise minus sunset, or moonset minus sunrise (seconds); nil if the Sun event is far away.
    let sunOffset: TimeInterval?

    /// "Rises 33 min before sunset", "Sets 1 h 5 min before sunrise".
    var timingText: String? {
        guard let sunOffset, abs(sunOffset) < 4 * 3600 else { return nil }
        let minutes = Int((abs(sunOffset) / 60).rounded())
        let span = minutes < 60 ? "\(minutes) min" : (minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h \(minutes % 60) min")
        let sunEvent = kind == .rise ? "sunset" : "sunrise"
        let verb = kind == .rise ? "Rises" : "Sets"
        if minutes == 0 { return "\(verb) right at \(sunEvent)" }
        return "\(verb) \(span) \(sunOffset < 0 ? "before" : "after") \(sunEvent)"
    }

    /// What the sky around the low Moon will look like.
    var lookText: String {
        let s = sunAltitude
        if s >= 6 { return kind == .rise ? "pale in daylight at first" : "pale in daylight" }
        if s >= 2 { return kind == .rise ? "best as the sky starts to glow" : "fades as the sky brightens" }
        if s >= -6 { return "glowing twilight sky – the classic big orange Moon" }
        if s >= -12 { return "deep blue twilight sky" }
        return "orange Moon against a dark sky"
    }

    /// "Rises 33 min before sunset – glowing twilight sky – the classic big orange Moon".
    var skyText: String {
        guard let timing = timingText else { return lookText.prefix(1).uppercased() + lookText.dropFirst() }
        return "\(timing) – \(lookText)"
    }
}

/// Finds moonrises and moonsets around full Moon and rates how good they should look.
struct MoonForecaster {
    let observer: Observer

    /// The Moon has to be at least this full (about 3 days either side of full Moon).
    static let minIllumination = 0.9
    static let clearAltitude = 1.0
    static let bestAltitude = 3.0
    static let lowAltitude = 10.0
    static let pathTop = 15.0
    static let pathStep: TimeInterval = 120

    /// Topocentric altitude of the Moon's center minus its standard rise/set altitude
    /// (−34′ refraction minus the Moon's semi-diameter): 0 when the top edge touches a flat horizon.
    func horizonClearance(_ date: Date) -> Double {
        let state = Astro.moon(observer: observer, date: date)
        let parallax = Astro.moonEcliptic(date).parallax
        return state.position.altitude - (-0.5667 - 0.2725 * parallax)
    }

    /// Where you'd see the Moon's center (refraction applied).
    func apparentPosition(_ date: Date) -> Horizontal {
        var p = Astro.moon(observer: observer, date: date).position
        p.altitude += Astro.refraction(p.altitude)
        return p
    }

    /// Near-full moonrises and moonsets from `start` for `days`, including one whose best time is still going on.
    func events(from start: Date, days: Double = 60) -> [MoonHorizonEvent] {
        let begin = start.addingTimeInterval(-3 * 3600)
        let end = start.addingTimeInterval(days * 86_400)
        let fullMoons = Astro.fullMoons(from: begin.addingTimeInterval(-5 * 86_400), to: end.addingTimeInterval(5 * 86_400))
        guard !fullMoons.isEmpty else { return [] }

        var result: [MoonHorizonEvent] = []
        let step: TimeInterval = 600
        var t0 = begin, c0 = horizonClearance(begin)
        while t0 < end {
            let t1 = t0.addingTimeInterval(step), c1 = horizonClearance(t1)
            if (c0 < 0) != (c1 < 0) {
                let rising = c1 >= 0
                var lo = t0, hi = t1
                while hi.timeIntervalSince(lo) > 15 {
                    let mid = lo.addingTimeInterval(hi.timeIntervalSince(lo) / 2)
                    if (horizonClearance(mid) >= 0) == rising { hi = mid } else { lo = mid }
                }
                let when = lo.addingTimeInterval(hi.timeIntervalSince(lo) / 2)
                let illumination = Astro.moon(observer: observer, date: when).illumination
                if illumination >= Self.minIllumination,
                   let event = makeEvent(kind: rising ? .rise : .set, date: when, illumination: illumination, fullMoons: fullMoons),
                   event.bestEnd > start {
                    result.append(event)
                }
            }
            t0 = t1; c0 = c1
        }
        return result
    }

    private func makeEvent(kind: MoonHorizonEvent.Kind, date: Date, illumination: Double,
                           fullMoons: [Date]) -> MoonHorizonEvent? {
        // Path: rise → up to 15°, or 15° → set. At most 3 hours.
        var path: [MoonPathPoint] = []
        let direction: TimeInterval = kind == .rise ? 1 : -1
        var t = date
        for _ in 0..<90 {
            let p = apparentPosition(t)
            path.append(MoonPathPoint(date: t, position: p))
            if p.altitude >= Self.pathTop { break }
            t = t.addingTimeInterval(direction * Self.pathStep)
        }
        if kind == .set { path.reverse() }
        guard let first = path.first, let last = path.last else { return nil }

        func time(atAltitude a: Double) -> Date? {
            // The path climbs (rise) or falls (set); find where it crosses `a`, interpolating between samples.
            for (p, q) in zip(path, path.dropFirst()) {
                let (lo, hi) = (min(p.position.altitude, q.position.altitude), max(p.position.altitude, q.position.altitude))
                guard lo <= a, a <= hi, hi > lo else { continue }
                let f = (a - p.position.altitude) / (q.position.altitude - p.position.altitude)
                return p.date.addingTimeInterval(f * q.date.timeIntervalSince(p.date))
            }
            return nil
        }
        let clear = time(atAltitude: Self.clearAltitude) ?? (kind == .rise ? first.date : last.date)
        let low = time(atAltitude: Self.lowAltitude) ?? (kind == .rise ? last.date : first.date)
        let best = time(atAltitude: Self.bestAltitude) ?? clear
        let sun = Astro.sunHorizontal(observer: observer, date: best).altitude
        let parallax = Astro.moonEcliptic(date).parallax
        let full = fullMoons.min { abs($0.timeIntervalSince(date)) < abs($1.timeIntervalSince(date)) }!
        // Nearest sunset (for a moonrise) or sunrise (for a moonset).
        let sunAlt: (Date) -> Double = { Astro.sunHorizontal(observer: observer, date: $0).altitude }
        let sunEvent = Astro.nextCrossing(from: date.addingTimeInterval(-8 * 3600), within: 16 * 3600, step: 600,
                                          threshold: -0.833, rising: kind == .set, altitude: sunAlt)

        return MoonHorizonEvent(
            kind: kind, date: date, azimuth: apparentPosition(date).azimuth, illumination: illumination,
            fullMoon: full, distanceKm: Astro.wgs84A / sin(parallax * Astro.deg), sunAltitude: sun, path: path,
            bestStart: min(clear, low), bestEnd: max(clear, low),
            score: Self.score(illumination: illumination, sunAltitude: sun),
            sunOffset: sunEvent.map { date.timeIntervalSince($0) })
    }

    /// How good a low Moon looks: fuller is better, and best of all with the sky still glowing around it.
    static func score(illumination: Double, sunAltitude: Double) -> Double {
        let fullness = 0.5 + 0.5 * min(1, max(0, (illumination - minIllumination) / 0.08))
        return fullness * skyScore(sunAltitude: sunAltitude)
    }

    /// 1 in twilight (sun between +2° and −6°), lower in daylight (pale Moon) or full darkness (no glow, dark landscape).
    static func skyScore(sunAltitude s: Double) -> Double {
        switch s {
        case 6...: return 0.25
        case 2..<6: return 0.25 + 0.75 * (6 - s) / 4
        case -6..<2: return 1
        case -12 ..< -6: return 1 - 0.35 * (-6 - s) / 6
        default: return 0.65
        }
    }

    /// The event to show in the camera view: one happening right now, otherwise the best-looking
    /// rise or set still to come around the next full Moon.
    static func featured(_ events: [MoonHorizonEvent], after date: Date) -> MoonHorizonEvent? {
        let upcoming = events.filter { $0.bestEnd > date }
        if let live = upcoming.first(where: { $0.path.first!.date <= date && date <= $0.path.last!.date }) { return live }
        guard let cycle = upcoming.first?.fullMoon else { return nil }
        return upcoming.filter { $0.fullMoon == cycle }.max { $0.score < $1.score }
    }

    /// The best-looking event for each full Moon.
    static func bestPerFullMoon(_ events: [MoonHorizonEvent]) -> Set<String> {
        Set(Dictionary(grouping: events, by: \.fullMoon).values.compactMap { $0.max { $0.score < $1.score }?.id })
    }
}

extension Astro {
    /// Atmospheric refraction (degrees) to add to a true altitude (Sæmundsson), for a standard atmosphere.
    static func refraction(_ altitude: Double) -> Double {
        let h = max(altitude, -1.5)
        return 1.02 / tan((h + 10.3 / (h + 5.11)) * deg) / 60
    }

    /// Moon's elongation from the Sun measured eastward, 0–360° (0 = new, 180 = full).
    static func moonPhaseAngle(_ date: Date) -> Double {
        normalized(moonEcliptic(date).longitude - solarLongitudeOfDate(date))
    }

    /// Times of full Moon between two dates, to about a minute.
    static func fullMoons(from start: Date, to end: Date) -> [Date] {
        var result: [Date] = []
        var t = start
        while t < end {
            guard let full = nextCrossing(from: t, within: end.timeIntervalSince(t), step: 6 * 3600,
                                          threshold: 180, rising: true, altitude: moonPhaseAngle) else { break }
            result.append(full)
            t = full.addingTimeInterval(20 * 86_400)
        }
        return result
    }
}
