import SwiftUI

/// "Which meteor showers can I see from here at this time, where are their radiants, and how many will I see?"
struct MeteorsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var searched: SkyPlace?
    @State private var query = ""
    @State private var searchMessage: String?
    @State private var start = Date()
    @State private var sky: SkyQuality = .suburban
    @State private var clouds = 0.0
    @State private var forecast: MeteorForecast?

    private var place: SkyPlace? {
        if let searched { return searched }
        guard let loc = model.location.location else { return nil }
        return SkyPlace(name: model.location.placeName ?? "Your location",
                        latitude: loc.coordinate.latitude, longitude: loc.coordinate.longitude,
                        timeZone: .current, isCurrentLocation: true)
    }

    private struct Inputs: Hashable {
        var place: SkyPlace?
        var minute: Int
        var sky: SkyQuality
        var clouds: Double
    }

    private var inputs: Inputs {
        Inputs(place: place, minute: Int(start.timeIntervalSince1970 / 60), sky: sky, clouds: clouds)
    }

    var body: some View {
        NavigationStack {
            List {
                whereAndWhen
                if let forecast, let place {
                    MeteorAnswer(forecast: forecast, place: place)
                    MeteorShowerSections(forecast: forecast, place: place)
                    Section {
                        MeteorSkyChart(forecast: forecast)
                            .frame(maxWidth: .infinity)
                            .aspectRatio(1, contentMode: .fit)
                            .padding(.vertical, 8)
                        Button {
                            model.meteorSkyForecast = forecast
                            model.meteorSkyPlace = place
                            model.tab = .sky
                        } label: {
                            Label("Show in sky", systemImage: "camera.viewfinder")
                        }
                    } header: {
                        Text("Radiants over the hour")
                    } footer: {
                        Text("Looking straight up: the center is overhead, the edge is the horizon. Each track shows a radiant moving across the hour; the dot is where it starts.")
                    }
                    MeteorTips(forecast: forecast, place: place)
                } else if place == nil {
                    Section {
                        Label("Finding your location… or search for a place above.", systemImage: "location")
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Section { ProgressView("Working out the sky…") }
                }
            }
            .navigationTitle("Meteor showers")
            .task(id: inputs) { await recompute() }
        }
    }

    // MARK: Inputs

    private var whereAndWhen: some View {
        Section {
            HStack {
                Image(systemName: place?.isCurrentLocation == false ? "mappin.and.ellipse" : "location.fill")
                    .foregroundStyle(.tint)
                Text(place?.name ?? "Locating…")
                Spacer()
                if searched != nil {
                    Button("Use my location") { searched = nil; query = "" }
                        .font(.footnote)
                }
            }
            TextField("Search a place, e.g. Centreville, VA", text: $query)
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .onSubmit { Task { await search() } }
            if let searchMessage {
                Text(searchMessage).font(.footnote).foregroundStyle(.secondary)
            }
            HStack {
                DatePicker("Start", selection: $start)
                    .environment(\.timeZone, place?.timeZone ?? .current)
                Button("Now") { start = Date() }
                    .buttonStyle(.bordered)
                    .font(.footnote)
            }
            Picker("Sky", selection: $sky) {
                ForEach(SkyQuality.allCases) { q in
                    Text("\(q.title) (mag \(q.limitingMagnitude, specifier: "%.1f"))").tag(q)
                }
            }
            VStack(alignment: .leading) {
                Text("Cloud cover: \(Int((clouds * 100).rounded()))%")
                Slider(value: $clouds, in: 0...1, step: 0.05)
            }
        } header: {
            Text("Where and when")
        } footer: {
            if let tz = place?.timeZone, tz.identifier != TimeZone.current.identifier {
                Text("Times are local to \(place?.name ?? "the place") (\(tz.abbreviation() ?? tz.identifier)).")
            }
        }
    }

    private func search() async {
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        searchMessage = "Searching…"
        do {
            if let found = try await LocationService.search(text) {
                searched = found
                searchMessage = nil
            } else {
                searchMessage = "Couldn't find “\(text)”."
            }
        } catch {
            searchMessage = "Couldn't find “\(text)”. Check the spelling and your internet connection."
        }
    }

    private func recompute() async {
        guard let place else { forecast = nil; return }
        let observer = place.observer, date = start
        let conditions = MeteorConditions(sky: sky, cloudFraction: clouds)
        let result = await Task.detached(priority: .userInitiated) {
            MeteorForecaster(observer: observer).forecast(start: date, conditions: conditions)
        }.value
        if !Task.isCancelled { forecast = result }
    }
}

// MARK: - Answer

private struct MeteorAnswer: View {
    let forecast: MeteorForecast
    let place: SkyPlace

    private var tz: TimeZone { place.timeZone }

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                Text("\(forecast.start.dayAndClock(in: tz)) – \(forecast.end.clock(in: tz))")
                    .font(.caption.bold())
                    .foregroundStyle(.pink)
                headline
                ForEach(forecast.worthLooking) { s in
                    Text(s.summary(from: forecast.start, timeZone: tz))
                        .font(.subheadline)
                }
                if forecast.worthLooking.isEmpty && !forecast.darkness.isTooBright {
                    Text("No shower is worth watching for in this hour. You may still catch a few random meteors.")
                        .font(.subheadline)
                }
                if !forecast.darkness.isTooBright {
                    Text("Plus random (sporadic) meteors: \(forecast.sporadic.meteorCountText)")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Text(conditionsText)
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
        } header: {
            Text("Answer")
        }
    }

    @ViewBuilder private var headline: some View {
        if forecast.darkness.isTooBright {
            VStack(alignment: .leading, spacing: 4) {
                Text("Too bright for meteors").font(.title2.bold())
                if let dark = forecast.darkFrom {
                    Text("The sky is dark enough from \(dark.clock(in: tz)).").font(.subheadline)
                }
            }
        } else {
            Text("Expect \(forecast.total.meteorCountText) meteor\(forecast.total < 1.5 ? "" : "s") in the next hour")
                .font(.title2.bold())
        }
    }

    private var conditionsText: String {
        let d = forecast.darkness
        var parts = [d.isTooBright
                     ? "\(forecast.conditions.sky.title) sky"
                     : "\(forecast.conditions.sky.title) sky: faintest star mag \(String(format: "%.1f", d.limitingMagnitude))"]
        let illum = Int((d.moon.illumination * 100).rounded())
        let moon = d.moon.phaseName.hasSuffix("Moon") ? d.moon.phaseName : "\(d.moon.phaseName) Moon"
        if d.moon.position.altitude > 0 {
            parts.append("\(moon) (\(illum)%) up, \(Int(d.moon.position.altitude.rounded()))° in the \(d.moon.position.compass)"
                         + (d.isTooBright ? "" : ", costs \(String(format: "%.1f", d.moonLoss)) mag"))
        } else {
            parts.append("\(moon) (\(illum)%) below the horizon")
        }
        if d.twilightLoss > 0.05 && !d.isTooBright { parts.append("twilight costs \(String(format: "%.1f", d.twilightLoss)) mag") }
        if forecast.conditions.cloudFraction > 0 { parts.append("\(Int((forecast.conditions.cloudFraction * 100).rounded()))% cloud") }
        return parts.joined(separator: " · ")
    }
}

// MARK: - Per-shower list

private struct MeteorShowerSections: View {
    let forecast: MeteorForecast
    let place: SkyPlace
    @State private var showUnlikely = false

    var body: some View {
        if !forecast.worthLooking.isEmpty {
            Section("Worth looking for") {
                ForEach(forecast.worthLooking) { ShowerRow(item: forecast, shower: $0, place: place) }
            }
        }
        if !forecast.unlikely.isEmpty {
            Section {
                DisclosureGroup(isExpanded: $showUnlikely) {
                    ForEach(forecast.unlikely) { ShowerRow(item: forecast, shower: $0, place: place) }
                } label: {
                    Text("Active but unlikely (\(forecast.unlikely.count))")
                }
            }
        }
        if forecast.showers.isEmpty {
            Section { Text("No meteor showers are active at this time.").foregroundStyle(.secondary) }
        }
    }
}

private struct ShowerRow: View {
    let item: MeteorForecast
    let shower: ShowerForecast
    let place: SkyPlace
    @State private var reminder: Date?
    @State private var reminderMessage: String?

    private var tz: TimeZone { place.timeZone }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(shower.shower.name).font(.headline)
                Text(shower.shower.code).font(.caption.monospaced()).foregroundStyle(.secondary)
                Spacer()
                Text(shower.expected.meteorCountText).font(.subheadline.bold()).foregroundStyle(.pink)
            }
            Text(radiantLine).font(.subheadline)
            Text(detailLine).font(.caption).foregroundStyle(.secondary)
            if !shower.reasons.isEmpty {
                Text(shower.reasons.joined(separator: " · ")).font(.caption).foregroundStyle(.orange)
            }
            if canRemind {
                Button {
                    Task { await toggleReminder() }
                } label: {
                    Label(reminder != nil ? "Cancel peak-night reminder" : "Remind me on peak night",
                          systemImage: reminder != nil ? "bell.slash" : "bell")
                        .font(.footnote)
                }
                .buttonStyle(.borderless)
                if let reminderMessage {
                    Text(reminderMessage).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 2)
        .task {
            if await NotificationService.isScheduled(shower.shower, peak: shower.peak) {
                reminder = NotificationService.peakEvening(shower.peak, timeZone: tz)
            }
        }
    }

    private var radiantLine: String {
        let a = shower.radiantAtStart, b = shower.radiantAtEnd
        if shower.maxRadiantAltitude <= 0 {
            if let rises = shower.radiantRises { return "Radiant below the horizon; rises \(rises.clock(in: tz)) in the \(Astro.compass(shower.shower.radiant(at: rises, observer: item.observer).azimuth))" }
            return "Radiant below the horizon all hour"
        }
        return "Radiant \(a.compass) (\(Int(a.azimuth.rounded()))°), \(Int(a.altitude.rounded()))° → \(Int(b.altitude.rounded()))° up over the hour"
    }

    private var detailLine: String {
        var parts: [String] = []
        if let zhr = shower.shower.zhr {
            parts.append("ZHR now \(Int(shower.zhrAtStart.rounded())) (max \(Int(zhr)))")
        } else {
            parts.append("ZHR variable")
        }
        parts.append(shower.peakText(from: item.start, timeZone: tz))
        parts.append("\(Int(shower.shower.speed)) km/s")
        parts.append("active \(shower.shower.activeFrom)–\(shower.shower.activeTo)")
        return parts.joined(separator: " · ")
    }

    private var canRemind: Bool {
        guard let zhr = shower.shower.zhr, zhr >= 10 else { return false }
        return NotificationService.peakEvening(shower.peak, timeZone: tz) > Date() || reminder != nil
    }

    private func toggleReminder() async {
        if reminder != nil {
            NotificationService.cancel(shower.shower, peak: shower.peak)
            reminder = nil
            reminderMessage = nil
        } else if let fire = await NotificationService.schedulePeak(shower.shower, peak: shower.peak, timeZone: tz) {
            reminder = fire
            reminderMessage = "You'll get a reminder \(fire.dayAndClock(in: tz))."
        } else {
            reminderMessage = "Couldn't set a reminder. Check that notifications are allowed for this app in Settings."
        }
    }
}

// MARK: - Tips

private struct MeteorTips: View {
    let forecast: MeteorForecast
    let place: SkyPlace

    private var tz: TimeZone { place.timeZone }

    var body: some View {
        Section("Tips") {
            if let facing = facingTip { Label(facing, systemImage: "location.north.line") }
            if let best = forecast.bestTime {
                Label("Best rates tonight around \(best.date.clock(in: tz)): about \(Int(best.perHour.rounded())) an hour from all sources.",
                      systemImage: "clock")
            }
            Label(moonTip, systemImage: "moon")
            Label("Give your eyes 20 minutes in the dark, and keep the screen dim.", systemImage: "eye")
        }
    }

    private var facingTip: String? {
        guard let top = forecast.worthLooking.first else { return nil }
        let mid = top.radiantPath[top.radiantPath.count / 2].position
        var candidates = [Astro.normalized(mid.azimuth - 45), Astro.normalized(mid.azimuth + 45)]
        let moon = forecast.darkness.moon.position
        if moon.altitude > 0 {
            candidates.sort { abs(Astro.angleDifference($0, moon.azimuth)) > abs(Astro.angleDifference($1, moon.azimuth)) }
        }
        let away = moon.altitude > 0 ? ", away from the Moon" : ""
        let look = mid.altitude > 70 ? "look high, near overhead" : "look about halfway up (45–60°)"
        return "Face \(Astro.compass(candidates[0])) and \(look), about 45° from the \(top.shower.name) radiant\(away). Meteors can appear anywhere; trace their trails back to tell which shower they belong to."
    }

    private var moonTip: String {
        let moon = forecast.darkness.moon
        var text = "Moon: \(moon.phaseName.replacingOccurrences(of: " Moon", with: "").lowercased()), \(Int((moon.illumination * 100).rounded()))% lit"
        if moon.position.altitude > 0 {
            text += ", up now"
            if let set = forecast.moonSet { text += ", sets \(set.clock(in: tz))" }
        } else {
            if let set = forecast.moonLastSet { text += ", set \(set.clock(in: tz))" }
            if let rise = forecast.moonRise { text += ", rises \(rise.dayAndClock(in: tz))" }
        }
        return text + "."
    }
}

// MARK: - Chart

/// Polar chart of the radiants (like the pass sky chart): center overhead, edge on the horizon, north up.
struct MeteorSkyChart: View {
    let forecast: MeteorForecast

    var body: some View {
        Canvas { ctx, size in
            let r = min(size.width, size.height) / 2 - 18
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            func point(_ h: Horizontal) -> CGPoint {
                let d = r * (90 - max(0, h.altitude)) / 90
                return CGPoint(x: c.x + d * sin(h.azimuth * Astro.deg), y: c.y - d * cos(h.azimuth * Astro.deg))
            }

            ctx.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)),
                     with: .color(Color(red: 0.05, green: 0.07, blue: 0.2)))
            for el in [30.0, 60.0] {
                let d = r * (90 - el) / 90
                ctx.stroke(Path(ellipseIn: CGRect(x: c.x - d, y: c.y - d, width: 2 * d, height: 2 * d)),
                           with: .color(.white.opacity(0.2)), lineWidth: 1)
            }
            for (label, az) in [("N", 0.0), ("E", 90.0), ("S", 180.0), ("W", 270.0)] {
                let p = CGPoint(x: c.x + (r + 10) * sin(az * Astro.deg), y: c.y - (r + 10) * cos(az * Astro.deg))
                ctx.draw(Text(label).font(.caption.bold()).foregroundColor(label == "N" ? .red : .primary), at: p)
            }

            let moon = forecast.darkness.moon
            if moon.position.altitude > 0 {
                let p = point(moon.position)
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - 8, y: p.y - 8, width: 16, height: 16)),
                         with: .color(.white.opacity(0.4 + 0.6 * moon.illumination)))
            }

            let pink = Color(red: 1, green: 0.55, blue: 0.85)
            for s in forecast.showers.reversed() where s.maxRadiantAltitude > 0 && !s.shower.isVariable {
                let color = s.isWorthLooking ? pink : Color.white.opacity(0.45)
                let up = s.radiantPath.filter { $0.position.altitude > 0 }
                var track = Path()
                for (i, sample) in up.enumerated() {
                    i == 0 ? track.move(to: point(sample.position)) : track.addLine(to: point(sample.position))
                }
                ctx.stroke(track, with: .color(color), style: StrokeStyle(lineWidth: s.isWorthLooking ? 3 : 1.5, lineCap: .round))
                if let first = up.first {
                    let p = point(first.position)
                    ctx.fill(Path(ellipseIn: CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8)), with: .color(color))
                    ctx.draw(Text(s.shower.code).font(.caption2.bold()).foregroundColor(color),
                             at: CGPoint(x: p.x, y: p.y + 10), anchor: .top)
                }
            }
        }
    }
}
