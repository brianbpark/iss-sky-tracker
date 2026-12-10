import XCTest
@testable import ISSSkyTracker

final class MeteorTests: XCTestCase {
    private let centreville = Observer(latitude: 38.84, longitude: -77.43)

    private func date(_ iso: String) -> Date {
        ISO8601DateFormatter().date(from: iso)!
    }

    /// 2026-12-14 23:00 in Centreville (EST, UTC−5).
    private var scenarioStart: Date { date("2026-12-15T04:00:00Z") }

    func testCatalogLoads() {
        let catalog = ShowerCatalog.bundled
        XCTAssertEqual(catalog.year, 2026)
        for code in ["QUA", "LYR", "ETA", "PER", "ORI", "LEO", "GEM", "URS", "HYD", "MON", "COM"] {
            XCTAssertTrue(catalog.showers.contains { $0.code == code }, code)
        }
    }

    // MARK: Coordinates

    func testHorizontalMatchesMeeusExample13b() {
        // Meeus, Astronomical Algorithms, example 13.b: Venus from the US Naval Observatory,
        // 1987 April 10, 19:21:00 UT → azimuth 68.0337° west of south, altitude 15.1249°.
        let usno = Observer(latitude: 38 + 55 / 60.0 + 17 / 3600.0, longitude: -(77 + 3 / 60.0 + 56 / 3600.0))
        let venus = Equatorial(ra: 347.3193375, dec: -6.719891667)
        let h = Astro.horizontal(venus, observer: usno, date: date("1987-04-10T19:21:00Z"))
        XCTAssertEqual(h.azimuth, 68.0337 + 180, accuracy: 0.02)
        XCTAssertEqual(h.altitude, 15.1249, accuracy: 0.02)
    }

    func testPolarisAltitudeIsLatitude() {
        let polaris = Astro.precessFromJ2000(Equatorial(ra: 37.954, dec: 89.264), to: scenarioStart)
        for hour in stride(from: 0.0, to: 24, by: 3) {
            let h = Astro.horizontal(polaris, observer: centreville, date: scenarioStart.addingTimeInterval(hour * 3600))
            XCTAssertEqual(h.altitude, centreville.latitude, accuracy: 0.8)
        }
    }

    // MARK: Solar longitude

    func testSolarLongitudeMatchesMeeusExample25a() {
        // Meeus example 25.a: 1992 October 13.0 TD → apparent longitude 199.90895°.
        XCTAssertEqual(Astro.solarLongitudeOfDate(date("1992-10-12T23:59:01Z")), 199.909, accuracy: 0.01)
    }

    func testSolarLongitudeJ2000MatchesIMOGeminidPeak() {
        // IMO 2026 calendar: Geminid maximum 2026 December 14, 14h UT, λ⊙ = 262.2° (J2000).
        XCTAssertEqual(Astro.solarLongitude(date("2026-12-14T14:00:00Z")), 262.2, accuracy: 0.03)
    }

    // MARK: Activity profile

    func testZHRProfile() {
        let symmetric = MeteorShower(code: "TST", name: "Test", activeFrom: "", activeTo: "",
                                     beginLongitude: 90, endLongitude: 110, peakLongitude: 100, zhr: 40,
                                     radiantRA: 0, radiantDec: 0, speed: 40, populationIndex: 2.5,
                                     driftRA: 0, driftDec: 0, slopeRise: 0.3, slopeFall: 0.3)
        XCTAssertEqual(symmetric.zhr(atSolarLongitude: 100), 40, accuracy: 1e-9)
        for d in [0.5, 1, 3] {
            XCTAssertEqual(symmetric.zhr(atSolarLongitude: 100 - d), symmetric.zhr(atSolarLongitude: 100 + d), accuracy: 1e-9)
            XCTAssertLessThan(symmetric.zhr(atSolarLongitude: 100 + d), 40)
        }
        XCTAssertEqual(symmetric.zhr(atSolarLongitude: 111), 0)

        // Wraps through 0°: the Quadrantids are active Dec 28–Jan 12.
        let qua = ShowerCatalog.bundled.showers.first { $0.code == "QUA" }!
        XCTAssertTrue(qua.isActive(atSolarLongitude: 283))
        XCTAssertFalse(qua.isActive(atSolarLongitude: 300))
    }

    // MARK: The Centreville question

    func testCentrevilleDecember14At11PM() throws {
        let forecaster = MeteorForecaster(observer: centreville)
        let forecast = forecaster.forecast(start: scenarioStart, conditions: MeteorConditions(sky: .suburban))

        XCTAssertFalse(forecast.darkness.isTooBright)
        XCTAssertLessThan(forecast.darkness.moon.position.altitude, 0, "a young crescent Moon has set by 11 PM")

        let top = try XCTUnwrap(forecast.showers.first)
        XCTAssertEqual(top.shower.code, "GEM")
        XCTAssertTrue(top.isWorthLooking)
        XCTAssertTrue((60...110).contains(top.radiantAtStart.azimuth), "azimuth \(top.radiantAtStart.azimuth)")
        XCTAssertTrue((45...60).contains(top.radiantAtStart.altitude), "altitude \(top.radiantAtStart.altitude)")
        XCTAssertTrue(top.isRising)
        // The 2026 peak is 14 h earlier (Dec 14, 14h UT) and Geminid rates fall fast after it,
        // so a suburban observer sees about ten in this hour: far fewer than the ~35 at the peak.
        XCTAssertTrue((4...20).contains(top.expected), "expected \(top.expected)")

        XCTAssertFalse(forecast.showers.contains { $0.shower.code == "URS" }, "Ursids start Dec 17")
        XCTAssertGreaterThan(forecast.sporadic, 0.5)
    }

    func testNoMeteorsWithRadiantDown() {
        XCTAssertEqual(MeteorForecaster.hourlyRate(zhr: 100, radiantAltitude: -5, populationIndex: 2.5,
                                                   limitingMagnitude: 6.5, cloudFraction: 0), 0)
        XCTAssertEqual(MeteorForecaster.hourlyRate(zhr: 100, radiantAltitude: 90, populationIndex: 2.5,
                                                   limitingMagnitude: 6.5, cloudFraction: 0), 100, accuracy: 1e-9)
    }

    func testFullMoonLowersTheCount() {
        let none = MeteorForecaster.magnitudeLosses(base: 6.5, sunAltitude: -30, moonAltitude: -10, moonIllumination: 1)
        let full = MeteorForecaster.magnitudeLosses(base: 6.5, sunAltitude: -30, moonAltitude: 60, moonIllumination: 1)
        XCTAssertEqual(none.moon, 0)
        XCTAssertGreaterThan(full.moon, 1)
        let dark = MeteorForecaster.hourlyRate(zhr: 100, radiantAltitude: 60, populationIndex: 2.2,
                                               limitingMagnitude: 6.5 - none.moon, cloudFraction: 0)
        let moonlit = MeteorForecaster.hourlyRate(zhr: 100, radiantAltitude: 60, populationIndex: 2.2,
                                                  limitingMagnitude: 6.5 - full.moon, cloudFraction: 0)
        XCTAssertLessThan(moonlit, dark * 0.5)
    }

    func testWatchAreaRingIs45DegreesFromTheRadiant() {
        for center in [Horizontal(azimuth: 84, altitude: 52), Horizontal(azimuth: 0, altitude: 89.9), Horizontal(azimuth: 200, altitude: -10)] {
            let ring = Astro.circle(around: center, radius: 45, points: 36)
            XCTAssertEqual(ring.count, 37)
            for p in ring {
                let cosD = sin(center.altitude * Astro.deg) * sin(p.altitude * Astro.deg)
                    + cos(center.altitude * Astro.deg) * cos(p.altitude * Astro.deg) * cos((p.azimuth - center.azimuth) * Astro.deg)
                XCTAssertEqual(acos(max(-1, min(1, cosD))) / Astro.deg, 45, accuracy: 1e-6)
            }
        }
    }

    func testCountText() {
        XCTAssertEqual(0.2.meteorCountText, "fewer than 1")
        XCTAssertEqual(1.5.meteorCountText, "up to 3")
        XCTAssertEqual(9.0.meteorCountText, "about 6–12")
    }
}
