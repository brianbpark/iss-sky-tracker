import SwiftUI

/// Upcoming moonrises and moonsets around full Moon, rated by how good they should look.
struct MoonView: View {
    @EnvironmentObject private var model: AppModel
    @State private var reminders: Set<String> = []
    @State private var message: String?

    private var groups: [(fullMoon: Date, events: [MoonHorizonEvent])] {
        let grouped = Dictionary(grouping: model.moonEvents, by: \.fullMoon)
        return grouped.keys.sorted().map { ($0, grouped[$0]!) }
    }

    var body: some View {
        NavigationStack {
            List {
                nowSection
                if let message {
                    Section { Label(message, systemImage: "bell.slash").foregroundStyle(.orange) }
                }
                let best = MoonForecaster.bestPerFullMoon(model.moonEvents)
                ForEach(groups, id: \.fullMoon) { group in
                    Section {
                        ForEach(group.events) { event in
                            MoonEventRow(event: event, isBest: best.contains(event.id),
                                         isShown: model.skyMoonEvent?.id == event.id,
                                         isReminded: reminders.contains(event.id),
                                         show: { show(event) }, remind: { await toggleReminder(event) })
                        }
                    } header: {
                        let supermoon = group.events.contains(where: \.isSupermoon)
                        Text("Full Moon \(group.fullMoon.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute()))\(supermoon ? " · Supermoon" : "")")
                    }
                }
                if model.moonEvents.isEmpty {
                    Section {
                        if model.location.location == nil {
                            Label("Finding your location…", systemImage: "location").foregroundStyle(.secondary)
                        } else {
                            HStack { ProgressView(); Text("Working out moonrises…").padding(.leading, 8) }
                        }
                    }
                }
                tips
            }
            .navigationTitle("Full Moon")
            .task(id: model.moonEvents.map(\.id)) { await loadReminders() }
        }
    }

    private var nowSection: some View {
        Section("Moon now") {
            if let moon = model.moonNow {
                LabeledContent("Phase", value: "\(moon.phaseName), \(Int((moon.illumination * 100).rounded()))% lit")
                LabeledContent("Where", value: moon.position.altitude > 0
                               ? "\(moon.position.compass), \(Int(moon.position.altitude.rounded()))° up"
                               : "Below the horizon")
            }
            if let full = model.nextFullMoon {
                LabeledContent("Next full Moon", value: "\(full.shortDayTitle), \(full.clock)")
            }
        }
    }

    private var tips: some View {
        Section("Tips") {
            Label("A full Moon looks biggest and most orange while it's low, within about 10° of the horizon. The highlighted stretch in the camera view shows when.",
                  systemImage: "moon.haze")
            Label("Find a clear, low view in that direction – a field, hilltop, waterfront or parking-garage roof. Trees and buildings can hide the first 10–20 minutes.",
                  systemImage: "binoculars")
            Label("The best moonrises are a day or so before full Moon, when it rises around sunset into a glowing sky. The best moonsets are around sunrise a day or so after.",
                  systemImage: "sunset")
            Label("Rise and set times are for a flat horizon and good to a couple of minutes; full Moon times to about 15 minutes.", systemImage: "clock")
        }
        .font(.subheadline)
    }

    private func show(_ event: MoonHorizonEvent) {
        model.selectedMoonEvent = event
        model.tab = .sky
    }

    private func loadReminders() async {
        var set: Set<String> = []
        for event in model.moonEvents where await NotificationService.isScheduled(event) { set.insert(event.id) }
        reminders = set
    }

    private func toggleReminder(_ event: MoonHorizonEvent) async {
        if reminders.contains(event.id) {
            NotificationService.cancel(event)
            reminders.remove(event.id)
            return
        }
        if await NotificationService.schedule(event) != nil {
            reminders.insert(event.id)
            message = nil
        } else {
            message = "Couldn't set a reminder: notifications are off for Moonies, or it's too close to the time."
        }
    }
}

private struct MoonEventRow: View {
    let event: MoonHorizonEvent
    let isBest: Bool
    let isShown: Bool
    let isReminded: Bool
    let show: () -> Void
    let remind: () async -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: event.kind == .rise ? "arrow.up.circle.fill" : "arrow.down.circle.fill")
                .font(.title2)
                .foregroundStyle(SkyOverlay.moonColor)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text("\(event.kind == .rise ? "Rises" : "Sets") \(event.date.shortDayTitle), \(event.date.clock)")
                        .font(.headline)
                    if isBest {
                        Text("BEST")
                            .font(.caption2.bold())
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(SkyOverlay.moonColor.opacity(0.25), in: Capsule())
                            .foregroundStyle(SkyOverlay.moonColor)
                    }
                }
                Text("\(event.compass) (\(Int(event.azimuth.rounded()))°) · \(Int((event.illumination * 100).rounded()))% full · best \(event.bestStart.clock)–\(event.bestEnd.clock)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text(event.skyText)
                    .font(.caption)
                HStack(spacing: 18) {
                    Button(action: show) {
                        Label(isShown ? "In sky view" : "Show in sky", systemImage: "camera.viewfinder")
                    }
                    Button { Task { await remind() } } label: {
                        Label(isReminded ? "Reminder set" : "Remind", systemImage: isReminded ? "bell.fill" : "bell")
                    }
                }
                .buttonStyle(.borderless)
                .labelStyle(.titleAndIcon)
                .font(.caption)
                .lineLimit(1)
                .padding(.top, 2)
            }
            Spacer(minLength: 0)
            Text(event.rating.title)
                .font(.caption.bold())
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(ratingColor.opacity(0.2), in: Capsule())
                .foregroundStyle(ratingColor)
        }
        .padding(.vertical, 4)
    }

    private var ratingColor: Color {
        switch event.rating {
        case .excellent: return .green
        case .good: return .yellow
        case .fair: return .secondary
        }
    }
}
