import SwiftUI

/// Upcoming launches from Cape Canaveral, Kennedy and Wallops, and whether you can see each one from here.
struct LaunchesView: View {
    @EnvironmentObject private var model: AppModel
    @AppStorage("launches.visibleOnly") private var visibleOnly = true
    @State private var reminders: Set<String> = []
    @State private var message: String?

    private var shown: [LaunchSighting] {
        visibleOnly ? model.launchSightings.filter { $0.verdict == .visible } : model.launchSightings
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Toggle("Only launches you can see", isOn: $visibleOnly)
                } footer: {
                    Text("At night a rocket's engine is a bright moving star, and its exhaust can glow like a jellyfish when it's lit by the Sun high up after sunset or before sunrise.")
                }
                if let message {
                    Section { Label(message, systemImage: "bell.slash").foregroundStyle(.orange) }
                }
                if let error = model.launchError {
                    Section { Label(error, systemImage: "wifi.exclamationmark").foregroundStyle(.orange) }
                }

                ForEach(shown) { sighting in
                    Section {
                        LaunchRow(sighting: sighting,
                                  isShown: model.skyLaunch?.id == sighting.id,
                                  isReminded: reminders.contains(sighting.id),
                                  choices: LaunchTrajectory.choices(for: sighting.launch),
                                  estimate: LaunchTrajectory.estimate(for: sighting.launch),
                                  show: { show(sighting) },
                                  remind: { await toggleReminder(sighting) },
                                  setHeading: { model.setHeading($0, for: sighting.launch) })
                    }
                }

                if shown.isEmpty {
                    Section {
                        if model.location.location == nil {
                            Label("Finding your location…", systemImage: "location").foregroundStyle(.secondary)
                        } else if model.launchSightings.isEmpty {
                            HStack { ProgressView(); Text("Loading the launch schedule…").padding(.leading, 8) }
                        } else {
                            Text("No launches you can see from here in the schedule right now. Turn off the filter to see them all.")
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Section {
                    Label("Flight paths are estimated from each mission's target orbit and a typical Falcon 9 climb – real paths vary, and smaller rockets climb differently. If a provider publishes the direction, pick it with Heading.",
                          systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                    Label("Launches slip and scrub often. The schedule refreshes hourly, and every 10 minutes close to launch; reminders move with it.",
                          systemImage: "clock.arrow.circlepath")
                    if let fetched = model.launchesFetchedAt {
                        Label("Schedule from The Space Devs (Launch Library 2), updated \(fetched.formatted(.relative(presentation: .named))).",
                              systemImage: "list.bullet.rectangle")
                    }
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
            .navigationTitle("Rocket launches")
            .refreshable { await model.refresh() }
            .task(id: model.launchSightings.map(\.id)) { await loadReminders() }
        }
    }

    private func show(_ sighting: LaunchSighting) {
        model.selectedLaunchID = sighting.id
        model.tab = .sky
    }

    private func loadReminders() async {
        var set: Set<String> = []
        for s in model.launchSightings where await NotificationService.isScheduled(s.launch) { set.insert(s.id) }
        reminders = set
    }

    private func toggleReminder(_ sighting: LaunchSighting) async {
        if reminders.contains(sighting.id) {
            NotificationService.cancel(sighting.launch)
            reminders.remove(sighting.id)
            return
        }
        if await NotificationService.schedule(sighting) != nil {
            reminders.insert(sighting.id)
            message = nil
        } else {
            message = "Couldn't set a reminder: notifications are off for ISS Sky, the launch time isn't set yet, or it's too soon."
        }
    }
}

private struct LaunchRow: View {
    let sighting: LaunchSighting
    let isShown: Bool
    let isReminded: Bool
    let choices: [LaunchHeading]
    let estimate: LaunchHeading
    let show: () -> Void
    let remind: () async -> Void
    let setHeading: (LaunchHeading?) -> Void

    private var launch: Launch { sighting.launch }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(launch.rocket) · \(launch.mission)")
                    .font(.headline)
                Spacer(minLength: 8)
                Text(launch.status)
                    .font(.caption.bold())
                    .padding(.horizontal, 8).padding(.vertical, 2)
                    .background(statusColor.opacity(0.2), in: Capsule())
                    .foregroundStyle(statusColor)
            }
            Text(whenText)
                .font(.subheadline)
            Text("\(launch.siteName) · \(launch.padName)")
                .font(.caption)
                .foregroundStyle(.secondary)

            Label(visibilityText, systemImage: visibilityIcon)
                .font(.subheadline)
                .foregroundStyle(sighting.verdict == .visible ? SkyOverlay.launchColor : .secondary)

            HStack(spacing: 16) {
                if sighting.verdict == .visible {
                    Button(action: show) {
                        Label(isShown ? "In sky view" : "Show in sky", systemImage: "camera.viewfinder")
                    }
                }
                if launch.hasLaunchTime {
                    Button { Task { await remind() } } label: {
                        Label(isReminded ? "Reminder set" : "Remind", systemImage: isReminded ? "bell.fill" : "bell")
                    }
                }
                Menu {
                    Button("\(estimate.label) – app's estimate (\(estimate.reason))") { setHeading(nil) }
                    ForEach(choices, id: \.label) { choice in
                        Button("\(choice.label) – \(choice.reason)") { setHeading(choice) }
                    }
                } label: {
                    Label("Heading \(sighting.heading.label.lowercased())\(sighting.heading.isGuess ? "?" : "")",
                          systemImage: "location.north.line")
                }
            }
            .buttonStyle(.borderless)
            .labelStyle(.titleAndIcon)
            .font(.caption)
            .lineLimit(1)
        }
        .padding(.vertical, 4)
    }

    private var whenText: String {
        guard launch.hasLaunchTime else {
            return "Date not set – no earlier than \(launch.net.formatted(.dateTime.month(.wide).year()))"
        }
        var text = "\(launch.net.shortDayTitle), \(launch.net.clock)"
        if let start = launch.windowStart, let end = launch.windowEnd, end.timeIntervalSince(start) > 60 {
            text += " (window until \(end.clock))"
        }
        return text
    }

    private var visibilityText: String {
        switch sighting.verdict {
        case .visible:
            guard let a = sighting.appears, let p = sighting.peak else { return "Visible" }
            var text = "Look \(a.position.compass) from \(a.date.clock) (\(a.secondsAfterLiftoff.missionClock)), up to \(Int(p.position.altitude.rounded()))° in the \(p.position.compass)"
            if sighting.hasSunlitPlume { text += " · sunlit plume likely" }
            return text
        case .daylight:
            return "Daytime here – too bright to see"
        case .tooLow:
            return "Stays too low from here (under \(Int(LaunchSightingModel.minElevation))°) heading \(sighting.heading.label.lowercased())"
        case .noTime:
            return "Launch time not set yet"
        }
    }

    private var visibilityIcon: String {
        switch sighting.verdict {
        case .visible: return "eye.fill"
        case .daylight: return "sun.max"
        case .tooLow: return "eye.slash"
        case .noTime: return "calendar.badge.clock"
        }
    }

    private var statusColor: Color {
        switch launch.status {
        case "Go": return .green
        case "TBC": return .yellow
        case "Hold": return .orange
        default: return .secondary
        }
    }
}
