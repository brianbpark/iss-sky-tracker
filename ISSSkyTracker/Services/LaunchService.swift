import Foundation

/// Downloads upcoming launches from Cape Canaveral, Kennedy Space Center and Wallops
/// (The Space Devs' Launch Library 2) and caches them on device.
/// The free API allows 15 requests an hour, so the app refreshes at most every 10 minutes near a launch
/// and every hour otherwise, and falls back to the cache when offline or rate-limited.
struct LaunchService {
    /// Launch Library location ids: 12 Cape Canaveral SFS, 27 Kennedy Space Center, 21 Wallops Flight Facility.
    static let url = URL(string: "https://ll.thespacedevs.com/2.3.0/launches/upcoming/?limit=30&mode=normal&location__ids=12,27,21")!
    private let cacheKey = "cachedLaunches"
    private let fetchedKey = "cachedLaunchesFetchedAt"

    struct Result {
        var launches: [Launch]
        var fetchedAt: Date
    }

    func cached() -> Result? {
        let defaults = UserDefaults.standard
        guard let data = defaults.data(forKey: cacheKey),
              let launches = try? JSONDecoder().decode([Launch].self, from: data) else { return nil }
        return Result(launches: launches, fetchedAt: defaults.object(forKey: fetchedKey) as? Date ?? .distantPast)
    }

    /// Cached launches if younger than `maxAge`, otherwise a fresh download (the cache if that fails).
    func load(maxAge: TimeInterval) async throws -> Result {
        let cache = cached()
        if let cache, Date().timeIntervalSince(cache.fetchedAt) < maxAge { return cache }
        do {
            var request = URLRequest(url: Self.url)
            request.setValue("ISSSkyTracker/1.0 (iOS)", forHTTPHeaderField: "User-Agent")
            request.timeoutInterval = 20
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            let launches = try JSONDecoder().decode(LaunchLibraryResponse.self, from: data).launches
            let now = Date()
            UserDefaults.standard.set(try JSONEncoder().encode(launches), forKey: cacheKey)
            UserDefaults.standard.set(now, forKey: fetchedKey)
            return Result(launches: launches, fetchedAt: now)
        } catch {
            if let cache { return cache }
            throw error
        }
    }
}
