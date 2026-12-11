import XCTest
@testable import ISSSkyTracker

final class LaunchTests: XCTestCase {
    let dc = Observer(latitude: 38.8895, longitude: -77.0353)

    /// Trimmed from a real Launch Library 2 response (Dec 2026); the second pad sends coordinates as strings.
    let sample = """
    {"count": 2, "results": [
      {"id": "9b9db235-8ffb-4569-b09b-0e852ad231a0", "name": "Falcon 9 Block 5 | Amazon Leo (LF-04)",
       "net": "2026-12-19T08:53:00Z", "window_start": "2026-12-19T08:53:00Z", "window_end": "2026-12-19T11:18:00Z",
       "status": {"id": 1, "name": "Go for Launch", "abbrev": "Go"},
       "net_precision": {"id": 1, "name": "Minute", "abbrev": "MIN"},
       "launch_service_provider": {"id": 121, "name": "SpaceX"},
       "rocket": {"configuration": {"name": "Falcon 9", "full_name": "Falcon 9 Block 5"}},
       "mission": {"name": "Amazon Leo (LF-04)", "description": "Amazon Leo, formerly known as Project Kuiper, is a mega constellation of satellites in Low Earth Orbit.",
                   "orbit": {"id": 8, "name": "Low Earth Orbit", "abbrev": "LEO"}},
       "pad": {"name": "Space Launch Complex 40", "latitude": 28.56194122, "longitude": -80.57735736,
               "location": {"id": 12, "name": "Cape Canaveral SFS, FL, USA"}}},
      {"id": "x2", "name": "HASTE | Blizzard", "net": "2026-12-14T17:30:00Z", "window_start": null, "window_end": null,
       "status": {"abbrev": "Go", "name": "Go for Launch"}, "net_precision": {"abbrev": "HR"},
       "launch_service_provider": {"name": "Rocket Lab"},
       "rocket": {"configuration": {"name": "HASTE"}},
       "mission": {"name": "Blizzard", "description": "Sub-orbital launch under Rocket Lab's HASTE program, details TBD.", "orbit": {"abbrev": "Sub"}},
       "pad": {"name": "Rocket Lab Launch Complex 2", "latitude": "37.8338", "longitude": "-75.4882",
               "location": {"name": "Wallops Flight Facility, Virginia, USA"}}}
    ]}
    """

    func launches() throws -> [Launch] {
        try JSONDecoder().decode(LaunchLibraryResponse.self, from: Data(sample.utf8)).launches
    }

    func testDecodesLaunchLibrary() throws {
        let l = try launches()
        XCTAssertEqual(l.count, 2)
        XCTAssertEqual(l[0].rocket, "Falcon 9")
        XCTAssertEqual(l[0].mission, "Amazon Leo (LF-04)")
        XCTAssertEqual(l[0].siteName, "Cape Canaveral")
        XCTAssertEqual(l[0].net, ISO8601DateFormatter().date(from: "2026-12-19T08:53:00Z"))
        XCTAssertTrue(l[0].hasLaunchTime)
        XCTAssertEqual(l[1].latitude, 37.8338, accuracy: 1e-6)
        XCTAssertTrue(l[1].isWallops)
        XCTAssertEqual(l[1].siteName, "Wallops Island")
    }

    func testLaunchAzimuths() {
        // ISS (51.6°) from the Cape heads about 45° (northeast); from Wallops ISS launches go southeast.
        XCTAssertEqual(LaunchTrajectory.azimuth(latitude: 28.56, inclination: 51.6, northward: true), 45, accuracy: 1)
        XCTAssertEqual(LaunchTrajectory.azimuth(latitude: 37.83, inclination: 51.6, northward: false), 128, accuracy: 1.5)
        XCTAssertEqual(LaunchTrajectory.azimuth(latitude: 28.56, inclination: 28.5, northward: true), 90, accuracy: 0.5)
    }

    func testHeadingEstimates() throws {
        let l = try launches()
        let leo = LaunchTrajectory.estimate(for: l[0])
        XCTAssertEqual(leo.label, "Northeast")
        XCTAssertFalse(leo.isGuess)
        XCTAssertEqual(LaunchTrajectory.estimate(for: l[1]).label, "Southeast")
        XCTAssertTrue(LaunchTrajectory.estimate(for: l[1]).isGuess)

        var geo = l[0]; geo.mission = "USSF-31"; geo.missionDescription = "Classified mission"; geo.orbit = "Direct-GEO"
        XCTAssertEqual(LaunchTrajectory.estimate(for: geo).label, "East")
        var polar = geo; polar.orbit = "PO"
        XCTAssertEqual(LaunchTrajectory.estimate(for: polar).label, "South")
        var lander = geo; lander.orbit = "LO"; lander.mission = "Griffin Mission One"
        lander.missionDescription = "Lander headed for the lunar south pole region."
        XCTAssertEqual(LaunchTrajectory.estimate(for: lander).label, "East")
        var crew = geo; crew.orbit = "LEO"; crew.mission = "Crew-14"
        XCTAssertEqual(LaunchTrajectory.estimate(for: crew).reason, "ISS orbit, 51.6°")
        // "mission" must not count as "ISS".
        var other = geo; other.name = "Falcon 9 | Demo"; other.orbit = "LEO"; other.mission = "Demo"; other.missionDescription = "A commercial mission to low orbit."
        XCTAssertTrue(LaunchTrajectory.estimate(for: other).isGuess)
    }

    func testNightNortheastLaunchIsVisibleLowInTheSouthFromDC() throws {
        // Dec 19, 2026, 3:53 AM EST from SLC-40, heading northeast: East Coast viewers see it rise in the
        // south a few minutes after liftoff and climb into the southeast before the engine cuts off.
        let launch = try launches()[0]
        let s = LaunchSightingModel.sighting(for: launch, heading: LaunchTrajectory.estimate(for: launch), observer: dc)
        XCTAssertEqual(s.verdict, .visible)
        XCTAssertTrue(s.isNight)
        let appears = try XCTUnwrap(s.appears), peak = try XCTUnwrap(s.peak)
        XCTAssertTrue((180...300).contains(appears.secondsAfterLiftoff), "appears \(appears.secondsAfterLiftoff.missionClock)")
        XCTAssertTrue((165...205).contains(appears.position.azimuth), "appears az \(appears.position.azimuth)")
        XCTAssertTrue((10...20).contains(peak.position.altitude), "peak \(peak.position.altitude)")
        XCTAssertTrue((110...160).contains(peak.position.azimuth), "peak az \(peak.position.azimuth)")
        XCTAssertGreaterThan(s.visibleDuration, 180)
        XCTAssertFalse(s.hasSunlitPlume, "3:53 AM is too far from sunrise for a sunlit plume")
        XCTAssertEqual(s.padDistanceKm, 1190, accuracy: 30)
        XCTAssertEqual(Astro.compass(s.padAzimuth), "SSW")
        XCTAssertEqual(LaunchSightingModel.featured([s], after: launch.net.addingTimeInterval(-86_400))?.id, launch.id)
    }

    func testEastAndSoutheastLaunchesStayTooLowFromDC() throws {
        let launch = try launches()[0]
        let choices = LaunchTrajectory.choices(for: launch)
        for label in ["East", "Southeast", "South"] {
            let heading = choices.first { $0.label == label }!
            let s = LaunchSightingModel.sighting(for: launch, heading: heading, observer: dc)
            XCTAssertEqual(s.verdict, .tooLow, label)
            XCTAssertNil(LaunchSightingModel.featured([s], after: launch.net.addingTimeInterval(-60)))
        }
    }

    func testDaytimeAndUnscheduledLaunches() throws {
        var day = try launches()[0]
        day.net = ISO8601DateFormatter().date(from: "2026-12-19T17:00:00Z")!   // noon EST
        let s = LaunchSightingModel.sighting(for: day, heading: LaunchTrajectory.estimate(for: day), observer: dc)
        XCTAssertEqual(s.verdict, .daylight)
        XCTAssertNil(s.appears)

        var tbd = day; tbd.netPrecision = "M"
        XCTAssertEqual(LaunchSightingModel.sighting(for: tbd, heading: LaunchTrajectory.estimate(for: tbd), observer: dc).verdict, .noTime)
    }

    func testTwilightLaunchHasSunlitPlume() throws {
        // About 50 minutes after sunset in DC: the sky is dark, but the rocket 150+ km up is still in sunlight.
        var dusk = try launches()[0]
        dusk.net = ISO8601DateFormatter().date(from: "2026-12-19T22:35:00Z")!
        let s = LaunchSightingModel.sighting(for: dusk, heading: LaunchTrajectory.estimate(for: dusk), observer: dc)
        XCTAssertEqual(s.verdict, .visible)
        XCTAssertTrue(s.hasSunlitPlume)
    }

    func testWallopsLaunchIsHighAndQuick() throws {
        var w = try launches()[1]
        w.net = ISO8601DateFormatter().date(from: "2026-12-15T02:00:00Z")!   // 9 PM EST
        let s = LaunchSightingModel.sighting(for: w, heading: LaunchTrajectory.estimate(for: w), observer: dc)
        XCTAssertEqual(s.verdict, .visible)
        XCTAssertLessThan(s.appears!.secondsAfterLiftoff, 90)
        XCTAssertGreaterThan(s.peak!.position.altitude, 12)
        XCTAssertEqual(s.padDistanceKm, 150, accuracy: 30)
    }
}
