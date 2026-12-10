# ISS Sky Tracker

An iPhone app that uses your location to predict when the International Space Station will
be visible from where you are, and draws its trajectory over the live camera view when you point the phone at the sky.

## Features

- **Sky view (camera):** hold the phone up and the app draws the horizon, compass points, the ISS's
  current position and the path of the current or next pass, with a time tick every minute.
  An arrow at the screen edge points to the ISS (or to where it will appear) when it's out of frame.
- **Pass list:** every pass over the next 10 days, grouped by day, with the date, time, direction,
  maximum height and duration. By default it shows only the passes you can actually see.
- **Pass detail:** a sky chart of the path, exact appear/peak/disappear times and directions,
  a "Show this pass in the sky" button, and a reminder 10 minutes before the pass starts.

- **Meteor showers:** pick a place (your location or a searched town) and a start time, and the app says
  which showers are active, where each radiant is (direction, height, rising or sinking) and how many
  meteors to expect in the next hour. It also gives the best time that night, where to face, the Moon's
  phase and rise/set times, and a peak-night reminder. "Show in sky" draws the radiants on the camera view.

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

## Building

Requires a Mac with **Xcode 16 or newer** (free from the Mac App Store). You need an iPhone to test the camera and compass;
the simulator has no camera or compass, but the Passes tab works there.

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
