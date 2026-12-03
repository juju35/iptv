import Foundation

/// The Movie Database, with the key the user gives in Settings, kept in the iCloud Keychain (`Keychain`).
/// Takes a v3 API key (32 characters, sent as `api_key`) or a v4 read access token (sent as a bearer token).
enum TMDB {
    /// Where the key was kept before 1.10.0 (UserDefaults, synced through iCloud Key-Value Store).
    static let key = "tmdbAPIKey"
    private static let account = "tmdb.apiKey"

    /// The key as typed in Settings ("" without one).
    static var storedKey: String {
        get {
            // Read from background tasks too (episode details), while Settings may be changing it.
            lock.lock()
            defer { lock.unlock() }
            if let cached, !cached.isEmpty { return cached }
            // Not cached while empty: on a new device, the key may come through the iCloud Keychain later.
            let value = Keychain.string(for: account) ?? migratedKey() ?? ""
            cached = value
            return value
        }
        set {
            lock.lock()
            defer { lock.unlock() }
            cached = newValue
            // Kept in UserDefaults when the keychain refuses it (unsigned Mac builds).
            if Keychain.set(newValue, for: account) {
                UserDefaults.standard.removeObject(forKey: key)
            } else {
                UserDefaults.standard.set(newValue, forKey: key)
            }
        }
    }

    private static var cached: String?
    private static let lock = NSLock()

    /// A key saved before 1.10.0, moved to the keychain and out of UserDefaults and iCloud Key-Value Store.
    private static func migratedKey() -> String? {
        let legacy = UserDefaults.standard.string(forKey: key) ?? NSUbiquitousKeyValueStore.default.string(forKey: key)
        guard let legacy, !legacy.isEmpty, Keychain.set(legacy, for: account) else { return legacy }
        UserDefaults.standard.removeObject(forKey: key)
        NSUbiquitousKeyValueStore.default.removeObject(forKey: key)
        return legacy
    }

    static var apiKey: String? {
        let text = storedKey.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    /// The app's language for TMDB ("fr", "de"…).
    static var language: String {
        Bundle.main.preferredLocalizations.first.map { String($0.prefix(2)) } ?? "en"
    }

    /// Whether the key is accepted, for the Settings footer.
    static func check(_ apiKey: String) async -> Bool {
        guard let url = endpoint("configuration", key: apiKey) else { return false }
        return await EpisodeMetadata.json(url, bearer: bearer(apiKey)) != nil
    }

    static func catalogue(name: String, year: String?, seasons: Set<Int>, key apiKey: String) async
        -> EpisodeMetadata.Catalogue {
        guard let id = await titleID(series: true, name: name, year: year, key: apiKey) else { return [:] }
        var catalogue: EpisodeMetadata.Catalogue = [:]
        for season in seasons.sorted() {
            guard let url = endpoint("tv/\(id)/season/\(season)", key: apiKey),
                  let json = await EpisodeMetadata.json(url, bearer: bearer(apiKey)),
                  let episodes = json["episodes"] as? [[String: Any]] else { continue }
            for episode in episodes {
                guard let number = episode["episode_number"] as? Int else { continue }
                catalogue[season, default: [:]][number] = EpisodeMetadata.Info(
                    title: EpisodeMetadata.meaningfulTitle(episode["name"] as? String),
                    summary: XtreamClient.meaningful(episode["overview"]))
            }
        }
        return catalogue
    }

    /// The series (or movie) of that name, of that year when known.
    static func titleID(series: Bool, name: String, year: String?, key apiKey: String) async -> Int? {
        let path = series ? "search/tv" : "search/movie"
        var query = [URLQueryItem(name: "query", value: name)]
        if let year { query.append(URLQueryItem(name: series ? "first_air_date_year" : "year", value: year)) }
        guard let url = endpoint(path, key: apiKey, query: query),
              var results = await EpisodeMetadata.json(url, bearer: bearer(apiKey))?["results"] as? [[String: Any]]
        else { return nil }
        if results.isEmpty, year != nil {
            // The panel's year is sometimes the season's, not the series'.
            guard let url = endpoint(path, key: apiKey, query: [URLQueryItem(name: "query", value: name)]),
                  let all = await EpisodeMetadata.json(url, bearer: bearer(apiKey))?["results"] as? [[String: Any]]
            else { return nil }
            results = all
        }
        let wanted = EpisodeMetadata.key(name)
        let exact = results.first { result in
            [result["name"], result["original_name"], result["title"], result["original_title"]]
                .contains { ($0 as? String).map(EpisodeMetadata.key) == wanted }
        }
        return (exact ?? results.first)?["id"] as? Int
    }

    /// A programme on a live channel: the movie or series of exactly that title (a guide's title matched loosely
    /// would show another programme's cast).
    static func programmeMatch(title: String, key apiKey: String) async -> (id: Int, series: Bool)? {
        guard let url = endpoint("search/multi", key: apiKey, query: [URLQueryItem(name: "query", value: title)]),
              let results = await EpisodeMetadata.json(url, bearer: bearer(apiKey))?["results"] as? [[String: Any]]
        else { return nil }
        let wanted = EpisodeMetadata.key(title)
        for result in results {
            let type = result["media_type"] as? String
            guard type == "movie" || type == "tv", let id = result["id"] as? Int else { continue }
            let names = [result["name"], result["original_name"], result["title"], result["original_title"]]
            if names.contains(where: { ($0 as? String).map(EpisodeMetadata.key) == wanted }) {
                return (id, type == "tv")
            }
        }
        return nil
    }

    /// A v4 token is a JWT ("eyJ…"); a v3 key goes in the query.
    static func bearer(_ apiKey: String) -> String? {
        apiKey.hasPrefix("eyJ") ? apiKey : nil
    }

    static func endpoint(_ path: String, key apiKey: String, query: [URLQueryItem] = []) -> URL? {
        var components = URLComponents(string: "https://api.themoviedb.org/3/\(path)")
        var items = query + [URLQueryItem(name: "language", value: language)]
        if bearer(apiKey) == nil { items.append(URLQueryItem(name: "api_key", value: apiKey)) }
        components?.queryItems = items
        return components?.url
    }
}
