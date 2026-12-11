import UserNotifications

/// Schedules a local reminder shortly before a visible pass.
enum NotificationService {
    static let leadTime: TimeInterval = 10 * 60

    static func identifier(for pass: ISSPass) -> String {
        "iss-pass-\(Int(pass.rise.date.timeIntervalSince1970))"
    }

    static func isScheduled(_ pass: ISSPass) async -> Bool {
        let pending = await UNUserNotificationCenter.current().pendingNotificationRequests()
        return pending.contains { $0.identifier == identifier(for: pass) }
    }

    /// Returns false if the user declined notifications or the pass is too soon.
    static func schedule(_ pass: ISSPass) async -> Bool {
        guard let start = pass.visibleStart else { return false }
        let center = UNUserNotificationCenter.current()
        guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return false }

        let fireDate = start.date.addingTimeInterval(-leadTime)
        let interval = fireDate.timeIntervalSinceNow
        guard interval > 1 else { return false }

        let content = UNMutableNotificationContent()
        content.title = "ISS visible in 10 minutes"
        let time = start.date.formatted(date: .omitted, time: .shortened)
        let peak = Int((pass.maxVisibleElevation ?? pass.culmination.elevation).rounded())
        content.body = "Look \(start.compass) at \(time). It climbs to \(peak)° and disappears to the \(pass.visibleEnd?.compass ?? pass.setting.compass)."
        content.sound = .default

        let request = UNNotificationRequest(
            identifier: identifier(for: pass), content: content,
            trigger: UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false))
        do { try await center.add(request); return true } catch { return false }
    }

    static func cancel(_ pass: ISSPass) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [identifier(for: pass)])
    }
}

// MARK: - Meteor shower peaks

extension NotificationService {
    static func identifier(for shower: MeteorShower, peak: Date) -> String {
        "meteor-\(shower.code)-\(Int(peak.timeIntervalSince1970 / 86_400))"
    }

    /// 8 PM local time on the evening nearest the peak.
    static func peakEvening(_ peak: Date, timeZone: TimeZone) -> Date {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let day = cal.startOfDay(for: peak)
        let candidates = [-1, 0, 1].compactMap { offset -> Date? in
            cal.date(byAdding: .day, value: offset, to: day).flatMap { cal.date(bySettingHour: 20, minute: 0, second: 0, of: $0) }
        }
        return candidates.min { abs($0.timeIntervalSince(peak)) < abs($1.timeIntervalSince(peak)) } ?? peak
    }

    static func isScheduled(_ shower: MeteorShower, peak: Date) async -> Bool {
        let pending = await UNUserNotificationCenter.current().pendingNotificationRequests()
        return pending.contains { $0.identifier == identifier(for: shower, peak: peak) }
    }

    /// Returns the time the reminder will go off, or nil if notifications are off or the evening has passed.
    static func schedulePeak(_ shower: MeteorShower, peak: Date, timeZone: TimeZone) async -> Date? {
        let center = UNUserNotificationCenter.current()
        guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return nil }
        let fire = peakEvening(peak, timeZone: timeZone)
        let interval = fire.timeIntervalSinceNow
        guard interval > 1 else { return nil }

        let content = UNMutableNotificationContent()
        content.title = "\(shower.name) peak tonight"
        if let zhr = shower.zhr {
            content.body = "Up to \(Int(zhr)) meteors an hour under a dark sky. Open ISS Sky to see where the radiant is and how many you can expect."
        } else {
            content.body = "Open ISS Sky to see where the radiant is tonight."
        }
        content.sound = .default
        let request = UNNotificationRequest(identifier: identifier(for: shower, peak: peak), content: content,
                                            trigger: UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false))
        do { try await center.add(request); return fire } catch { return nil }
    }

    static func cancel(_ shower: MeteorShower, peak: Date) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [identifier(for: shower, peak: peak)])
    }
}

// MARK: - Full Moon rises and sets

extension NotificationService {
    static let moonLeadTime: TimeInterval = 20 * 60

    static func identifier(for event: MoonHorizonEvent) -> String { "moon-\(event.id)" }

    static func isScheduled(_ event: MoonHorizonEvent) async -> Bool {
        let pending = await UNUserNotificationCenter.current().pendingNotificationRequests()
        return pending.contains { $0.identifier == identifier(for: event) }
    }

    /// 20 minutes before a moonrise, or before the best view of a moonset starts.
    /// Returns when it will go off, or nil if notifications are off or it's too late.
    static func schedule(_ event: MoonHorizonEvent) async -> Date? {
        let center = UNUserNotificationCenter.current()
        guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return nil }
        let anchor = event.kind == .rise ? event.date : event.bestStart
        let fire = anchor.addingTimeInterval(-moonLeadTime)
        let interval = fire.timeIntervalSinceNow
        guard interval > 1 else { return nil }

        let content = UNMutableNotificationContent()
        switch event.kind {
        case .rise:
            content.title = "Full Moon rises in 20 minutes"
            content.body = "Look \(event.compass), low on the horizon, at \(event.date.clock). Best \(event.bestStart.clock)–\(event.bestEnd.clock): \(event.lookText)."
        case .set:
            content.title = "Full Moon sets soon"
            content.body = "Look \(event.compass), low in the sky, from \(event.bestStart.clock) until it sets at \(event.date.clock): \(event.lookText)."
        }
        content.sound = .default
        let request = UNNotificationRequest(identifier: identifier(for: event), content: content,
                                            trigger: UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false))
        do { try await center.add(request); return fire } catch { return nil }
    }

    static func cancel(_ event: MoonHorizonEvent) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [identifier(for: event)])
    }
}

// MARK: - Rocket launches

extension NotificationService {
    static let launchLeadTime: TimeInterval = 15 * 60

    /// One reminder per launch, so it can be moved when the launch slips.
    static func identifier(for launch: Launch) -> String { "launch-\(launch.id)" }

    static func isScheduled(_ launch: Launch) async -> Bool {
        let pending = await UNUserNotificationCenter.current().pendingNotificationRequests()
        return pending.contains { $0.identifier == identifier(for: launch) }
    }

    /// 15 minutes before liftoff. Returns when it will go off, or nil if notifications are off or it's too late.
    static func schedule(_ sighting: LaunchSighting, requestPermission: Bool = true) async -> Date? {
        let center = UNUserNotificationCenter.current()
        if requestPermission {
            guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return nil }
        }
        let launch = sighting.launch
        let fire = launch.net.addingTimeInterval(-launchLeadTime)
        let interval = fire.timeIntervalSinceNow
        guard interval > 1, launch.hasLaunchTime else { return nil }

        let content = UNMutableNotificationContent()
        content.title = "\(launch.rocket) launch in 15 minutes"
        var body = "\(launch.mission) from \(launch.siteName) at \(launch.net.clock)."
        if let appears = sighting.appears, let peak = sighting.peak {
            body += " Look \(appears.position.compass), low on the horizon, from about \(appears.date.clock); it climbs to \(Int(peak.position.altitude.rounded()))° in the \(peak.position.compass)."
        }
        body += " Launch times often slip – check the status."
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(identifier: identifier(for: launch), content: content,
                                            trigger: UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false))
        do { try await center.add(request); return fire } catch { return nil }
    }

    static func cancel(_ launch: Launch) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [identifier(for: launch)])
    }

    /// Moves existing launch reminders when a launch time changes (scrubs and slips are common).
    static func refreshLaunchReminders(_ sightings: [LaunchSighting]) async {
        for sighting in sightings where await isScheduled(sighting.launch) {
            if await schedule(sighting, requestPermission: false) == nil { cancel(sighting.launch) }
        }
    }
}
