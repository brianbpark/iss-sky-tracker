import SwiftUI

/// Maps sky directions (azimuth/elevation) to points on the screen using the phone's orientation.
struct SkyProjection {
    /// Row-major rotation from the (north, west, up) frame into device coordinates.
    let m: [Double]
    let size: CGSize
    let focal: Double

    init(rotation: [Double], size: CGSize, verticalFOV: Double) {
        m = rotation
        self.size = size
        focal = Double(size.height) / 2 / tan(verticalFOV / 2 * Astro.deg)
    }

    func deviceVector(azimuth: Double, elevation: Double) -> Vec3 {
        let a = azimuth * Astro.deg, e = elevation * Astro.deg
        let north = cos(e) * cos(a), west = -cos(e) * sin(a), up = sin(e)
        return Vec3(x: m[0] * north + m[1] * west + m[2] * up,
                    y: m[3] * north + m[4] * west + m[5] * up,
                    z: m[6] * north + m[7] * west + m[8] * up)
    }

    /// Screen point for a sky direction, or nil if it is behind the camera.
    func project(azimuth: Double, elevation: Double) -> CGPoint? {
        let d = deviceVector(azimuth: azimuth, elevation: elevation)
        guard -d.z > 0.08 else { return nil }      // the camera looks along -z
        return CGPoint(x: Double(size.width) / 2 + focal * d.x / -d.z,
                       y: Double(size.height) / 2 - focal * d.y / -d.z)
    }

    func isOnScreen(_ p: CGPoint, inset: CGFloat = 0) -> Bool {
        CGRect(origin: .zero, size: size).insetBy(dx: inset, dy: inset).contains(p)
    }

    /// Screen-space angle (radians, 0 = right, positive = down) toward a sky direction.
    func screenDirection(azimuth: Double, elevation: Double) -> Double {
        let d = deviceVector(azimuth: azimuth, elevation: elevation)
        return atan2(-d.y, d.x)
    }

    /// Where the camera is pointing.
    var pointing: (azimuth: Double, elevation: Double) {
        let north = -m[6], west = -m[7], up = -m[8]
        var az = atan2(-west, north) / Astro.deg
        if az < 0 { az += 360 }
        return (az, asin(max(-1, min(1, up))) / Astro.deg)
    }
}

/// A meteor shower radiant to draw in the sky view.
struct RadiantMarker: Identifiable {
    var id: String
    var name: String
    var position: Horizontal
    /// The main shower: it gets the guide arrow and the "best area to watch" ring.
    var isPrimary: Bool

    init(_ forecast: ShowerForecast, isPrimary: Bool = false) {
        id = forecast.shower.code
        name = forecast.shower.name
        position = forecast.radiantAtStart
        self.isPrimary = isPrimary
    }

    /// The radiant where it is at `date` (it moves across the sky like the stars).
    init(_ forecast: ShowerForecast, at date: Date, observer: Observer, isPrimary: Bool = false) {
        id = forecast.shower.code
        name = forecast.shower.name
        position = forecast.shower.radiant(at: date, observer: observer)
        self.isPrimary = isPrimary
    }
}

/// A planet to circle in the sky view.
struct PlanetMarker: Identifiable {
    var state: PlanetState
    /// Why it can't be seen right now ("rises 9:12 PM", "sky too bright"), or nil when it can.
    var note: String?
    var id: Planet { state.planet }
    var isUp: Bool { state.position.altitude > -0.57 }

    init(state: PlanetState, sunAltitude: Double, nextRise: Date?) {
        self.state = state
        if state.position.altitude <= -0.57 {
            note = nextRise.map { "rises \($0.clock)" } ?? "below the horizon"
        } else if Planets.isVisible(state, sunAltitude: sunAltitude) {
            note = nil
        } else if state.elongation < Planets.nearSunLimit {
            note = "too close to the Sun"
        } else if sunAltitude > Planets.sunLimit(magnitude: state.magnitude) {
            note = "sky too bright"
        } else {
            note = "very low"
        }
    }
}

/// Draws the horizon, compass points, meteor radiants, the ISS trajectory and the ISS itself over the camera image.
struct SkyOverlay: View {
    let rotation: [Double]
    let verticalFOV: Double
    let pass: ISSPass?
    let now: ISSNow?
    var radiants: [RadiantMarker] = []
    var moonEvent: MoonHorizonEvent?
    var moonNow: MoonState?
    var launch: LaunchSighting?
    var planets: [PlanetMarker] = []

    var body: some View {
        GeometryReader { geo in
            let proj = SkyProjection(rotation: rotation, size: geo.size, verticalFOV: verticalFOV)
            Canvas { ctx, size in
                drawHorizon(&ctx, proj)
                if let main = radiants.first(where: \.isPrimary) { drawWatchArea(&ctx, proj, main) }
                for radiant in radiants { drawRadiant(&ctx, proj, radiant) }
                if let moonEvent { drawMoonPath(&ctx, proj, moonEvent) }
                for planet in planets { drawPlanet(&ctx, proj, planet) }
                drawMoonNow(&ctx, proj)
                if let launch { drawLaunch(&ctx, proj, launch) }
                if let pass { drawPass(&ctx, proj, pass) }
                drawISS(&ctx, proj)
                // Areas already taken by arrows and the crosshair, so the planet arrows can keep clear of them.
                var taken = [CGRect(x: size.width / 2 - 75, y: size.height / 2 - 20, width: 150, height: 85)]
                drawGuideArrow(&ctx, proj, size, &taken)
                drawRadiantArrow(&ctx, proj, size, &taken)
                drawMoonArrow(&ctx, proj, size, &taken)
                drawLaunchArrow(&ctx, proj, size, &taken)
                drawPlanetArrows(&ctx, proj, size, &taken)
            }
            .overlay(alignment: .center) { crosshair(proj) }
        }
        .allowsHitTesting(false)
    }

    // MARK: Horizon and compass

    private func drawHorizon(_ ctx: inout GraphicsContext, _ proj: SkyProjection) {
        var horizon = Path()
        var penDown = false
        for az in stride(from: 0.0, through: 360.0, by: 2) {
            if let p = proj.project(azimuth: az, elevation: 0) {
                penDown ? horizon.addLine(to: p) : horizon.move(to: p)
                penDown = true
            } else {
                penDown = false
            }
        }
        ctx.stroke(horizon, with: .color(.white.opacity(0.45)), style: StrokeStyle(lineWidth: 1.5, dash: [6, 6]))

        let points: [(String, Double)] = [("N", 0), ("NE", 45), ("E", 90), ("SE", 135),
                                          ("S", 180), ("SW", 225), ("W", 270), ("NW", 315)]
        for (label, az) in points {
            guard let p = proj.project(azimuth: az, elevation: 0) else { continue }
            let main = label.count == 1
            ctx.draw(Text(label)
                        .font(main ? .headline.bold() : .caption.bold())
                        .foregroundColor(label == "N" ? .red : .white),
                     at: CGPoint(x: p.x, y: p.y - 14))
        }
    }

    // MARK: Meteor radiants

    static let meteorColor = Color(red: 1, green: 0.55, blue: 0.85)

    /// A starburst: meteors from this shower appear anywhere, but their trails all point back to this spot.
    private func drawRadiant(_ ctx: inout GraphicsContext, _ proj: SkyProjection, _ radiant: RadiantMarker) {
        guard let p = proj.project(azimuth: radiant.position.azimuth, elevation: radiant.position.altitude) else { return }
        let up = radiant.position.altitude > 0
        let color = Self.meteorColor.opacity(up ? 1 : 0.55)
        let scale = radiant.isPrimary ? 1.0 : 0.7
        var streaks = Path()
        for i in 0..<10 {
            let angle = Double(i) / 10 * 2 * .pi + 0.3
            let inner = (i.isMultiple(of: 2) ? 12.0 : 16.0) * scale, outer = (i.isMultiple(of: 2) ? 44.0 : 30.0) * scale
            streaks.move(to: CGPoint(x: p.x + inner * cos(angle), y: p.y + inner * sin(angle)))
            streaks.addLine(to: CGPoint(x: p.x + outer * cos(angle), y: p.y + outer * sin(angle)))
        }
        ctx.stroke(streaks, with: .color(color.opacity(0.85)), style: StrokeStyle(lineWidth: 2, lineCap: .round))
        ctx.fill(Path(ellipseIn: CGRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10)), with: .color(color))
        let height = up ? "\(Int(radiant.position.altitude.rounded()))° up" : "below horizon"
        ctx.draw(Text("\(radiant.name) radiant · \(height)")
                    .font(radiant.isPrimary ? .subheadline.bold() : .caption.bold()).foregroundColor(color),
                 at: CGPoint(x: p.x, y: p.y + 50 * scale), anchor: .top)
    }

    /// Dashed ring 45° from the main radiant: looking there catches the most meteors with longer trails.
    private func drawWatchArea(_ ctx: inout GraphicsContext, _ proj: SkyProjection, _ radiant: RadiantMarker) {
        let ring = Astro.circle(around: radiant.position, radius: 45, points: 120)
        var path = Path()
        var penDown = false
        var top: (CGPoint, Double)?
        for h in ring {
            guard h.altitude > 0, let p = proj.project(azimuth: h.azimuth, elevation: h.altitude) else { penDown = false; continue }
            penDown ? path.addLine(to: p) : path.move(to: p)
            penDown = true
            if proj.isOnScreen(p, inset: 60), h.altitude > (top?.1 ?? -90) { top = (p, h.altitude) }
        }
        ctx.stroke(path, with: .color(Self.meteorColor.opacity(0.7)), style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
        if let (p, _) = top {
            ctx.draw(Text("Best area to watch").font(.caption.bold()).foregroundColor(Self.meteorColor),
                     at: CGPoint(x: p.x, y: p.y - 8), anchor: .bottom)
        }
    }

    /// Pink arrow at the screen edge toward the main radiant when it's out of frame.
    private func drawRadiantArrow(_ ctx: inout GraphicsContext, _ proj: SkyProjection, _ size: CGSize, _ taken: inout [CGRect]) {
        guard let main = radiants.first(where: \.isPrimary) else { return }
        let target = main.position
        if let p = proj.project(azimuth: target.azimuth, elevation: target.altitude), proj.isOnScreen(p, inset: 30) { return }
        drawArrow(&ctx, proj, size, &taken, azimuth: target.azimuth, elevation: target.altitude,
                  label: target.altitude > 0 ? main.name : "\(main.name) (below horizon)",
                  color: Self.meteorColor, margin: CGSize(width: 70, height: 175))
    }

    // MARK: Moon

    static let moonColor = Color(red: 1, green: 0.7, blue: 0.4)

    /// The Moon's path from the horizon up to 15° (or down to the horizon), with the best stretch highlighted.
    /// Time labels sit on one side of the path and the "Best" label on the other, so they don't collide.
    private func drawMoonPath(_ ctx: inout GraphicsContext, _ proj: SkyProjection, _ event: MoonHorizonEvent) {
        let color = Self.moonColor
        let points = event.path.map { proj.project(azimuth: $0.position.azimuth, elevation: $0.position.altitude) }

        /// Unit normal to the path at sample i, pointing to the right-hand side of the screen.
        func normal(_ i: Int) -> CGVector {
            let a = points[max(0, i - 1)] ?? points[i], b = points[min(points.count - 1, i + 1)] ?? points[i]
            guard let a, let b else { return CGVector(dx: 1, dy: 0) }
            let dx = b.x - a.x, dy = b.y - a.y, len = max(hypot(dx, dy), 0.001)
            var n = CGVector(dx: -dy / len, dy: dx / len)
            if n.dx < 0 || (n.dx == 0 && n.dy > 0) { n = CGVector(dx: -n.dx, dy: -n.dy) }
            return n
        }

        var all = Path(), best = Path()
        for i in 1..<max(points.count, 1) {
            guard let a = points[i - 1], let b = points[i] else { continue }
            var seg = Path(); seg.move(to: a); seg.addLine(to: b)
            all.addPath(seg)
            let t0 = event.path[i - 1].date, t1 = event.path[i].date
            if t1 > event.bestStart && t0 < event.bestEnd { best.addPath(seg) }
        }
        ctx.stroke(all, with: .color(color.opacity(0.7)), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [4, 6]))
        ctx.stroke(best, with: .color(color.opacity(0.3)), style: StrokeStyle(lineWidth: 12, lineCap: .round))
        ctx.stroke(best, with: .color(color), style: StrokeStyle(lineWidth: 3.5, lineCap: .round))

        // Time ticks every 15 minutes, labels on the right-hand side; none right next to the rise/set label.
        var previousSlot: Int?
        for (i, s) in event.path.enumerated() {
            let slot = Int(s.date.timeIntervalSince1970 / 900)
            defer { previousSlot = slot }
            let tickDate = Date(timeIntervalSince1970: Double(slot) * 900)
            guard let prev = previousSlot, slot != prev, abs(tickDate.timeIntervalSince(event.date)) > 6 * 60,
                  let p = points[i], proj.isOnScreen(p) else { continue }
            let n = normal(i)
            ctx.fill(Path(ellipseIn: CGRect(x: p.x - 3, y: p.y - 3, width: 6, height: 6)), with: .color(.white))
            ctx.draw(Text(tickDate.clock).font(.caption2.monospacedDigit()).foregroundColor(.white),
                     at: CGPoint(x: p.x + n.dx * 12, y: p.y + n.dy * 12), anchor: .leading)
        }

        // Where it touches the horizon.
        let edgeIndex = event.kind == .rise ? 0 : event.path.count - 1
        if let p = points[edgeIndex] {
            var half = Path()
            half.addArc(center: p, radius: 9, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
            half.closeSubpath()
            ctx.fill(half, with: .color(color))
            // Labels go below the horizon, where nothing else is drawn.
            let verb = event.kind == .rise ? "Moonrise" : "Moonset"
            drawCentered(&ctx, proj, Text("\(verb) \(event.date.clock)").font(.subheadline.bold()).foregroundColor(color),
                         at: CGPoint(x: p.x, y: p.y + 10))
            drawCentered(&ctx, proj, Text("Best \(event.bestStart.clock)–\(event.bestEnd.clock) while it's low").font(.caption.bold())
                            .foregroundColor(color.opacity(0.9)),
                         at: CGPoint(x: p.x, y: p.y + 32))
        }

        // The Moon at its best spot: just clear of the horizon, big and orange.
        // While it's actually up, the live "Moon now" marker takes its place.
        guard let b = event.bestPoint, let i = event.path.firstIndex(of: b), let p = points[i] else { return }
        let r = 14.0
        let moonIsUp = (moonNow?.position.altitude ?? -90) > -1 && Date() >= event.path.first!.date && Date() <= event.path.last!.date
        if !moonIsUp {
            ctx.fill(Path(ellipseIn: CGRect(x: p.x - r * 1.8, y: p.y - r * 1.8, width: r * 3.6, height: r * 3.6)),
                     with: .color(color.opacity(0.18)))
            ctx.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)), with: .color(color))
        }
    }

    /// Draws text centered under `point`, slid sideways if needed so it stays on screen.
    private func drawCentered(_ ctx: inout GraphicsContext, _ proj: SkyProjection, _ text: Text, at point: CGPoint) {
        let resolved = ctx.resolve(text)
        let half = resolved.measure(in: proj.size).width / 2
        let x = min(max(point.x, half + 8), proj.size.width - half - 8)
        ctx.draw(resolved, at: CGPoint(x: x, y: point.y), anchor: .top)
    }

    /// The Moon where it is right now, when it's up.
    private func drawMoonNow(_ ctx: inout GraphicsContext, _ proj: SkyProjection) {
        guard let moon = moonNow, moon.position.altitude > -1 else { return }
        let alt = moon.position.altitude + Astro.refraction(moon.position.altitude)
        guard let p = proj.project(azimuth: moon.position.azimuth, elevation: alt) else { return }
        let r = 16.0
        ctx.fill(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)), with: .color(.white.opacity(0.15)))
        ctx.stroke(Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)),
                   with: .color(.white.opacity(0.9)), lineWidth: 2)
        ctx.draw(Text("Moon \(Int((moon.illumination * 100).rounded()))%").font(.caption.bold()).foregroundColor(.white),
                 at: CGPoint(x: p.x, y: p.y - r - 4), anchor: .bottom)
    }

    /// Orange arrow toward the best spot for the featured moonrise/moonset when it's out of frame.
    private func drawMoonArrow(_ ctx: inout GraphicsContext, _ proj: SkyProjection, _ size: CGSize, _ taken: inout [CGRect]) {
        guard let event = moonEvent, let target = event.bestPoint?.position else { return }
        if let p = proj.project(azimuth: target.azimuth, elevation: target.altitude), proj.isOnScreen(p, inset: 30) { return }
        drawArrow(&ctx, proj, size, &taken, azimuth: target.azimuth, elevation: target.altitude,
                  label: event.kind == .rise ? "Moonrise" : "Moonset",
                  color: Self.moonColor, margin: CGSize(width: 57, height: 158))
    }

    // MARK: Planets

    static func planetColor(_ planet: Planet) -> Color {
        switch planet {
        case .mercury: return Color(red: 0.8, green: 0.78, blue: 0.75)
        case .venus: return Color(red: 1, green: 0.95, blue: 0.75)
        case .mars: return Color(red: 1, green: 0.45, blue: 0.3)
        case .jupiter: return Color(red: 1, green: 0.82, blue: 0.6)
        case .saturn: return Color(red: 0.95, green: 0.85, blue: 0.45)
        }
    }

    /// The same ring as the Moon's around every planet. One that can't be seen yet is dimmer and says why;
    /// one that hasn't risen is drawn where it is, below the horizon line.
    private func drawPlanet(_ ctx: inout GraphicsContext, _ proj: SkyProjection, _ marker: PlanetMarker) {
        let pos = marker.state.position
        guard let p = proj.project(azimuth: pos.azimuth, elevation: Self.apparentAltitude(marker)) else { return }
        let strength = marker.note == nil ? 1 : 0.65
        let r = 16.0
        let ring = Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
        ctx.fill(ring, with: .color(.white.opacity(0.15 * strength)))
        ctx.stroke(ring, with: .color(.white.opacity(0.9 * strength)), lineWidth: 2)
        ctx.draw(Text(marker.state.planet.name).font(.caption.bold()).foregroundColor(.white.opacity(strength)),
                 at: CGPoint(x: p.x, y: p.y - r - 4), anchor: .bottom)
        if let note = marker.note {
            ctx.draw(Text(note).font(.caption2).foregroundColor(.white.opacity(0.75)),
                     at: CGPoint(x: p.x, y: p.y + r + 4), anchor: .top)
        }
    }

    /// Refraction only matters near and above the horizon.
    private static func apparentAltitude(_ marker: PlanetMarker) -> Double {
        let alt = marker.state.position.altitude
        return marker.isUp ? alt + Astro.refraction(alt) : alt
    }

    /// A small labeled arrow toward every planet that's out of frame, slid around the ring so none overlap.
    private func drawPlanetArrows(_ ctx: inout GraphicsContext, _ proj: SkyProjection, _ size: CGSize, _ taken: inout [CGRect]) {
        for marker in planets {
            let azimuth = marker.state.position.azimuth, alt = Self.apparentAltitude(marker)
            if let p = proj.project(azimuth: azimuth, elevation: alt), proj.isOnScreen(p, inset: 16) { continue }
            let color = Self.planetColor(marker.state.planet).opacity(marker.isUp ? 1 : 0.7)
            let text = ctx.resolve(Text(marker.state.planet.name).font(.caption.bold()).foregroundColor(color))
            let t = text.measure(in: size)
            let chip = CGSize(width: t.width + 32, height: 24)
            let angle = proj.screenDirection(azimuth: azimuth, elevation: alt)
            let rx: Double = size.width / 2 - chip.width / 2 - 8
            let ry: Double = size.height * 0.2
            func frame(_ a: Double) -> CGRect {
                let midX: Double = size.width / 2 + rx * cos(a)
                let midY: Double = size.height / 2 + ry * sin(a)
                return CGRect(x: midX - chip.width / 2, y: midY - chip.height / 2, width: chip.width, height: chip.height)
            }
            func isFree(_ r: CGRect) -> Bool {
                let padded = r.insetBy(dx: -2, dy: -2)
                return !taken.contains { $0.intersects(padded) }
            }
            // Nearest free spot to the true direction, trying 4° further to either side each time.
            var rect = frame(angle)
            for i in 0...45 {
                let step: Double = Double(i) * 4 * Astro.deg
                if let free = [frame(angle + step), frame(angle - step)].first(where: isFree) {
                    rect = free
                    break
                }
            }
            taken.append(rect)

            ctx.fill(Path(roundedRect: rect, cornerRadius: rect.height / 2), with: .color(.black.opacity(0.4)))
            var arrow = Path()
            arrow.move(to: CGPoint(x: 9, y: 0))
            arrow.addLine(to: CGPoint(x: -6, y: -6.5))
            arrow.addLine(to: CGPoint(x: -3, y: 0))
            arrow.addLine(to: CGPoint(x: -6, y: 6.5))
            arrow.closeSubpath()
            // The arrow keeps the true direction even when its label had to move.
            let transform = CGAffineTransform(translationX: rect.minX + 14, y: rect.midY).rotated(by: angle)
            ctx.fill(arrow.applying(transform), with: .color(color))
            ctx.draw(text, at: CGPoint(x: rect.minX + 26, y: rect.midY), anchor: .leading)
        }
    }

    // MARK: Rocket launch

    static let launchColor = Color(red: 0.4, green: 1, blue: 0.6)
    static let plumeColor = Color(red: 0.65, green: 0.85, blue: 1)

    /// The rocket's climb as seen from here: dim where it's too low or the sky is too bright, bright green
    /// where you can see it, with a blue glow where the exhaust plume is lit by the Sun.
    private func drawLaunch(_ ctx: inout GraphicsContext, _ proj: SkyProjection, _ s: LaunchSighting) {
        let points = s.path.map { $0.position.altitude > -3 ? proj.project(azimuth: $0.position.azimuth, elevation: $0.position.altitude) : nil }
        var hidden = Path(), seen = Path(), plume = Path()
        for i in 1..<max(points.count, 1) {
            guard let a = points[i - 1], let b = points[i] else { continue }
            var seg = Path(); seg.move(to: a); seg.addLine(to: b)
            let p = s.path[i - 1], q = s.path[i]
            if p.visible && q.visible {
                seen.addPath(seg)
                if p.sunlit && q.sunlit { plume.addPath(seg) }
            } else {
                hidden.addPath(seg)
            }
        }
        ctx.stroke(hidden, with: .color(.white.opacity(0.45)), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [3, 6]))
        ctx.stroke(plume, with: .color(Self.plumeColor.opacity(0.35)), style: StrokeStyle(lineWidth: 18, lineCap: .round))
        ctx.stroke(seen, with: .color(Self.launchColor.opacity(0.3)), style: StrokeStyle(lineWidth: 10, lineCap: .round))
        ctx.stroke(seen, with: .color(Self.launchColor), style: StrokeStyle(lineWidth: 3.5, lineCap: .round))

        // A tick every minute after liftoff, labelled with the clock time and mission clock.
        for (i, point) in s.path.enumerated() where point.visible && Int(point.secondsAfterLiftoff) % 60 == 0 {
            guard let p = points[i], proj.isOnScreen(p) else { continue }
            ctx.fill(Path(ellipseIn: CGRect(x: p.x - 3, y: p.y - 3, width: 6, height: 6)), with: .color(.white))
            ctx.draw(Text("\(point.date.clock) · \(point.secondsAfterLiftoff.missionClock)")
                        .font(.caption2.monospacedDigit()).foregroundColor(.white),
                     at: CGPoint(x: p.x, y: p.y + 6), anchor: .top)
        }

        if let a = s.appears, let i = s.path.firstIndex(of: a), let p = points[i] {
            ctx.fill(Path(ellipseIn: CGRect(x: p.x - 6, y: p.y - 6, width: 12, height: 12)), with: .color(Self.launchColor))
            ctx.draw(Text("Appears \(a.date.clock) (\(a.secondsAfterLiftoff.missionClock))").font(.caption.bold())
                        .foregroundColor(Self.launchColor),
                     at: CGPoint(x: p.x, y: p.y - 10), anchor: .bottom)
        }
        if let d = s.disappears, let i = s.path.firstIndex(of: d), let p = points[i], d != s.appears {
            let cutoff = d.secondsAfterLiftoff >= LaunchSightingModel.engineCutoff - 1
            ctx.fill(Path(ellipseIn: CGRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10)), with: .color(.white))
            ctx.draw(Text("\(cutoff ? "Engine off" : "Drops out of view") \(d.date.clock)").font(.caption.bold())
                        .foregroundColor(.white),
                     at: CGPoint(x: p.x, y: p.y - 9), anchor: .bottom)
        }

        // Which way the launch site is (it's below your horizon unless you're close).
        if let p = proj.project(azimuth: s.padAzimuth, elevation: 0), proj.isOnScreen(p, inset: 10) {
            var mark = Path()
            mark.move(to: CGPoint(x: p.x - 7, y: p.y + 3)); mark.addLine(to: CGPoint(x: p.x + 7, y: p.y + 3))
            mark.addLine(to: CGPoint(x: p.x, y: p.y + 14)); mark.closeSubpath()
            ctx.fill(mark, with: .color(Self.launchColor.opacity(0.8)))
            drawCentered(&ctx, proj, Text("\(s.launch.siteName) · \(Int(s.padDistanceKm.rounded())) km").font(.caption2.bold())
                            .foregroundColor(Self.launchColor.opacity(0.9)),
                         at: CGPoint(x: p.x, y: p.y + 16))
        }
    }

    /// Green arrow toward where the rocket appears (or where it is, during the launch) when out of frame.
    private func drawLaunchArrow(_ ctx: inout GraphicsContext, _ proj: SkyProjection, _ size: CGSize, _ taken: inout [CGRect]) {
        guard let s = launch, let appears = s.appears else { return }
        let now = Date()
        let inFlight = s.path.last { $0.visible && $0.date <= now }
        let target = inFlight ?? appears
        if let p = proj.project(azimuth: target.position.azimuth, elevation: target.position.altitude), proj.isOnScreen(p, inset: 30) { return }
        drawArrow(&ctx, proj, size, &taken, azimuth: target.position.azimuth, elevation: target.position.altitude,
                  label: inFlight == nil ? "Rocket appears" : "Rocket", color: Self.launchColor, margin: CGSize(width: 50, height: 150))
    }

    // MARK: Trajectory

    private func drawPass(_ ctx: inout GraphicsContext, _ proj: SkyProjection, _ pass: ISSPass) {
        var visible = Path(), hidden = Path()
        var last: (CGPoint, Bool)?
        for s in pass.path {
            guard let p = proj.project(azimuth: s.azimuth, elevation: s.elevation) else { last = nil; continue }
            let isVis = s.isNakedEyeVisible
            if let (lp, lv) = last {
                var seg = Path(); seg.move(to: lp); seg.addLine(to: p)
                if isVis && lv { visible.addPath(seg) } else { hidden.addPath(seg) }
            }
            last = (p, isVis)
        }
        ctx.stroke(hidden, with: .color(.white.opacity(0.6)), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [3, 7]))
        ctx.stroke(visible, with: .color(.yellow.opacity(0.35)), style: StrokeStyle(lineWidth: 10, lineCap: .round))
        ctx.stroke(visible, with: .color(.yellow), style: StrokeStyle(lineWidth: 3.5, lineCap: .round))

        // Time ticks once a minute.
        for s in pass.path where Int(s.date.timeIntervalSince1970) % 60 < 5 {
            guard let p = proj.project(azimuth: s.azimuth, elevation: s.elevation), proj.isOnScreen(p) else { continue }
            ctx.fill(Path(ellipseIn: CGRect(x: p.x - 3, y: p.y - 3, width: 6, height: 6)), with: .color(.white))
            ctx.draw(Text(s.date.clock).font(.caption2.monospacedDigit()).foregroundColor(.white),
                     at: CGPoint(x: p.x + 6, y: p.y + 4), anchor: .topLeading)
        }

        // Start and end markers.
        let start = pass.displayStart, end = pass.displayEnd
        if let p = proj.project(azimuth: start.azimuth, elevation: start.elevation) {
            ctx.fill(Path(ellipseIn: CGRect(x: p.x - 6, y: p.y - 6, width: 12, height: 12)), with: .color(.green))
            ctx.draw(Text("Appears \(start.date.clock)").font(.caption.bold()).foregroundColor(.green),
                     at: CGPoint(x: p.x, y: p.y - 12), anchor: .bottom)
        }
        if let p = proj.project(azimuth: end.azimuth, elevation: end.elevation) {
            ctx.fill(Path(ellipseIn: CGRect(x: p.x - 6, y: p.y - 6, width: 12, height: 12)), with: .color(.red))
            ctx.draw(Text("Gone \(end.date.clock)").font(.caption.bold()).foregroundColor(.red),
                     at: CGPoint(x: p.x, y: p.y - 12), anchor: .bottom)
        }
    }

    // MARK: ISS marker

    private func drawISS(_ ctx: inout GraphicsContext, _ proj: SkyProjection) {
        guard let sky = now?.sky, sky.elevation > -1,
              let p = proj.project(azimuth: sky.azimuth, elevation: sky.elevation) else { return }
        ctx.fill(Path(ellipseIn: CGRect(x: p.x - 18, y: p.y - 18, width: 36, height: 36)), with: .color(.cyan.opacity(0.25)))
        ctx.stroke(Path(ellipseIn: CGRect(x: p.x - 18, y: p.y - 18, width: 36, height: 36)), with: .color(.cyan), lineWidth: 2)
        ctx.fill(Path(ellipseIn: CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8)), with: .color(.white))
        ctx.draw(Text("ISS  \(Int(sky.elevation.rounded()))°").font(.headline).foregroundColor(.cyan),
                 at: CGPoint(x: p.x, y: p.y + 24), anchor: .top)
    }

    /// Arrow at the screen edge pointing toward the ISS (if up) or where it will appear.
    private func drawGuideArrow(_ ctx: inout GraphicsContext, _ proj: SkyProjection, _ size: CGSize, _ taken: inout [CGRect]) {
        let target: (az: Double, el: Double, label: String)
        if let sky = now?.sky, sky.elevation > 0 {
            target = (sky.azimuth, sky.elevation, "ISS")
        } else if let pass {
            target = (pass.displayStart.azimuth, pass.displayStart.elevation, "ISS")
        } else {
            return
        }
        if let p = proj.project(azimuth: target.az, elevation: target.el), proj.isOnScreen(p, inset: 30) { return }

        drawArrow(&ctx, proj, size, &taken, azimuth: target.az, elevation: target.el, label: target.label,
                  color: .yellow, margin: CGSize(width: 44, height: 140))
    }

    private func drawArrow(_ ctx: inout GraphicsContext, _ proj: SkyProjection, _ size: CGSize, _ taken: inout [CGRect],
                           azimuth: Double, elevation: Double, label: String, color: Color, margin: CGSize) {
        let angle = proj.screenDirection(azimuth: azimuth, elevation: elevation)
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        let rx = size.width / 2 - margin.width, ry = size.height / 2 - margin.height
        let tip = CGPoint(x: center.x + rx * cos(angle), y: center.y + ry * sin(angle))

        var arrow = Path()
        arrow.move(to: CGPoint(x: 18, y: 0))
        arrow.addLine(to: CGPoint(x: -12, y: -13))
        arrow.addLine(to: CGPoint(x: -6, y: 0))
        arrow.addLine(to: CGPoint(x: -12, y: 13))
        arrow.closeSubpath()
        let transform = CGAffineTransform(translationX: tip.x, y: tip.y).rotated(by: angle)
        ctx.fill(arrow.applying(transform), with: .color(color))
        // Label just behind the arrow's tail, anchored so the text runs away from the arrow.
        let c = cos(angle), s = sin(angle)
        let labelPoint = CGPoint(x: tip.x - 22 * c, y: tip.y - 22 * s)
        let anchor: UnitPoint
        if c < -0.4 { anchor = s < -0.4 ? .topLeading : (s > 0.4 ? .bottomLeading : .leading) }
        else if c > 0.4 { anchor = s < -0.4 ? .topTrailing : (s > 0.4 ? .bottomTrailing : .trailing) }
        else { anchor = s < 0 ? .top : .bottom }
        let text = ctx.resolve(Text(label).font(.caption.bold()).foregroundColor(color))
        ctx.draw(text, at: labelPoint, anchor: anchor)
        let t = text.measure(in: size)
        taken.append(CGRect(x: tip.x - 18, y: tip.y - 18, width: 36, height: 36))
        taken.append(CGRect(x: labelPoint.x - anchor.x * t.width, y: labelPoint.y - anchor.y * t.height,
                            width: t.width, height: t.height))
    }

    private func crosshair(_ proj: SkyProjection) -> some View {
        let p = proj.pointing
        return VStack(spacing: 6) {
            Image(systemName: "plus")
                .font(.system(size: 28, weight: .ultraLight))
                .foregroundStyle(.white.opacity(0.7))
            Text("\(Int(p.azimuth.rounded()))° \(Astro.compass(p.azimuth)) · \(Int(p.elevation.rounded()))° up")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.white.opacity(0.8))
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(.black.opacity(0.35), in: Capsule())
        }
        .offset(y: 22)
    }
}
