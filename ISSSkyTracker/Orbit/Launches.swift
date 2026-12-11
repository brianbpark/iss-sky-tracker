import Foundation

/// An upcoming launch (from The Space Devs' Launch Library 2), keeping only what the app uses.
struct Launch: Identifiable, Hashable, Codable {
    var id: String
    var name: String
    /// "No earlier than": the planned liftoff time.
    var net: Date
    var windowStart: Date?
    var windowEnd: Date?
    /// "Go", "TBC", "TBD", "Hold", "Success", …
    var status: String
    var statusName: String
    /// How exact `net` is: "SEC", "MIN", "HR", "DAY", "M" (month), "Q1", "Y", … (nil if not given).
    var netPrecision: String?
    var provider: String
    var rocket: String
    var mission: String
    var missionDescription: String
    /// Orbit abbreviation, e.g. "LEO", "GTO", "PO", "SSO", "Sub", "LO".
    var orbit: String?
    var padName: String
    var locationName: String
    var latitude: Double
    var longitude: Double

    /// True when the liftoff time is known to the hour or better; otherwise the date is a placeholder.
    var hasLaunchTime: Bool {
        switch netPrecision {
        case "SEC", "MIN", "HR": return true
        case nil: return status == "Go" || status == "TBC"
        default: return false
        }
    }

    /// "Cape Canaveral", "Kennedy Space Center", "Wallops Island".
    var siteName: String {
        let n = locationName.lowercased()
        if n.contains("wallops") { return "Wallops Island" }
        if n.contains("kennedy") { return "Kennedy Space Center" }
        if n.contains("cape canaveral") { return "Cape Canaveral" }
        return locationName.components(separatedBy: ",").first ?? locationName
    }

    var isWallops: Bool { locationName.lowercased().contains("wallops") }
}

// MARK: - Launch Library 2 JSON

/// The parts of a Launch Library 2 `launches/upcoming` response that the app reads.
struct LaunchLibraryResponse: Decodable {
    let results: [Item]

    struct Named: Decodable { let name: String?; let abbrev: String? }

    struct Item: Decodable {
        let id: String
        let name: String
        let net: String
        let window_start: String?
        let window_end: String?
        let status: Named?
        let net_precision: Named?
        let launch_service_provider: Named?
        let rocket: Rocket?
        let mission: Mission?
        let pad: Pad

        struct Rocket: Decodable {
            let configuration: Config?
            struct Config: Decodable { let name: String?; let full_name: String? }
        }
        struct Mission: Decodable {
            let name: String?
            let description: String?
            let orbit: Named?
        }
        struct Pad: Decodable {
            let name: String?
            let latitude: FlexibleDouble?
            let longitude: FlexibleDouble?
            let location: Named?
        }
    }

    /// Launch Library has sent coordinates both as numbers and as strings.
    struct FlexibleDouble: Decodable {
        let value: Double?
        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if let d = try? c.decode(Double.self) { value = d }
            else if let s = try? c.decode(String.self) { value = Double(s) }
            else { value = nil }
        }
    }

    var launches: [Launch] {
        let iso = ISO8601DateFormatter()
        let isoFraction = ISO8601DateFormatter()
        isoFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        func date(_ s: String?) -> Date? { s.flatMap { iso.date(from: $0) ?? isoFraction.date(from: $0) } }

        return results.compactMap { r in
            guard let net = date(r.net), let lat = r.pad.latitude?.value, let lon = r.pad.longitude?.value else { return nil }
            let parts = r.name.components(separatedBy: " | ")
            return Launch(
                id: r.id, name: r.name, net: net,
                windowStart: date(r.window_start), windowEnd: date(r.window_end),
                status: r.status?.abbrev ?? "TBD", statusName: r.status?.name ?? "To be determined",
                netPrecision: r.net_precision?.abbrev,
                provider: r.launch_service_provider?.name ?? "",
                rocket: r.rocket?.configuration?.name ?? parts.first ?? "Rocket",
                mission: r.mission?.name ?? parts.last ?? r.name,
                missionDescription: r.mission?.description ?? "",
                orbit: r.mission?.orbit?.abbrev,
                padName: r.pad.name ?? "",
                locationName: r.pad.location?.name ?? "",
                latitude: lat, longitude: lon)
        }
    }
}

// MARK: - Which way it flies

/// The direction a rocket heads after liftoff (degrees from true north), and why we think so.
struct LaunchHeading: Hashable {
    var azimuth: Double
    var label: String       // "Northeast"
    var reason: String      // "ISS orbit, 51.6°"
    /// True when the mission doesn't say, so this is our best guess.
    var isGuess: Bool
    var isUserChoice = false

    var compass: String { Astro.compass(azimuth) }
}

enum LaunchTrajectory {
    /// Launch azimuth for an orbit inclination from a pad latitude (spherical Earth, Earth's rotation ignored).
    /// `northward` picks the up-the-coast solution; otherwise the southeast one.
    static func azimuth(latitude: Double, inclination: Double, northward: Bool) -> Double {
        let s = cos(inclination * Astro.deg) / cos(latitude * Astro.deg)
        let a = s >= 1 ? 90 : asin(s) / Astro.deg
        return northward ? a : 180 - a
    }

    /// The headings the user can pick from for a launch site.
    static func choices(for launch: Launch) -> [LaunchHeading] {
        let lat = launch.latitude
        return [
            LaunchHeading(azimuth: azimuth(latitude: lat, inclination: 51.6, northward: true), label: "Northeast",
                          reason: "up the coast, like ISS launches", isGuess: false, isUserChoice: true),
            LaunchHeading(azimuth: 95, label: "East", reason: "out over the Atlantic, like geostationary launches",
                          isGuess: false, isUserChoice: true),
            LaunchHeading(azimuth: azimuth(latitude: lat, inclination: 43, northward: false), label: "Southeast",
                          reason: "toward the Bahamas", isGuess: false, isUserChoice: true),
            LaunchHeading(azimuth: 170, label: "South", reason: "polar orbit, down the Florida coast",
                          isGuess: false, isUserChoice: true),
        ]
    }

    /// Best estimate of a launch's heading from its target orbit and mission.
    static func estimate(for launch: Launch) -> LaunchHeading {
        let text = "\(launch.name) \(launch.mission) \(launch.missionDescription)".lowercased()
        let orbit = launch.orbit ?? ""
        let lat = launch.latitude
        /// Whole-word (or whole-phrase) match, so "iss" doesn't match "mission".
        func has(_ words: String...) -> Bool {
            words.contains { word in
                text.range(of: "(^|[^a-z0-9])" + NSRegularExpression.escapedPattern(for: word) + "($|[^a-z0-9])",
                           options: .regularExpression) != nil
            }
        }
        func inclined(_ inc: Double, _ why: String, guess: Bool = false) -> LaunchHeading {
            // Wallops sends mid-inclination launches southeast over the ocean; the Florida coast sends them northeast.
            let north = !launch.isWallops
            return LaunchHeading(azimuth: azimuth(latitude: lat, inclination: inc, northward: north),
                                 label: north ? "Northeast" : "Southeast", reason: why, isGuess: guess)
        }
        let east = { (why: String) in LaunchHeading(azimuth: 95, label: "East", reason: why, isGuess: false) }

        // The target orbit decides first; mission text can mention the Moon's poles, a polar lander, etc.
        if ["PO", "SSO"].contains(orbit) {
            return LaunchHeading(azimuth: 170, label: "South", reason: "polar orbit", isGuess: false)
        }
        if ["GTO", "GEO", "Direct-GEO", "GSO", "SSTO"].contains(orbit) { return east("geostationary orbit") }
        if ["LO", "TLI", "Heliocentric", "HCO", "L1", "L2", "Selenocentric", "Mars"].contains(orbit) {
            return east("Moon or deep space")
        }
        if has("iss", "international space station", "cygnus", "axiom", "starliner", "dragon", "haven-1")
            || text.range(of: "\\b(crew|crs|ax|ng)-[0-9]", options: .regularExpression) != nil {
            return inclined(51.6, "ISS orbit, 51.6°")
        }
        if has("polar orbit", "sun-synchronous", "sun synchronous") {
            return LaunchHeading(azimuth: 170, label: "South", reason: "polar orbit", isGuess: false)
        }
        if has("geostationary", "geosynchronous") { return east("geostationary orbit") }
        if has("lunar", "moon", "mars", "asteroid") { return east("Moon or deep space") }
        if has("amazon leo", "kuiper") { return inclined(51.9, "Amazon Leo orbit, about 52°") }
        if has("globalstar") { return inclined(52, "Globalstar orbit, 52°") }
        if has("bluebird", "ast spacemobile") { return inclined(53, "BlueBird orbit, 53°") }
        if has("gps") || orbit == "MEO" { return inclined(55, "GPS orbit, 55°") }
        if has("starlink") { return inclined(53, "Starlink – could also head southeast", guess: true) }
        if has("mid-inclination") { return inclined(45, "mid-inclination orbit") }
        if orbit == "Sub" || has("haste", "suborbital") {
            return LaunchHeading(azimuth: launch.isWallops ? 125 : 95, label: launch.isWallops ? "Southeast" : "East",
                                 reason: "suborbital test – path not published", isGuess: true)
        }
        if orbit == "LEO" { return inclined(51.6, "low Earth orbit – exact orbit not published", guess: true) }
        return LaunchHeading(azimuth: 95, label: "East", reason: "orbit not published", isGuess: true)
    }
}

// MARK: - Where you'd see it

/// One moment of the climb to orbit as seen from the observer.
struct LaunchPathPoint: Hashable {
    var secondsAfterLiftoff: Double
    var date: Date
    /// Where you'd see it (refraction applied).
    var position: Horizontal
    var altitudeKm: Double
    var rangeKm: Double
    /// The rocket and its exhaust are lit by the Sun (high up, after sunset or before sunrise).
    var sunlit: Bool
    /// High enough above your horizon (3°) with your sky dark enough to see it.
    var visible: Bool
}

/// How (and whether) a launch can be seen from one place.
struct LaunchSighting: Hashable, Identifiable {
    enum Verdict: Hashable { case visible, daylight, tooLow, noTime }

    let launch: Launch
    let heading: LaunchHeading
    /// Every 5 s from liftoff to second-stage engine cutoff.
    let path: [LaunchPathPoint]
    /// Sun altitude at your location 4 minutes after liftoff.
    let observerSunAltitude: Double
    /// Distance from you to the pad (km).
    let padDistanceKm: Double
    /// Where the pad is from you.
    let padAzimuth: Double

    var id: String { launch.id }

    var visiblePoints: [LaunchPathPoint] { path.filter(\.visible) }
    var appears: LaunchPathPoint? { path.first(where: \.visible) }
    var disappears: LaunchPathPoint? { path.last(where: \.visible) }
    var peak: LaunchPathPoint? { visiblePoints.max { $0.position.altitude < $1.position.altitude } }
    var maxElevation: Double { path.map(\.position.altitude).max() ?? -90 }
    /// The exhaust plume high up is lit by the Sun while your sky is dark: the glowing "jellyfish".
    var hasSunlitPlume: Bool { observerSunAltitude < LaunchSightingModel.darkSky && path.contains { $0.visible && $0.sunlit } }
    var isNight: Bool { observerSunAltitude < LaunchSightingModel.darkSky }

    var verdict: Verdict {
        if !launch.hasLaunchTime { return .noTime }
        if appears != nil { return .visible }
        return isNight ? .tooLow : .daylight
    }

    /// How long it's in view, in seconds.
    var visibleDuration: Double {
        guard let a = appears, let d = disappears else { return 0 }
        return d.secondsAfterLiftoff - a.secondsAfterLiftoff
    }
}

/// Builds an approximate ascent (a typical Falcon 9-class climb to low orbit) along the estimated heading,
/// and works out where it appears in your sky.
enum LaunchSightingModel {
    /// Lower than this the rocket is lost in haze, trees and buildings near the horizon.
    static let minElevation = 3.0
    /// Your sky has to be at least this dark (Sun altitude) to see the rocket.
    static let darkSky = -5.0
    /// Second-stage engine cutoff for a typical launch to low orbit.
    static let engineCutoff = 520.0
    static let step = 5.0

    /// (seconds after liftoff, altitude km, downrange km) for a typical Falcon 9 launch to low orbit.
    /// Altitudes follow published webcast telemetry; downrange integrates a horizontal speed that rises to
    /// about 1.6 km/s at first-stage cutoff (T+2:30) and 7.45 km/s at second-stage cutoff (T+8:40).
    static let ascent: [(t: Double, altitude: Double, downrange: Double)] = [
        (0, 0, 0), (30, 2.5, 0), (60, 10, 4), (90, 24, 15), (120, 42, 37), (150, 65, 76), (180, 88, 125),
        (210, 105, 183), (240, 122, 253), (270, 135, 336), (300, 148, 433), (330, 158, 544), (360, 168, 672),
        (390, 176, 815), (420, 184, 976), (450, 190, 1154), (480, 196, 1350), (510, 200, 1565), (540, 203, 1788),
    ]

    static func ascentState(_ t: Double) -> (altitude: Double, downrange: Double) {
        guard t > 0 else { return (0, 0) }
        for (a, b) in zip(ascent, ascent.dropFirst()) where t <= b.t {
            let f = (t - a.t) / (b.t - a.t)
            return (a.altitude + f * (b.altitude - a.altitude), a.downrange + f * (b.downrange - a.downrange))
        }
        let last = ascent[ascent.count - 1]
        return (last.altitude, last.downrange)
    }

    /// Point `distance` km from a start point along an initial bearing (great circle, spherical Earth).
    static func destination(latitude: Double, longitude: Double, azimuth: Double, distanceKm: Double) -> (Double, Double) {
        let r = 6371.0
        let la = latitude * Astro.deg, lo = longitude * Astro.deg, az = azimuth * Astro.deg, d = distanceKm / r
        let la2 = asin(sin(la) * cos(d) + cos(la) * sin(d) * cos(az))
        let lo2 = lo + atan2(sin(az) * sin(d) * cos(la), cos(d) - sin(la) * sin(la2))
        return (la2 / Astro.deg, lo2 / Astro.deg)
    }

    static func sighting(for launch: Launch, heading: LaunchHeading, observer: Observer) -> LaunchSighting {
        let pad = Observer(latitude: launch.latitude, longitude: launch.longitude)
        let padLook = observer.lookAngles(toEcef: pad.ecef)
        let sun4 = Astro.sunHorizontal(observer: observer, date: launch.net.addingTimeInterval(240)).altitude

        var path: [LaunchPathPoint] = []
        var t = 0.0
        while t <= engineCutoff {
            let date = launch.net.addingTimeInterval(t)
            let state = ascentState(t)
            let ground = destination(latitude: launch.latitude, longitude: launch.longitude,
                                     azimuth: heading.azimuth, distanceKm: state.downrange)
            let rocket = Observer(latitude: ground.0, longitude: ground.1, altitudeKm: state.altitude).ecef
            let look = observer.lookAngles(toEcef: rocket)
            let elevation = look.elevation + Astro.refraction(look.elevation)
            let sunEcef = Astro.temeToEcef(Astro.sunPosition(date), gmst: Astro.gmst(date))
            let sunlit = state.altitude > 1 && Astro.isSunlit(sat: rocket, sun: sunEcef)
            let observerSun = Astro.sunHorizontal(observer: observer, date: date).altitude
            let visible = elevation >= minElevation && observerSun < darkSky && launch.hasLaunchTime
            path.append(LaunchPathPoint(secondsAfterLiftoff: t, date: date,
                                        position: Horizontal(azimuth: look.azimuth, altitude: elevation),
                                        altitudeKm: state.altitude, rangeKm: look.rangeKm, sunlit: sunlit, visible: visible))
            t += step
        }
        return LaunchSighting(launch: launch, heading: heading, path: path, observerSunAltitude: sun4,
                              padDistanceKm: padLook.rangeKm, padAzimuth: padLook.azimuth)
    }

    /// The launch to show in the camera view: one in flight now, otherwise the next one you can see.
    static func featured(_ sightings: [LaunchSighting], after date: Date) -> LaunchSighting? {
        let visible = sightings
            .filter { $0.verdict == .visible && $0.launch.net.addingTimeInterval(engineCutoff) > date }
            .sorted { $0.launch.net < $1.launch.net }
        return visible.first
    }
}

extension Double {
    /// "T+3:40".
    var missionClock: String {
        let s = Int(self.rounded())
        return "T+\(s / 60):" + String(format: "%02d", s % 60)
    }
}
