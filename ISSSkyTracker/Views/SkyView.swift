import SwiftUI

/// Camera view: point the phone at the sky to see where the ISS is and where it will pass.
struct SkyView: View {
    @EnvironmentObject private var model: AppModel
    @StateObject private var motion = MotionService()
    @StateObject private var camera = CameraService()
    // Each card folds to a single line when tapped; the choice is remembered.
    @AppStorage("sky.collapsed.next") private var nextCollapsed = false
    @AppStorage("sky.collapsed.meteors") private var meteorsCollapsed = false
    @AppStorage("sky.collapsed.pass") private var passCollapsed = false
    @AppStorage("sky.collapsed.moon") private var moonCollapsed = false
    @AppStorage("sky.collapsed.launch") private var launchCollapsed = false

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.02, green: 0.03, blue: 0.12), .black],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
            if !camera.isDenied && !camera.isUnavailable {
                CameraPreview(session: camera.session).ignoresSafeArea()
            }
            if let rotation = motion.rotation {
                SkyOverlay(rotation: rotation, verticalFOV: camera.verticalFOV,
                           pass: model.skyPass, now: model.now, radiants: model.skyRadiants,
                           moonEvent: model.skyMoonEvent, moonNow: model.moonNow, launch: model.skyLaunch)
                    .ignoresSafeArea()
            }
            VStack(spacing: 10) {
                NextUpCard(model: model, collapsed: $nextCollapsed)
                notices
                Spacer()
                LaunchBanner(model: model, collapsed: $launchCollapsed)
                MoonBanner(model: model, collapsed: $moonCollapsed)
                MeteorBanner(model: model, collapsed: $meteorsCollapsed)
                PassBanner(pass: model.skyPass, now: model.now, isSelected: model.selectedPass != nil,
                           collapsed: $passCollapsed) {
                    model.selectedPass = nil
                }
            }
            .padding()
        }
        .onAppear { camera.start(); motion.start() }
        .onDisappear { camera.stop(); motion.stop() }
    }

    @ViewBuilder private var notices: some View {
        if model.location.isDenied {
            Notice(icon: "location.slash", text: "Location access is off. Turn it on in Settings to predict passes for where you are.")
        }
        if motion.isUnavailable {
            Notice(icon: "gyroscope", text: "This device has no compass/motion sensors, so the sky overlay can't be shown. Use the ISS tab.")
        } else if motion.needsCalibration {
            Notice(icon: "arrow.triangle.2.circlepath", text: "Compass needs calibrating: move your phone in a figure-8.")
        }
        if camera.isDenied {
            Notice(icon: "camera", text: "Camera access is off. The overlay still works, but you won't see the sky behind it.")
        }
        if let error = model.errorMessage {
            Notice(icon: "wifi.exclamationmark", text: error)
        }
    }
}

/// A card over the camera view that folds to one line (its title and a short summary) when tapped.
private struct SkyCard<Accessory: View, Details: View>: View {
    let title: String
    var icon: String?
    /// An asset-catalog image to use instead of an SF Symbol.
    var image: String?
    let color: Color
    let summary: String
    @Binding var collapsed: Bool
    @ViewBuilder var accessory: () -> Accessory
    @ViewBuilder var details: () -> Details

    private var titleView: some View {
        Group {
            if let image {
                Label { Text(title) } icon: {
                    Image(image).resizable().scaledToFit().frame(width: 14, height: 14)
                }
            } else if let icon {
                Label(title, systemImage: icon)
            } else {
                Text(title)
            }
        }
        .font(.caption.bold())
        .foregroundStyle(color)
        .fixedSize()
    }

    private var summaryText: some View {
        Text(summary).font(.subheadline.weight(.semibold))
    }

    private var chevron: some View {
        Image(systemName: collapsed ? "chevron.down" : "chevron.up")
            .font(.caption.bold())
            .foregroundStyle(.secondary)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if collapsed {
                // Title and summary on one line if the whole summary fits, otherwise the summary goes underneath.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        titleView
                        summaryText.fixedSize()
                        Spacer(minLength: 4)
                        chevron
                    }
                    HStack(alignment: .top, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            titleView
                            summaryText
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                                .truncationMode(.tail)
                        }
                        Spacer(minLength: 4)
                        chevron
                    }
                }
            } else {
                HStack(spacing: 8) {
                    titleView
                    Spacer(minLength: 4)
                    accessory()
                    chevron
                }
                details()
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, collapsed ? 9 : 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
        .environment(\.colorScheme, .dark)
        .contentShape(RoundedRectangle(cornerRadius: 14))
        .onTapGesture { withAnimation(.snappy(duration: 0.25)) { collapsed.toggle() } }
        .accessibilityHint(collapsed ? "Tap to show details" : "Tap to fold to one line")
    }
}

/// When and where to look for the next rocket launch you can see.
private struct LaunchBanner: View {
    @ObservedObject var model: AppModel
    @Binding var collapsed: Bool

    var body: some View {
        if let s = model.skyLaunch, let appears = s.appears, let peak = s.peak {
            let isSelected = model.selectedLaunchID != nil
            let launch = s.launch
            SkyCard(title: title(s, isSelected: isSelected), image: "rocket", color: SkyOverlay.launchColor,
                    summary: "\(launch.net.shortDayTitle) \(launch.net.clock) · look \(appears.position.compass)",
                    collapsed: $collapsed) {
                HStack(spacing: 12) {
                    if isSelected {
                        Button("Show next") { model.selectedLaunchID = nil }
                    }
                    Button("Details") { model.tab = .launches }
                }
                .font(.caption)
            } details: {
                Text("\(launch.net.shortDayTitle), \(launch.net.clock) · \(launch.rocket)")
                    .font(.title3.bold())
                Text("\(launch.mission) from \(launch.siteName)")
                    .font(.subheadline)
                Text("Look \(appears.position.compass) from \(appears.date.clock) (\(appears.secondsAfterLiftoff.missionClock)) · climbs to \(Int(peak.position.altitude.rounded()))° in the \(peak.position.compass) · in view about \(Int((s.visibleDuration / 60).rounded())) min\(s.hasSunlitPlume ? " · sunlit plume likely" : "")")
                    .font(.caption)
                Text("\(launch.statusName) · heading \(s.heading.label.lowercased())\(s.heading.isGuess ? " (estimated)" : "") · times often slip")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func title(_ s: LaunchSighting, isSelected: Bool) -> String {
        let now = Date()
        if now >= s.launch.net, let d = s.disappears, now <= d.date {
            return "LAUNCHING NOW – LOOK \(s.appears?.position.compass ?? "")!"
        }
        return isSelected ? "SELECTED LAUNCH" : "ROCKET LAUNCH"
    }
}

/// When and where the near-full Moon rises or sets, and when it looks best.
private struct MoonBanner: View {
    @ObservedObject var model: AppModel
    @Binding var collapsed: Bool

    var body: some View {
        if let event = model.skyMoonEvent {
            let isSelected = model.selectedMoonEvent != nil
            SkyCard(title: title(event, isSelected: isSelected), icon: "moon.fill", color: SkyOverlay.moonColor,
                    summary: "\(event.date.shortDayTitle) \(event.date.clock) · \(event.compass)", collapsed: $collapsed) {
                HStack(spacing: 12) {
                    if isSelected {
                        Button("Show next") { model.selectedMoonEvent = nil }
                    }
                    Button("Details") { model.tab = .moon }
                }
                .font(.caption)
            } details: {
                Text("\(event.date.shortDayTitle), \(event.date.clock) in the \(event.compass)")
                    .font(.title3.bold())
                Text("Best \(event.bestStart.clock)–\(event.bestEnd.clock) while it's low · \(event.rating.title)")
                    .font(.subheadline)
                Text(event.skyText)
                    .font(.caption)
                Text("\(Int((event.illumination * 100).rounded()))% full\(event.isSupermoon ? " · Supermoon" : "") · Full Moon \(event.fullMoon.shortDay)")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func title(_ e: MoonHorizonEvent, isSelected: Bool) -> String {
        let now = Date()
        if e.kind == .rise, now >= e.date, now <= e.bestEnd { return "MOON RISING NOW – LOOK \(e.compass)!" }
        if e.kind == .set, now >= e.bestStart, now <= e.date { return "MOON SETTING NOW – LOOK \(e.compass)!" }
        let kind = e.kind == .rise ? "MOONRISE" : "MOONSET"
        return isSelected ? "SELECTED \(kind)" : "FULL MOON · \(kind)"
    }
}

/// When and where to look for meteors: tonight's best hour, the chosen forecast, or "now" when it's dark and a shower is up.
private struct MeteorBanner: View {
    @ObservedObject var model: AppModel
    @Binding var collapsed: Bool

    private enum Mode { case selected, now, tonight }

    private var content: (mode: Mode, forecast: MeteorForecast, shower: ShowerForecast)? {
        if let chosen = model.meteorSkyForecast, let top = chosen.worthLooking.first ?? chosen.showers.first {
            return (.selected, chosen, top)
        }
        if let now = model.meteorNow, !now.darkness.isTooBright, let top = now.worthLooking.first {
            return (.now, now, top)
        }
        if let best = model.meteorBest, let top = best.worthLooking.first {
            return (.tonight, best, top)
        }
        return nil
    }

    var body: some View {
        if let (mode, forecast, shower) = content {
            let tz = mode == .selected ? (model.meteorSkyPlace?.timeZone ?? .current) : .current
            SkyCard(title: title(mode), icon: "sparkles", color: SkyOverlay.meteorColor,
                    summary: summary(mode, forecast, shower, tz), collapsed: $collapsed) {
                HStack(spacing: 12) {
                    if mode == .selected {
                        Button("Show tonight") { model.meteorSkyForecast = nil }
                    }
                    Button("Details") { model.tab = .meteors }
                }
                .font(.caption)
            } details: {
                Text(headline(mode, forecast, shower, tz))
                    .font(.title3.bold())
                Text(whereText(forecast, shower))
                    .font(.subheadline)
                Text("Expect \(forecast.total.meteorCountText) that hour · \(forecast.conditions.sky.title.lowercased()) sky\(moonNote(forecast))")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    /// One line for the folded card: "Geminids 3:45 AM · W".
    private func summary(_ mode: Mode, _ f: MeteorForecast, _ s: ShowerForecast, _ tz: TimeZone) -> String {
        let when = mode == .now ? "now" : f.start.clock(in: tz)
        return "\(s.shower.name) \(when) · \(s.radiantAtStart.compass)"
    }

    private func title(_ mode: Mode) -> String {
        switch mode {
        case .selected: return "SELECTED METEOR FORECAST"
        case .now: return "METEORS NOW – LOOK UP!"
        case .tonight: return "METEORS TONIGHT"
        }
    }

    private func headline(_ mode: Mode, _ f: MeteorForecast, _ s: ShowerForecast, _ tz: TimeZone) -> String {
        switch mode {
        case .selected:
            if let place = model.meteorSkyPlace, !place.isCurrentLocation {
                return "\(s.shower.name), \(f.start.dayAndClock(in: tz)) from \(place.name)"
            }
            return "\(s.shower.name), \(f.start.dayAndClock(in: tz))"
        case .now: return "\(s.shower.name), until \(f.end.clock(in: tz))"
        case .tonight:
            if f.start.timeIntervalSinceNow < 20 * 3600 {
                return "\(s.shower.name), best tonight around \(f.start.clock(in: tz))"
            }
            return "\(s.shower.name), best around \(f.start.dayAndClock(in: tz))"
        }
    }

    private func whereText(_ f: MeteorForecast, _ s: ShowerForecast) -> String {
        let r = s.radiantAtStart
        let face = Astro.compass(f.facingAzimuth(for: s))
        guard r.altitude > 0 else { return "Radiant below the horizon in the \(r.compass) · face \(face), halfway up" }
        return "Radiant in the \(r.compass), \(Int(r.altitude.rounded()))° up · face \(face), about halfway up"
    }

    private func moonNote(_ f: MeteorForecast) -> String {
        f.darkness.moonLoss >= 0.3 ? " · bright Moon" : ""
    }
}

private struct Notice: View {
    let icon: String
    let text: String
    var body: some View {
        Label(text, systemImage: icon)
            .font(.footnote)
            .foregroundStyle(.white)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.orange.opacity(0.8), in: RoundedRectangle(cornerRadius: 12))
    }
}

/// One sky event worth going out for: when to look and which way.
private struct SkyEvent: Identifiable {
    let id: String
    let name: String            // "ROCKET LAUNCH"
    let icon: String?           // SF Symbol
    let image: String?          // or an asset-catalog image
    let color: Color
    let start: Date             // when to start looking
    let end: Date               // when it's over
    let what: String            // "Geminids", "Falcon 9 · Amazon Leo (LF-04)"
    let direction: String       // "WSW"
    let detail: String          // one line on where and how high
    let tab: AppModel.Tab

    func isHappening(at date: Date) -> Bool { start <= date && date <= end }
}

/// The soonest event of the ones the cards below show: rocket launch, full Moon, meteors or an ISS pass.
private struct NextUpCard: View {
    @ObservedObject var model: AppModel
    @Binding var collapsed: Bool

    var body: some View {
        let date = Date()
        let events = upcoming(after: date)
        if let next = events.first {
            let now = next.isHappening(at: date)
            SkyCard(title: now ? "NOW · \(next.name)" : "NEXT UP · \(next.name)", icon: next.icon, image: next.image,
                    color: next.color, summary: summary(next, now: now, at: date), collapsed: $collapsed) {
                Button("Details") { model.tab = next.tab }.font(.caption)
            } details: {
                Text(now ? "Now – look \(next.direction)" : "\(day(next.start, from: date)), \(next.start.clock) · \(countdown(to: next.start, from: date))")
                    .font(.title3.bold())
                Text("\(next.what) · look \(next.direction)")
                    .font(.subheadline)
                Text(next.detail)
                    .font(.caption)
                if events.count > 1 {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("AFTER THAT").font(.caption2.bold()).foregroundStyle(.secondary)
                        ForEach(events.dropFirst()) { e in
                            HStack(spacing: 6) {
                                Circle().fill(e.color).frame(width: 6, height: 6)
                                Text("\(day(e.start, from: date)) \(e.start.clock) · \(e.what) · \(e.direction)")
                                    .lineLimit(1)
                            }
                            .font(.caption)
                        }
                    }
                    .padding(.top, 2)
                }
            }
        } else {
            SkyCard(title: "NEXT UP", color: .cyan, summary: "Working out what's coming up…", collapsed: $collapsed) {
                EmptyView()
            } details: {
                Text("Working out the next launch, full Moon, meteor shower and ISS pass…").font(.subheadline)
            }
        }
    }

    private func summary(_ e: SkyEvent, now: Bool, at date: Date) -> String {
        if now { return "\(e.what) · look \(e.direction)" }
        return "\(countdown(to: e.start, from: date)) · \(day(e.start, from: date)) \(e.start.clock) · \(e.direction)"
    }

    /// "Tonight" for the coming night (this evening through early tomorrow morning), otherwise "Tomorrow" or "Sat, Dec 19".
    private func day(_ target: Date, from date: Date) -> String {
        let cal = Calendar.current
        let hour = cal.component(.hour, from: target)
        if cal.isDate(target, inSameDayAs: date), hour >= 18 { return "Tonight" }
        if cal.isDateInTomorrow(target), hour < 6, cal.component(.hour, from: date) >= 12 { return "Tonight" }
        return target.shortDayTitle
    }

    /// "in 45 min", "in 3 hr 10 min", "in 4 days".
    private func countdown(to target: Date, from date: Date) -> String {
        let minutes = Int((target.timeIntervalSince(date) / 60).rounded())
        if minutes < 1 { return "starting now" }
        if minutes < 60 { return "in \(minutes) min" }
        if minutes < 24 * 60 {
            let h = minutes / 60, m = minutes % 60
            return m == 0 || h >= 6 ? "in \(h) hr" : "in \(h) hr \(m) min"
        }
        let days = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: date),
                                                   to: Calendar.current.startOfDay(for: target)).day ?? 0
        return days == 1 ? "tomorrow" : "in \(days) days"
    }

    /// Events not over yet, soonest first (one happening now comes first).
    private func upcoming(after date: Date) -> [SkyEvent] {
        var events: [SkyEvent] = []

        if let s = LaunchSightingModel.featured(model.launchSightings, after: date),
           let appears = s.appears, let peak = s.peak {
            events.append(SkyEvent(
                id: "launch", name: "ROCKET LAUNCH", icon: nil, image: "rocket", color: SkyOverlay.launchColor,
                start: appears.date, end: s.disappears?.date ?? appears.date.addingTimeInterval(300),
                what: "\(s.launch.rocket) · \(s.launch.mission)", direction: appears.position.compass,
                detail: "Lifts off \(s.launch.net.clock) from \(s.launch.siteName) · climbs to \(Int(peak.position.altitude.rounded()))° in the \(peak.position.compass)",
                tab: .launches))
        }

        if let e = MoonForecaster.featured(model.moonEvents, after: date) {
            let rise = e.kind == .rise
            events.append(SkyEvent(
                id: "moon", name: "FULL MOON", icon: "moon.fill", image: nil, color: SkyOverlay.moonColor,
                start: rise ? e.date : e.bestStart, end: rise ? e.bestEnd : e.date,
                what: rise ? "Moonrise" : "Moonset", direction: e.compass,
                detail: "Best \(e.bestStart.clock)–\(e.bestEnd.clock) while it's low · \(e.rating.title)",
                tab: .moon))
        }

        let meteors: (MeteorForecast, ShowerForecast)? = {
            if let n = model.meteorNow, !n.darkness.isTooBright, let top = n.worthLooking.first { return (n, top) }
            if let b = model.meteorBest, let top = b.worthLooking.first { return (b, top) }
            return nil
        }()
        if let (f, top) = meteors {
            let r = top.radiantAtStart
            events.append(SkyEvent(
                id: "meteors", name: "METEORS", icon: "sparkles", image: nil, color: SkyOverlay.meteorColor,
                start: f.start, end: f.end, what: top.shower.name, direction: r.compass,
                detail: "Expect \(f.total.meteorCountText) that hour · radiant \(Int(max(r.altitude, 0).rounded()))° up in the \(r.compass)",
                tab: .meteors))
        }

        let pass = model.currentPass.flatMap { $0.isVisible ? $0 : nil } ?? model.nextVisiblePass
        if let pass {
            events.append(SkyEvent(
                id: "iss", name: "INTERNATIONAL SPACE STATION", icon: nil, image: "satellite", color: .yellow,
                start: pass.displayStart.date, end: pass.displayEnd.date,
                what: "ISS pass", direction: pass.displayStart.compass,
                detail: "Appears \(pass.displayStart.compass), climbs to \(Int(pass.displayPeak.rounded()))°, disappears \(pass.displayEnd.compass) · lasts \(pass.displayEnd.date.timeIntervalSince(pass.displayStart.date).minutesText)",
                tab: .passes))
        }

        return events.filter { $0.end > date }.sorted { $0.start < $1.start }
    }
}

/// When and where to look for the pass drawn in the sky.
private struct PassBanner: View {
    let pass: ISSPass?
    let now: ISSNow?
    let isSelected: Bool
    @Binding var collapsed: Bool
    let clearSelection: () -> Void

    var body: some View {
        if let pass {
            let inProgress = pass.rise.date <= Date()
            SkyCard(title: title(pass, inProgress: inProgress), color: .yellow,
                    summary: "\(pass.displayStart.date.dayTitle) \(pass.displayStart.date.clock) · \(pass.displayStart.compass)",
                    collapsed: $collapsed) {
                if isSelected {
                    Button("Show next", action: clearSelection).font(.caption)
                }
            } details: {
                Text("\(pass.displayStart.date.dayTitle), \(pass.displayStart.date.clock)")
                    .font(.title2.bold())
                Text("Appears \(pass.displayStart.compass), climbs to \(Int(pass.displayPeak.rounded()))°, disappears \(pass.displayEnd.compass)")
                    .font(.subheadline)
                if !pass.isVisible, let reason = pass.invisibilityReason {
                    Text("Not visible: \(reason.lowercased())").font(.caption).foregroundStyle(.secondary)
                } else if !inProgress {
                    Text("Starts \(pass.displayStart.date, style: .relative) from now · lasts \(pass.displayEnd.date.timeIntervalSince(pass.displayStart.date).minutesText)")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        } else {
            SkyCard(title: "ISS PASSES", color: .yellow, summary: "Calculating…", collapsed: $collapsed) {
                EmptyView()
            } details: {
                Text("Calculating passes…").font(.headline)
            }
        }
    }

    private func title(_ pass: ISSPass, inProgress: Bool) -> String {
        if inProgress { return pass.isVisible ? "HAPPENING NOW – LOOK UP!" : "PASSING OVERHEAD NOW" }
        if isSelected { return "SELECTED PASS" }
        return pass.isVisible ? "INTERNATIONAL SPACE STATION" : "NEXT PASS"
    }
}
