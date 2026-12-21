import SwiftUI
import Combine
import CoreLocation

/// App-wide state: orbital elements, the user's location, predicted passes and the live ISS position.
@MainActor
final class AppModel: ObservableObject {
    enum Tab: Hashable { case sky, passes, meteors, moon, launches }

    @Published var tab: Tab = .sky
    /// A pass the user picked to show in the sky view (otherwise the current or next visible one is shown).
    @Published var selectedPass: ISSPass?
    @Published private(set) var tle: TLE?
    @Published private(set) var passes: [ISSPass] = []
    @Published private(set) var now: ISSNow?
    @Published private(set) var errorMessage: String?
    @Published private(set) var isLoading = false
    /// A meteor forecast the user chose to show in the sky view ("Show in sky").
    @Published var meteorSkyForecast: MeteorForecast?
    @Published var meteorSkyPlace: SkyPlace?
    /// The next hour's meteor forecast for the current location, refreshed every few minutes.
    @Published private(set) var meteorNow: MeteorForecast?
    /// The hour starting at tonight's best time for meteors (from the current location).
    @Published private(set) var meteorBest: MeteorForecast?
    /// Sky darkness setting, shared by the Meteors tab and the camera view, remembered between launches.
    @Published var skyQuality: SkyQuality = SkyQuality(rawValue: UserDefaults.standard.string(forKey: "skyQuality") ?? "") ?? .suburban {
        didSet {
            UserDefaults.standard.set(skyQuality.rawValue, forKey: "skyQuality")
            updateMeteors(force: true)
        }
    }
    private var lastMeteorUpdate: Date?
    /// Near-full moonrises and moonsets for the next two months at the current location.
    @Published private(set) var moonEvents: [MoonHorizonEvent] = []
    /// A moonrise/moonset the user picked to show in the sky view (otherwise the next good one is shown).
    @Published var selectedMoonEvent: MoonHorizonEvent?
    @Published private(set) var moonNow: MoonState?
    @Published private(set) var nextFullMoon: Date?
    private var lastMoonUpdate: Date?
    private var lastMoonLocation: CLLocation?

    /// Where each naked-eye planet is right now, updated every second for the camera view.
    @Published private(set) var planetsNow: [PlanetState] = []
    /// When each planet can be seen in the next 24 hours, updated every minute.
    @Published private(set) var planetForecasts: [PlanetForecast] = []
    /// A planet the user picked in the Moon & Planets tab: the camera view points an arrow to it.
    @Published var selectedPlanet: Planet?
    private var lastPlanetForecast: Date?

    /// Upcoming East Coast launches and how each would look from the current location.
    @Published private(set) var launchSightings: [LaunchSighting] = []
    /// A launch the user picked to show in the sky view (otherwise the next visible one is shown).
    @Published var selectedLaunchID: String?
    @Published private(set) var launchesFetchedAt: Date?
    @Published private(set) var launchError: String?
    /// Headings the user picked for launches whose trajectory isn't published (launch id → azimuth).
    @Published private(set) var launchHeadingChoices: [String: Double] =
        UserDefaults.standard.dictionary(forKey: "launchHeadings") as? [String: Double] ?? [:]
    private let launchService = LaunchService()
    private var launches: [Launch] = []
    private var nextLaunchFetch: Date = .distantPast
    private var lastLaunchLocation: CLLocation?
    private var isFetchingLaunches = false

    let location = LocationService()
    private let tleService = TLEService()
    private var predictor: PassPredictor?
    private var lastPredictionDate: Date?
    private var lastPredictionLocation: CLLocation?
    private var cancellables = Set<AnyCancellable>()
    private var ticker: Timer?
    private var started = false

    func start() {
        guard !started else { return }
        started = true
        location.start()
        location.$location
            .compactMap { $0 }
            .sink { [weak self] in self?.locationChanged($0) }
            .store(in: &cancellables)
        location.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
        Task { await loadTLE(force: false) }
        ticker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    func refresh() async {
        updateLaunches(force: true)
        await loadTLE(force: true)
    }

    // MARK: - Derived

    var currentPass: ISSPass? {
        let date = Date()
        return passes.first { $0.rise.date <= date && $0.setting.date >= date }
    }

    var nextVisiblePass: ISSPass? {
        passes.first { $0.isVisible && ($0.visibleEnd?.date ?? .distantPast) > Date() }
    }

    /// The pass drawn in the camera view.
    var skyPass: ISSPass? {
        selectedPass ?? currentPass ?? nextVisiblePass ?? passes.first
    }

    /// Meteor radiants drawn in the camera view: the chosen forecast's, otherwise the showers active now.
    /// These show even in daylight or with the radiant below the horizon, so you can see where to look tonight.
    var skyRadiants: [RadiantMarker] {
        if let chosen = meteorSkyForecast {
            let shown = chosen.worthLooking.isEmpty ? Self.mainShowers(chosen) : chosen.worthLooking
            return shown.enumerated().map { RadiantMarker($1, isPrimary: $0 == 0) }
        }
        guard let forecast = meteorNow else { return [] }
        let date = Date()
        return Self.mainShowers(forecast).enumerated().map {
            RadiantMarker($1, at: date, observer: forecast.observer, isPrimary: $0 == 0)
        }
    }

    /// The moonrise or moonset drawn in the camera view.
    var skyMoonEvent: MoonHorizonEvent? {
        selectedMoonEvent ?? MoonForecaster.featured(moonEvents, after: Date())
    }

    /// Planets above the horizon for the camera view, and whether each can be seen right now.
    var skyPlanets: [PlanetMarker] {
        guard let loc = location.location, let date = planetsNow.first?.date else { return [] }
        let observer = Observer(latitude: loc.coordinate.latitude, longitude: loc.coordinate.longitude)
        let sun = Astro.sunHorizontal(observer: observer, date: date).altitude
        return planetsNow.filter { $0.position.altitude > -1 }.map { state in
            let status: PlanetMarker.Status
            if Planets.isVisible(state, sunAltitude: sun) { status = .visible }
            else if sun > Planets.sunLimit(magnitude: state.magnitude) { status = .tooBright }
            else { status = .tooLow }
            return PlanetMarker(state: state, status: status)
        }
    }

    /// Where the arrow for the planet picked in the Moon & Planets tab points: the planet itself
    /// when it's up, otherwise where it will be at its best tonight.
    var skyPlanetTarget: PlanetTarget? {
        guard let planet = selectedPlanet else { return nil }
        if let now = planetsNow.first(where: { $0.planet == planet }), now.position.altitude > 0 {
            return PlanetTarget(planet: planet, position: now.position, label: planet.name)
        }
        guard let window = planetForecasts.first(where: { $0.planet == planet })?.window else { return nil }
        return PlanetTarget(planet: planet, position: window.bestPosition, label: "\(planet.name) \(window.best.clock)")
    }

    /// The launch drawn in the camera view.
    var skyLaunch: LaunchSighting? {
        if let id = selectedLaunchID, let chosen = launchSightings.first(where: { $0.id == id }) { return chosen }
        return LaunchSightingModel.featured(launchSightings, after: Date())
    }

    func heading(for launch: Launch) -> LaunchHeading {
        if let az = launchHeadingChoices[launch.id],
           let choice = LaunchTrajectory.choices(for: launch).first(where: { abs($0.azimuth - az) < 0.5 }) {
            return choice
        }
        return LaunchTrajectory.estimate(for: launch)
    }

    /// Pick a heading for a launch, or nil to go back to the app's estimate.
    func setHeading(_ heading: LaunchHeading?, for launch: Launch) {
        launchHeadingChoices[launch.id] = heading?.azimuth
        UserDefaults.standard.set(launchHeadingChoices, forKey: "launchHeadings")
        recomputeLaunchSightings()
    }

    /// Active showers with real activity (ZHR of 2 or more), strongest first, at most three.
    private static func mainShowers(_ forecast: MeteorForecast) -> [ShowerForecast] {
        Array(forecast.showers
            .filter { !$0.shower.isVariable && $0.zhrAtStart >= 2 }
            .sorted { $0.zhrAtStart > $1.zhrAtStart }
            .prefix(3))
    }

    // MARK: - Updates

    private func updateMeteors(force: Bool = false) {
        guard let loc = location.location else { return }
        let date = Date()
        if !force, let last = lastMeteorUpdate, date.timeIntervalSince(last) < 300 { return }
        lastMeteorUpdate = date
        let observer = Observer(latitude: loc.coordinate.latitude, longitude: loc.coordinate.longitude)
        let conditions = MeteorConditions(sky: skyQuality)
        Task {
            let (now, best) = await Task.detached(priority: .utility) { () -> (MeteorForecast, MeteorForecast?) in
                let forecaster = MeteorForecaster(observer: observer)
                let now = forecaster.forecast(start: date, conditions: conditions)
                let best = now.bestTime.map {
                    forecaster.forecast(start: $0.date, conditions: conditions, includeBestTime: false)
                }
                return (now, best)
            }.value
            meteorNow = now
            meteorBest = best
        }
    }

    private func updateMoon() {
        guard let loc = location.location else { return }
        let date = Date()
        let observer = Observer(latitude: loc.coordinate.latitude, longitude: loc.coordinate.longitude)
        moonNow = Astro.moon(observer: observer, date: date)
        let moved = lastMoonLocation.map { loc.distance(from: $0) > 5_000 } ?? true
        if !moved, let last = lastMoonUpdate, date.timeIntervalSince(last) < 3600 { return }
        lastMoonUpdate = date
        lastMoonLocation = loc
        Task {
            let (events, full) = await Task.detached(priority: .utility) {
                (MoonForecaster(observer: observer).events(from: date, days: 60),
                 Astro.fullMoons(from: date, to: date.addingTimeInterval(31 * 86_400)).first)
            }.value
            moonEvents = events
            nextFullMoon = full
            if let selected = selectedMoonEvent {
                selectedMoonEvent = events.first { $0.kind == selected.kind && abs($0.date.timeIntervalSince(selected.date)) < 600 }
            }
        }
    }

    private func updatePlanets() {
        guard let loc = location.location else { return }
        let date = Date()
        let observer = Observer(latitude: loc.coordinate.latitude, longitude: loc.coordinate.longitude)
        planetsNow = Planet.allCases.map { Planets.state($0, observer: observer, date: date) }
        if let last = lastPlanetForecast, date.timeIntervalSince(last) < 60 { return }
        lastPlanetForecast = date
        Task {
            planetForecasts = await Task.detached(priority: .utility) {
                Planets.forecasts(observer: observer, from: date)
            }.value
        }
    }

    private func updateLaunches(force: Bool = false) {
        let date = Date()
        if !isFetchingLaunches, force || date >= nextLaunchFetch {
            isFetchingLaunches = true
            // Refresh every 10 minutes when a launch is within 3 hours (times slip), otherwise hourly.
            let soon = launches.contains { $0.hasLaunchTime && abs($0.net.timeIntervalSince(date)) < 3 * 3600 }
            let maxAge: TimeInterval = force ? 0 : (soon ? 600 : 3600)
            Task {
                if launches.isEmpty, let cached = launchService.cached() {
                    launches = cached.launches
                    launchesFetchedAt = cached.fetchedAt
                    recomputeLaunchSightings()
                }
                do {
                    let result = try await launchService.load(maxAge: maxAge)
                    launches = result.launches
                    launchesFetchedAt = result.fetchedAt
                    launchError = nil
                    nextLaunchFetch = Date().addingTimeInterval(soon ? 600 : 3600)
                } catch {
                    launchError = "Couldn't download the launch schedule. Showing the last one saved."
                    nextLaunchFetch = Date().addingTimeInterval(600)
                }
                isFetchingLaunches = false
                recomputeLaunchSightings()
                await NotificationService.refreshLaunchReminders(launchSightings)
            }
        } else if !launches.isEmpty, let loc = location.location,
                  lastLaunchLocation.map({ loc.distance(from: $0) > 5_000 }) ?? true {
            recomputeLaunchSightings()      // first location fix, or the user moved
        }
        if let id = selectedLaunchID, let chosen = launchSightings.first(where: { $0.id == id }),
           chosen.launch.net.addingTimeInterval(LaunchSightingModel.engineCutoff) < date {
            selectedLaunchID = nil
        }
    }

    private func recomputeLaunchSightings() {
        guard let loc = location.location else { return }
        lastLaunchLocation = loc
        let observer = Observer(latitude: loc.coordinate.latitude, longitude: loc.coordinate.longitude)
        let cutoff = Date().addingTimeInterval(-15 * 60)
        launchSightings = launches
            .filter { $0.net > cutoff }
            .map { LaunchSightingModel.sighting(for: $0, heading: heading(for: $0), observer: observer) }
            .sorted { $0.launch.net < $1.launch.net }
    }

    private func loadTLE(force: Bool) async {
        isLoading = true
        defer { isLoading = false }
        do {
            tle = try await tleService.load(forceRefresh: force)
            errorMessage = nil
            await recompute()
        } catch {
            errorMessage = "Couldn't download ISS orbit data. Check your internet connection, then pull down to refresh."
        }
    }

    private func locationChanged(_ newLocation: CLLocation) {
        if let last = lastPredictionLocation, newLocation.distance(from: last) < 5_000 { return }
        Task { await recompute() }
    }

    private func recompute() async {
        guard let tle, let loc = location.location, let sgp4 = try? SGP4(tle: tle) else { return }
        let observer = Observer(latitude: loc.coordinate.latitude,
                                longitude: loc.coordinate.longitude,
                                altitudeKm: max(0, loc.altitude) / 1000)
        let predictor = PassPredictor(sgp4: sgp4, observer: observer)
        self.predictor = predictor
        lastPredictionLocation = loc
        lastPredictionDate = Date()
        let result = await Task.detached(priority: .userInitiated) {
            predictor.passes(from: Date(), days: 10)
        }.value
        passes = result
        updateMeteors(force: true)
        if let selected = selectedPass {
            selectedPass = result.first { abs($0.rise.date.timeIntervalSince(selected.rise.date)) < 120 }
        }
        tick()
    }

    private func tick() {
        updateMeteors()
        updateMoon()
        updatePlanets()
        updateLaunches()
        if let moon = selectedMoonEvent, moon.bestEnd < Date() { selectedMoonEvent = nil }
        guard let predictor else { return }
        let date = Date()
        now = predictor.now(date)
        if let first = passes.first, first.setting.date < date {
            passes.removeAll { $0.setting.date < date }
        }
        if let selected = selectedPass, selected.setting.date < date {
            selectedPass = nil
        }
        // Refresh elements and predictions every few hours so they stay accurate.
        if let last = lastPredictionDate, date.timeIntervalSince(last) > 6 * 3600 {
            lastPredictionDate = date
            Task { await loadTLE(force: false) }
        }
    }
}
