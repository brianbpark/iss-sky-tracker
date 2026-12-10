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

/// Draws the horizon, compass points, meteor radiants, the ISS trajectory and the ISS itself over the camera image.
struct SkyOverlay: View {
    let rotation: [Double]
    let verticalFOV: Double
    let pass: ISSPass?
    let now: ISSNow?
    var radiants: [RadiantMarker] = []

    var body: some View {
        GeometryReader { geo in
            let proj = SkyProjection(rotation: rotation, size: geo.size, verticalFOV: verticalFOV)
            Canvas { ctx, size in
                drawHorizon(&ctx, proj)
                if let main = radiants.first(where: \.isPrimary) { drawWatchArea(&ctx, proj, main) }
                for radiant in radiants { drawRadiant(&ctx, proj, radiant) }
                if let pass { drawPass(&ctx, proj, pass) }
                drawISS(&ctx, proj)
                drawGuideArrow(&ctx, proj, size)
                drawRadiantArrow(&ctx, proj, size)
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
    private func drawRadiantArrow(_ ctx: inout GraphicsContext, _ proj: SkyProjection, _ size: CGSize) {
        guard let main = radiants.first(where: \.isPrimary) else { return }
        let target = main.position
        if let p = proj.project(azimuth: target.azimuth, elevation: target.altitude), proj.isOnScreen(p, inset: 30) { return }
        drawArrow(&ctx, proj, size, azimuth: target.azimuth, elevation: target.altitude,
                  label: target.altitude > 0 ? main.name : "\(main.name) (below horizon)",
                  color: Self.meteorColor, margin: CGSize(width: 70, height: 175))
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
    private func drawGuideArrow(_ ctx: inout GraphicsContext, _ proj: SkyProjection, _ size: CGSize) {
        let target: (az: Double, el: Double, label: String)
        if let sky = now?.sky, sky.elevation > 0 {
            target = (sky.azimuth, sky.elevation, "ISS")
        } else if let pass {
            target = (pass.displayStart.azimuth, pass.displayStart.elevation, "Appears here")
        } else {
            return
        }
        if let p = proj.project(azimuth: target.az, elevation: target.el), proj.isOnScreen(p, inset: 30) { return }

        drawArrow(&ctx, proj, size, azimuth: target.az, elevation: target.el, label: target.label,
                  color: .yellow, margin: CGSize(width: 44, height: 140))
    }

    private func drawArrow(_ ctx: inout GraphicsContext, _ proj: SkyProjection, _ size: CGSize,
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
        let labelPoint = CGPoint(x: tip.x - 34 * cos(angle), y: tip.y - 34 * sin(angle))
        ctx.draw(Text(label).font(.caption.bold()).foregroundColor(color), at: labelPoint)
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
