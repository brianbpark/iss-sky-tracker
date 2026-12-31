import XCTest
@testable import ISSSkyTracker

final class PlanetTests: XCTestCase {
    private let centreville = Observer(latitude: 38.84, longitude: -77.43)

    private func date(_ iso: String) -> Date {
        ISO8601DateFormatter().date(from: iso)!
    }

    /// JPL Horizons, geocentric, 2026-12-20 00:00 UT: apparent RA, Dec (degrees), magnitude, elongation.
    private let horizons: [(Planet, Double, Double, Double, Double)] = [
        (.mercury, 260.13217, -23.80276, -0.824, 7.1517),
        (.venus, 220.64994, -12.52812, -4.697, 46.0567),
        (.mars, 160.52482, 11.32420, 0.152, 110.3133),
        (.jupiter, 149.46880, 13.35799, -2.327, 121.1491),
        (.saturn, 8.34120, 0.87141, 0.690, 99.8975),
    ]

    func testPositionsMatchHorizons() {
        let t = date("2026-12-20T00:00:00Z")
        for (planet, ra, dec, mag, elongation) in horizons {
            let e = Planets.equatorial(planet, date: t)
            XCTAssertEqual(Astro.angleDifference(e.position.ra, ra), 0, accuracy: 0.1, "\(planet) RA")
            XCTAssertEqual(e.position.dec, dec, accuracy: 0.1, "\(planet) Dec")
            XCTAssertEqual(e.elongation, elongation, accuracy: 0.2, "\(planet) elongation")
            XCTAssertEqual(e.magnitude, mag, accuracy: 0.25, "\(planet) magnitude")
        }
    }

    func testBrighterPlanetsShowEarlierInTwilight() {
        XCTAssertEqual(Planets.sunLimit(magnitude: -4.5), -3)
        XCTAssertLessThan(Planets.sunLimit(magnitude: 0.7), Planets.sunLimit(magnitude: -2.3))
        XCTAssertEqual(Planets.sunLimit(magnitude: 3), -12)
    }

    /// Evening of 2026-12-20 in Centreville (5 PM EST): Saturn in the evening, Jupiter and Mars late,
    /// Venus before dawn, Mercury lost in the Sun's glare.
    func testTonightInCentreville() {
        let start = date("2026-12-20T22:00:00Z")
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        func hour(_ d: Date) -> Double {
            let c = calendar.dateComponents([.hour, .minute], from: d)
            return Double(c.hour!) + Double(c.minute!) / 60
        }
        let forecasts = Dictionary(uniqueKeysWithValues: Planets.forecasts(observer: centreville, from: start).map { ($0.planet, $0) })

        let mercury = forecasts[.mercury]!
        XCTAssertNil(mercury.window)
        XCTAssertEqual(mercury.reason, .nearSun)

        let saturn = forecasts[.saturn]!.window!
        XCTAssertTrue((17.3...18.5).contains(hour(saturn.start)), "Saturn shows at dusk, got \(hour(saturn.start))")
        XCTAssertTrue(saturn.bestPosition.compass.contains("S"))

        let venus = forecasts[.venus]!.window!
        XCTAssertTrue((3.0...7.0).contains(hour(venus.start)), "Venus rises before dawn, got \(hour(venus.start))")
        XCTAssertLessThan(hour(venus.end), 7.5)

        XCTAssertNotNil(forecasts[.jupiter]!.window)
        XCTAssertNotNil(forecasts[.mars]!.window)
        XCTAssertFalse(forecasts.values.contains { $0.isVisibleNow }, "Nothing shows at 5 PM")
    }

    /// The camera view always gets all five planets, each saying why it can't be seen (if it can't).
    func testCameraViewShowsEveryPlanet() {
        let t = date("2026-12-31T00:00:00Z")      // 7 PM EST on Dec 30
        let sun = Astro.sunHorizontal(observer: centreville, date: t).altitude
        let forecasts = Planets.forecasts(observer: centreville, from: t)
        XCTAssertEqual(forecasts.map(\.planet), Planet.allCases)
        for f in forecasts {
            let marker = PlanetMarker(state: f.now, sunAltitude: sun, nextRise: f.nextRise)
            if f.planet == .saturn {
                XCTAssertNil(marker.note)
            } else {
                XCTAssertFalse(marker.isUp)
                XCTAssertTrue(marker.note!.hasPrefix("rises "), marker.note!)
            }
        }
        let jupiterRise = forecasts.first { $0.planet == .jupiter }!.nextRise!
        XCTAssertEqual(jupiterRise.timeIntervalSince(date("2026-12-31T01:40:00Z")), 0, accuracy: 180)
    }
}
