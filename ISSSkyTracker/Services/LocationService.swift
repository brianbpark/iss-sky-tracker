import CoreLocation

/// Publishes the user's current location.
final class LocationService: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published private(set) var location: CLLocation?
    @Published private(set) var authorization: CLAuthorizationStatus
    @Published private(set) var placeName: String?

    private let manager = CLLocationManager()
    private let geocoder = CLGeocoder()
    private var lastGeocoded: CLLocation?

    override init() {
        authorization = manager.authorizationStatus
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        manager.distanceFilter = 500
    }

    var isDenied: Bool { authorization == .denied || authorization == .restricted }

    func start() {
        if manager.authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
        }
        manager.startUpdatingLocation()
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        authorization = manager.authorizationStatus
        if authorization == .authorizedWhenInUse || authorization == .authorizedAlways {
            manager.startUpdatingLocation()
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let latest = locations.last else { return }
        location = latest
        if lastGeocoded == nil || latest.distance(from: lastGeocoded!) > 5_000 {
            lastGeocoded = latest
            geocoder.reverseGeocodeLocation(latest) { [weak self] marks, _ in
                guard let mark = marks?.first else { return }
                DispatchQueue.main.async {
                    self?.placeName = [mark.locality, mark.administrativeArea].compactMap { $0 }.joined(separator: ", ")
                }
            }
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // Transient failures are common (e.g. indoors); keep the last known location.
    }
}

/// A place to forecast for: the user's own location or one they searched for.
struct SkyPlace: Hashable {
    var name: String
    var latitude: Double
    var longitude: Double
    var timeZone: TimeZone
    var isCurrentLocation: Bool

    var observer: Observer { Observer(latitude: latitude, longitude: longitude) }
}

extension LocationService {
    /// Forward geocoding: "Centreville, VA" → a place with its coordinates and time zone.
    static func search(_ query: String) async throws -> SkyPlace? {
        let marks = try await CLGeocoder().geocodeAddressString(query)
        guard let mark = marks.first(where: { $0.location != nil }), let loc = mark.location else { return nil }
        let parts = [mark.locality ?? mark.name, mark.administrativeArea, mark.isoCountryCode == "US" ? nil : mark.country]
        return SkyPlace(name: parts.compactMap { $0 }.joined(separator: ", "),
                        latitude: loc.coordinate.latitude, longitude: loc.coordinate.longitude,
                        timeZone: mark.timeZone ?? .current, isCurrentLocation: false)
    }
}
