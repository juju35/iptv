import Foundation

/// Episode titles and summaries the panel left out: from TMDB in the app's language when the user gave a key in
/// Settings, then from catalogues that need none — the French iTunes Store (for the series it sells), then
/// TVmaze (English, most series). Only fills gaps: what the panel gives is kept. Kept a week on the device.
enum EpisodeMetadata {
    struct Info: Codable {
        var title: String?
        var summary: String?
    }

    /// Season → episode number → what the catalogues know.
    typealias Catalogue = [Int: [Int: Info]]

    static func complete(_ detail: SeriesDetail) async -> SeriesDetail {
        let episodes = detail.seasons.values.joined()
        guard episodes.contains(where: { $0.titleIsGeneric || $0.plot == nil }) else { return detail }
        let (name, year) = searchName(detail.item.name, year: detail.item.year)
        guard !name.isEmpty else { return detail }
        let seasons = Set(episodes.filter { $0.titleIsGeneric || $0.plot == nil }.map(\.season))
        let catalogue = await catalogue(name: name, year: year, seasons: seasons)
        guard !catalogue.isEmpty else { return detail }
        let completed = detail.seasons.mapValues { list in
            list.map { episode in
                let info = catalogue[episode.season]?[episode.episode]
                return episode.completed(title: info?.title, plot: info?.summary)
            }
        }
        return SeriesDetail(item: detail.item, seasons: completed)
    }

    /// "|FR| Perdus dans l'espace (2018)" → ("Perdus dans l'espace", "2018").
    static func searchName(_ raw: String, year: String?) -> (String, String?) {
        var name = raw.replacingOccurrences(of: #"^\s*[\|\[\(]?\s*[A-Za-z]{2,3}\s*[\|\]\):-]+\s*"#, with: "",
                                            options: .regularExpression)
        var foundYear = year.flatMap { text in text.range(of: #"\d{4}"#, options: .regularExpression).map { String(text[$0]) } }
        if let match = name.range(of: #"\s*[\(\[]\s*(\d{4})\s*[\)\]]\s*$"#, options: .regularExpression) {
            foundYear = foundYear ?? String(name[match]).filter(\.isNumber)
            name.removeSubrange(match)
        }
        name = name.replacingOccurrences(of: #"(?i)\s*[\(\[](multi|vostfr|vf|vo|4k|uhd|hd)[\)\]]"#, with: "",
                                         options: .regularExpression)
        return (name.trimmingCharacters(in: .whitespacesAndNewlines), foundYear)
    }

    private static func catalogue(name: String, year: String?, seasons: Set<Int>) async -> Catalogue {
        let tmdbKey = TMDB.apiKey
        // A key added later must not be hidden by what was found without it.
        let key = "\(name.lowercased())-\(year ?? "")\(tmdbKey == nil ? "" : "-tmdb")"
        if let cached = await Cache.load(key: key) { return cached }
        var result: Catalogue = [:]
        if let tmdbKey {
            merge(await TMDB.catalogue(name: name, year: year, seasons: seasons, key: tmdbKey), into: &result)
        }
        if isMissing(seasons, in: result) { merge(await iTunes(name: name, seasons: seasons), into: &result) }
        if isMissing(seasons, in: result) { merge(await tvMaze(name: name, year: year), into: &result) }
        Cache.save(result, key: key)
        return result
    }

    /// Whether a wanted season has no episode, or an episode without a title or summary.
    private static func isMissing(_ seasons: Set<Int>, in catalogue: Catalogue) -> Bool {
        seasons.contains { season in
            let episodes = catalogue[season] ?? [:]
            return episodes.isEmpty || episodes.values.contains { $0.title == nil || $0.summary == nil }
        }
    }

    /// Adds what `other` knows that `catalogue` doesn't, without replacing anything.
    private static func merge(_ other: Catalogue, into catalogue: inout Catalogue) {
        for (season, episodes) in other {
            for (number, info) in episodes {
                var merged = catalogue[season]?[number] ?? Info()
                merged.title = merged.title ?? info.title
                merged.summary = merged.summary ?? info.summary
                catalogue[season, default: [:]][number] = merged
            }
        }
    }

    // MARK: - iTunes Store (France)

    private static func iTunes(name: String, seasons: Set<Int>) async -> Catalogue {
        var search = URLComponents(string: "https://itunes.apple.com/search")!
        search.queryItems = [
            URLQueryItem(name: "term", value: name), URLQueryItem(name: "media", value: "tvShow"),
            URLQueryItem(name: "entity", value: "tvSeason"), URLQueryItem(name: "country", value: "fr"),
            URLQueryItem(name: "lang", value: "fr_fr"), URLQueryItem(name: "limit", value: "50"),
        ]
        guard let url = search.url, let results = await json(url)?["results"] as? [[String: Any]] else { return [:] }
        let wanted = key(name)
        var catalogue: Catalogue = [:]
        for result in results {
            let artist = result["artistName"] as? String ?? ""
            let collection = result["collectionName"] as? String ?? ""
            guard key(artist) == wanted || key(collection).hasPrefix(wanted),
                  let id = result["collectionId"] as? Int else { continue }
            let season = seasonNumber(collection) ?? 1
            guard seasons.contains(season), catalogue[season] == nil else { continue }
            var lookup = URLComponents(string: "https://itunes.apple.com/lookup")!
            lookup.queryItems = [
                URLQueryItem(name: "id", value: String(id)), URLQueryItem(name: "entity", value: "tvEpisode"),
                URLQueryItem(name: "country", value: "fr"), URLQueryItem(name: "lang", value: "fr_fr"),
                URLQueryItem(name: "limit", value: "200"),
            ]
            guard let lookupURL = lookup.url,
                  let tracks = await json(lookupURL)?["results"] as? [[String: Any]] else { continue }
            var episodes: [Int: Info] = [:]
            for track in tracks where (track["kind"] as? String) == "tv-episode" {
                guard let number = track["trackNumber"] as? Int else { continue }
                let summary = (track["longDescription"] as? String) ?? (track["description"] as? String)
                episodes[number] = Info(title: meaningfulTitle(track["trackName"] as? String),
                                        summary: XtreamClient.meaningful(summary))
            }
            if !episodes.isEmpty { catalogue[season] = episodes }
        }
        return catalogue
    }

    /// "Perdus dans l'espace, Saison 2" → 2.
    private static func seasonNumber(_ collection: String) -> Int? {
        guard let match = collection.range(of: #"(?i)(saison|season|staffel|temporada)\s*(\d{1,2})"#,
                                           options: .regularExpression) else { return nil }
        return Int(collection[match].filter(\.isNumber))
    }

    // MARK: - TVmaze

    private static func tvMaze(name: String, year: String?) async -> Catalogue {
        var search = URLComponents(string: "https://api.tvmaze.com/search/shows")!
        search.queryItems = [URLQueryItem(name: "q", value: name)]
        guard let url = search.url, let data = await fetch(url),
              let results = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [:] }
        // The first show of that name, of that year when known.
        let shows = results.compactMap { $0["show"] as? [String: Any] }
        let show = shows.first { show in
            guard let year, let premiered = show["premiered"] as? String else { return false }
            return premiered.hasPrefix(year)
        } ?? shows.first
        guard let id = show?["id"] as? Int,
              let episodesURL = URL(string: "https://api.tvmaze.com/shows/\(id)/episodes"),
              let episodesData = await fetch(episodesURL),
              let episodes = try? JSONSerialization.jsonObject(with: episodesData) as? [[String: Any]] else { return [:] }
        var catalogue: Catalogue = [:]
        for episode in episodes {
            guard let season = episode["season"] as? Int, let number = episode["number"] as? Int else { continue }
            catalogue[season, default: [:]][number] = Info(
                title: meaningfulTitle(episode["name"] as? String),
                summary: XtreamClient.meaningful((episode["summary"] as? String).map(plainText)))
        }
        return catalogue
    }

    /// TVmaze summaries are HTML ("<p>…</p>").
    private static func plainText(_ html: String) -> String {
        html.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Helpers

    /// A real title, not "Episode 3" / "Épisode 3".
    static func meaningfulTitle(_ title: String?) -> String? {
        guard let title = XtreamClient.meaningful(title) else { return nil }
        return title.range(of: #"(?i)^[ée]pisode\s*\d+$"#, options: .regularExpression) == nil ? title : nil
    }

    static func key(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .unicodeScalars.filter(CharacterSet.alphanumerics.contains).map(String.init).joined()
    }

    /// The answer for `url`, from the device's cache when it was asked lately (`MetadataCache`).
    static func fetch(_ url: URL, bearer: String? = nil) async -> Data? {
        if let cached = await MetadataCache.data(for: url) { return cached }
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let bearer { request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization") }
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        MetadataCache.store(data, for: url)
        return data
    }

    static func json(_ url: URL, bearer: String? = nil) async -> [String: Any]? {
        guard let data = await fetch(url, bearer: bearer) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    /// A week per series, in the metadata cache (Caches/Metadata/episodes).
    private enum Cache {
        struct Entry: Codable {
            let savedAt: Date
            let catalogue: Catalogue
        }

        static let lifetime: TimeInterval = 7 * 24 * 3600

        private static func file(_ key: String) -> URL? {
            let name = key.unicodeScalars.filter(CharacterSet.alphanumerics.contains).map(String.init).joined()
            // Inside the metadata cache: counted, capped and emptied with it.
            return MetadataCache.directory?
                .appendingPathComponent("episodes", isDirectory: true)
                .appendingPathComponent("\(name.prefix(80)).json")
        }

        static func load(key: String) async -> Catalogue? {
            guard let url = file(key) else { return nil }
            return await Task.detached(priority: .utility) {
                guard let data = try? Data(contentsOf: url),
                      let entry = try? JSONDecoder().decode(Entry.self, from: data),
                      Date().timeIntervalSince(entry.savedAt) < lifetime else { return nil }
                return entry.catalogue
            }.value
        }

        static func save(_ catalogue: Catalogue, key: String) {
            guard let url = file(key) else { return }
            Task.detached(priority: .utility) {
                try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                         withIntermediateDirectories: true)
                guard let data = try? JSONEncoder().encode(Entry(savedAt: Date(), catalogue: catalogue)) else { return }
                try? data.write(to: url, options: .atomic)
            }
        }
    }
}
