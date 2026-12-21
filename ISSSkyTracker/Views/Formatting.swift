import Foundation

extension SkySample {
    /// Bright enough to see with the naked eye: sunlit ISS, dark sky, at least 10° up.
    var isNakedEyeVisible: Bool {
        sunlit && sunElevation < PassPredictor.sunLimit && elevation >= PassPredictor.minVisibleElevation
    }
}

extension ISSPass {
    /// When to start looking: the start of visibility, or the rise for passes that can't be seen.
    var displayStart: SkySample { visibleStart ?? rise }
    var displayEnd: SkySample { visibleEnd ?? setting }
    var displayPeak: Double { maxVisibleElevation ?? culmination.elevation }

    var summary: String {
        "\(displayStart.compass) → \(Int(displayPeak.rounded()))° → \(displayEnd.compass)"
    }
}

extension Date {
    var clock: String { formatted(date: .omitted, time: .shortened) }
    var clockWithSeconds: String { formatted(.dateTime.hour().minute().second()) }
    var dayTitle: String {
        if Calendar.current.isDateInToday(self) { return "Today" }
        if Calendar.current.isDateInTomorrow(self) { return "Tomorrow" }
        return formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
    }
    var shortDay: String { formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()) }
    /// "Today", "Tomorrow" or "Tue, Dec 22".
    var shortDayTitle: String {
        if Calendar.current.isDateInToday(self) || Calendar.current.isDateInTomorrow(self) { return dayTitle }
        return shortDay
    }
}

extension Date {
    /// "Tonight" for the coming night (this evening through early tomorrow morning), otherwise "Tomorrow" or "Sat, Dec 19".
    func nightTitle(from date: Date = Date()) -> String {
        let cal = Calendar.current
        let hour = cal.component(.hour, from: self)
        if cal.isDate(self, inSameDayAs: date), hour >= 18 { return "Tonight" }
        if let next = cal.date(byAdding: .day, value: 1, to: date), cal.isDate(self, inSameDayAs: next),
           hour < 6, cal.component(.hour, from: date) >= 12 { return "Tonight" }
        return shortDayTitle
    }
}

extension TimeInterval {
    var minutesText: String {
        let m = Int((self / 60).rounded())
        return m < 1 ? "< 1 min" : "\(m) min"
    }
}

extension Date {
    func clock(in tz: TimeZone) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.timeZone = tz
        return formatted(style)
    }

    func dayAndClock(in tz: TimeZone) -> String {
        var style = Date.FormatStyle().weekday(.abbreviated).month(.abbreviated).day().hour().minute()
        style.timeZone = tz
        return formatted(style)
    }
}

extension ShowerForecast {
    /// "peaked 14 h ago", "peaks in 3 h", "at its peak now", "peak Dec 22".
    func peakText(from start: Date, timeZone tz: TimeZone) -> String {
        let hours = peak.timeIntervalSince(start) / 3600
        if abs(hours) < 1 { return "at its peak now" }
        if abs(hours) < 36 {
            let h = Int(abs(hours).rounded())
            return hours > 0 ? "peaks in \(h) h" : "peaked \(h) h ago"
        }
        var style = Date.FormatStyle().month(.abbreviated).day()
        style.timeZone = tz
        return "peak \(peak.formatted(style))"
    }

    var radiantText: String {
        let a = radiantAtStart
        if maxRadiantAltitude <= 0 { return "radiant below the horizon" }
        if a.altitude <= 0 { return "radiant rising in the \(radiantAtEnd.compass)" }
        return "radiant in the \(a.compass), \(Int(a.altitude.rounded()))° up and \(isRising ? "rising" : "sinking")"
    }

    /// The one-line answer: "Geminids · peaked 14 h ago · radiant in the E, 52° up and rising · expect about 6–13 in the next hour".
    func summary(from start: Date, timeZone tz: TimeZone) -> String {
        "\(shower.name) · \(peakText(from: start, timeZone: tz)) · \(radiantText) · expect \(expected.meteorCountText) in the next hour"
    }
}

extension MeteorForecast {
    /// Which way to face: about 45° to one side of the radiant (mid-hour), on the side away from the Moon if it's up.
    func facingAzimuth(for shower: ShowerForecast) -> Double {
        let mid = shower.radiantPath[shower.radiantPath.count / 2].position
        var candidates = [Astro.normalized(mid.azimuth - 45), Astro.normalized(mid.azimuth + 45)]
        let moon = darkness.moon.position
        if moon.altitude > 0 {
            candidates.sort { abs(Astro.angleDifference($0, moon.azimuth)) > abs(Astro.angleDifference($1, moon.azimuth)) }
        }
        return candidates[0]
    }
}
