# Moonies

An iPhone app that uses your location to tell you when and where to look up: International Space Station passes,
meteor showers, the full Moon rising or setting, the planets, and night rocket launches from the East Coast. Point the phone at the
sky and it draws each one over the live camera view.

(The Xcode project and bundle ID keep the original name, ISS Sky Tracker.)

## Features

- **Sky view (camera):** hold the phone up and the app draws the horizon, compass points, the ISS's
  current position and the path of the current or next pass, with a time tick every minute.
  An arrow at the screen edge points to the ISS (or to where it will appear) when it's out of frame.
  The top card shows whatever comes next (a rocket launch, the full Moon, meteors or an ISS pass) with a
  countdown, and lists the rest in order. Every card folds to a line or two when tapped.
- **Pass list:** every pass over the next 10 days, grouped by day, with the date, time, direction,
  maximum height and duration. By default it shows only the passes you can actually see.
- **Pass detail:** a sky chart of the path, exact appear/peak/disappear times and directions,
  a "Show this pass in the sky" button, and a reminder 10 minutes before the pass starts.

- **Meteor showers:** pick a place (your location or a searched town) and a start time, and the app says
  which showers are active, where each radiant is (direction, height, rising or sinking) and how many
  meteors to expect in the next hour. It also gives the best time that night, where to face, the Moon's
  phase and rise/set times, and a peak-night reminder. "Show in sky" draws the radiants on the camera view.
- **Full Moon rises and sets:** every moonrise and moonset within about 3 days of full Moon for the next
  two months, rated Excellent / Good / Fair by how full the Moon is and how bright the sky is around it.
  The camera view draws the Moon's path from the horizon up to 15°, highlights the stretch when it looks
  biggest and most orange (1–10° up) and points an arrow to it. Reminders go off 20 minutes ahead.
- **Planets:** the Moon & Planets tab lists Mercury, Venus, Mars, Jupiter and Saturn with when each can be seen
  in the next 24 hours, where to look at its best and how bright it is. The camera view circles all five at
  once, like the Moon, with a small arrow to each one outside the picture. Planets that can't be seen yet are
  dimmer and say why; ones that haven't risen are drawn below the horizon line with their rise time.
- **Rocket launches:** upcoming launches from Cape Canaveral, Kennedy Space Center and Wallops Island, with
  whether you can see each one from where you are: when it appears, in which direction, how high it climbs and
  whether its exhaust plume will be lit by the Sun. The camera view draws the estimated climb with a tick every
  minute, marks where it appears and where the engine cuts off, and points an arrow to it.

A pass counts as *visible* when the ISS is lit by the sun, your sky is dark (sun at least 6° below the
horizon) and the ISS is at least 10° above the horizon.

## How it works

| Piece | File |
|---|---|
| Orbit data (TLE) from [CelesTrak](https://celestrak.org), cached for 6 h | `ISSSkyTracker/Services/TLEService.swift` |
| SGP4 orbit propagator (near-Earth), checked against the Vallado 2006 reference values | `ISSSkyTracker/Orbit/SGP4.swift` |
| Sidereal time, Earth-fixed frames, sun position, Earth's shadow | `ISSSkyTracker/Orbit/Astro.swift` |
| Pass search and visibility | `ISSSkyTracker/Orbit/PassPredictor.swift` |
| Phone orientation (CoreMotion, true-north frame) | `ISSSkyTracker/Services/MotionService.swift` |
| Projection of sky directions onto the camera image | `ISSSkyTracker/Views/SkyOverlay.swift` |
| Meteor shower catalog (IMO 2026 working list) | `ISSSkyTracker/Resources/meteor_showers.json` |
| Meteor forecast: radiants, rates, Moon and twilight | `ISSSkyTracker/Orbit/MeteorShowers.swift` |
| Moonrise/moonset search, full Moon times and ratings | `ISSSkyTracker/Orbit/MoonEvents.swift` |
| Planet positions, brightness and when each can be seen | `ISSSkyTracker/Orbit/Planets.swift` |
| Launch schedule from [The Space Devs](https://thespacedevs.com) Launch Library 2, cached (1 h; 10 min near a launch) | `ISSSkyTracker/Services/LaunchService.swift` |
| Launch heading estimate, ascent model and visibility | `ISSSkyTracker/Orbit/Launches.swift` |

The orbit code depends only on Foundation, and there are no third-party dependencies.

## Meteor showers

**Data:** the shower list comes from the International Meteor Organization's *Meteor Shower Calendar 2026*:
Table 5 gives each shower's activity period, peak solar longitude, radiant, speed, population index r and ZHR,
and Table 6 gives the daily radiant drift. Profile slopes are from Jenniskens (1994) for the major showers and
are estimates for the minor ones. The IMO 2026 list folds the December Leonis Minorids into the Comae Berenicids,
so this app does too.

**Model:** for every 10 minutes of the hour the app works out:

- the solar longitude λ (J2000) and the shower's activity, ZHR(λ) = ZHRmax · 10^(−B·|λ − λmax|);
- the radiant, shifted by its daily drift, precessed to the date and converted to azimuth/altitude;
- the faintest star you can see (LM), starting from the sky setting (dark rural 6.5, rural/suburban 5.8,
  suburban 5.0, city 4.0) and lowered for twilight and for moonlight (the Moon's position and phase are computed);
- the rate you'd see: HR = ZHR · sin(radiant altitude) · r^−(6.5 − LM) · (1 − cloud cover), which is zero with the
  radiant below the horizon.

These are added up over the hour, plus random (sporadic) meteors, and shown as a range (N ± √N).

**Example:** from Centreville, VA on 2026-12-14 at 11 PM under a suburban sky, the Geminid radiant is in the
east, 52° up and rising. The Moon has set, and you'd see about 6–13 Geminids plus a few random meteors that hour.
The Geminid peak was 14 hours earlier (Dec 14, 14h UT) and rates fall quickly after it. A dark site would give
about four times as many.

**Limits:** the sky setting is your estimate, and the app does not forecast clouds. Real rates vary from year to year,
and outbursts can happen.

## Full Moon rises and sets

**When:** the Moon's position comes from the Astronomical Almanac's low-precision series (about 0.3°), with
parallax for your location. A rise or set is when the Moon's top edge touches a flat horizon (center 34′ of
refraction plus the Moon's semi-diameter below it). Against the US Naval Observatory for Washington, DC in
December 2026, rise and set times agree within 2 minutes and the full Moon time within about 12 minutes.

**Where it looks best:** a low Moon looks biggest and most orange, so the app highlights the time it spends
1–10° above the horizon and marks the spot 3° up. Each event is scored by how full the Moon is (90–98%+) and by
the Sun's height while the Moon is 3° up: best with the Sun between +2° and −6° (glowing twilight), lower in
daylight (pale Moon) or full darkness. The camera view shows the best-scoring event of the coming full Moon,
or one happening right now.

**Example:** from Washington, DC the full Moon rises on Wed, Dec 23, 2026 at 4:18 PM in the NE, 33 minutes
before sunset, rated Excellent (a supermoon, about 357,700 km away).

**Limits:** hills, trees and buildings delay the rise and hide the first minutes. The app assumes a flat horizon.

## Planets

**Where:** positions come from JPL's Keplerian elements for 1800–2050 (Standish), with light-travel time,
converted to your sky. Against JPL Horizons on Dec 20, 2026, every planet is within 0.1° and its brightness
within 0.25 magnitude.

**When you can see it:** at least 5° up, with the Sun far enough below the horizon for how bright the planet
is: 3° down for Venus, about 6° for Jupiter, 10° for Saturn, down to 12° for faint ones. A planet within 15°
of the Sun is listed as too close to the Sun to see.

**Example:** from Centreville, VA on the evening of Dec 20, 2026, Saturn is in the southwest until about
12:20 AM, Jupiter rises around 9:50 PM, Mars around 10:45 PM, Venus shows before dawn in the southeast, and
Mercury is lost in the Sun's glare.

## Rocket launches

**Schedule:** Launch Library 2's free API (`launches/upcoming`, locations Cape Canaveral SFS, Kennedy Space Center
and Wallops). Launches whose time is only known to the day or month are listed but not drawn.

**Heading:** launch providers rarely publish trajectories, so the app estimates the heading from the target orbit:
ISS and other ~52° orbits head northeast up the coast from Florida (southeast from Wallops), geostationary and
Moon missions head east, and polar orbits head south. When the mission doesn't say (Starlink, unnamed low-orbit
payloads, suborbital tests) the heading is marked as a guess, and you can pick another in the Launches tab.

**Climb:** a typical Falcon 9 ascent to low orbit: about 65 km up at first-stage cutoff (T+2:30) and about 200 km
up and 1,500 km downrange at second-stage cutoff (T+8:40). The app follows that along the heading on a great
circle and works out where it appears from your location every 5 seconds. It counts as visible at least 3° above
your horizon with the Sun at least 5° below it. The plume is "sunlit" when the rocket is outside Earth's shadow.

**Example:** the Falcon 9 Amazon Leo (LF-04) launch on Sat, Dec 19, 2026 at 3:53 AM from Cape Canaveral heads
northeast. From Centreville, VA it appears low in the south at about 3:57 AM (T+4:05), climbs to 14° in the
southeast and stays in view until the engine cuts off at T+8:40. A launch heading east or southeast stays too low
to see from northern Virginia.

**Limits:** real ascents differ by rocket and mission (smaller rockets like Electron climb differently), the heading
may be a guess, and launches slip or scrub often. Treat the path as a guide to where to look, not an exact track.

## Building

Requires a Mac with **Xcode 16 or newer** (free from the Mac App Store). You need an iPhone to test the camera and compass;
the simulator has no camera or compass, but the ISS tab works there.

1. Open `ISSSkyTracker.xcodeproj` in Xcode.
2. Select the **ISSSkyTracker** target → *Signing & Capabilities* → choose your Team
   (a free Apple ID works for running on your own phone).
3. Plug in your iPhone, select it as the run destination, and press **Run** (⌘R).
4. On the phone, allow Location, Camera and Motion access when asked.

The Xcode project is generated from `project.yml` with [XcodeGen](https://github.com/yonaskolb/XcodeGen).
After adding or removing source files, regenerate it:

```bash
brew install xcodegen && xcodegen generate
```

## Continuous integration

Each push to `main` runs `.github/workflows/build.yml` on a GitHub-hosted macOS runner, which builds the app and runs
the unit tests in the iOS Simulator. This confirms the app compiles. It does not put the app on a phone: that needs
Xcode on your Mac (steps above), or TestFlight with a paid Apple Developer account.

## Accuracy notes

- Predictions use the latest CelesTrak orbit data and are typically accurate to within a few seconds for the next few days.
  The ISS sometimes fires its engines, so the app refreshes the orbit data every few hours.
- Overlay accuracy depends on your phone's compass. If the path looks shifted sideways, move the phone in a
  figure-8 to recalibrate, and keep it away from metal and magnets.
