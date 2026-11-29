import Foundation

/// A movie's or series' videos (trailers, teasers, clips…) and cast, for its detail screen, and the same for what a
/// live channel shows now: from TMDB with the key given in Settings; without one, a series' cast from TVmaze (no
/// key, no videos). Kept in memory for the session, and their answers on the device (`MetadataCache`).
struct TitleExtras: Equatable {
    var videos: [TitleVideo] = []
    var cast: [CastMember] = []
    /// "Directed by …" / "Created by …", then the music.
    var credits: String?
    /// TMDB's summary and poster: shown for a live programme, whose guide often has neither.
    var overview: String?
    var posterURL: URL?

    var isEmpty: Bool { videos.isEmpty && cast.isEmpty && credits == nil && overview == nil }
}

struct TitleVideo: Identifiable, Equatable {
    /// The site's own video id (YouTube or Vimeo).
    let id: String
    let name: String
    /// TMDB's type: Trailer, Teaser, Clip, Featurette, Behind the Scenes, Bloopers…
    let type: String
    let site: String

    var isYouTube: Bool { site == "YouTube" }

    /// The page to open in a browser or the YouTube app.
    var pageURL: URL? {
        isYouTube ? URL(string: "https://www.youtube.com/watch?v=\(id)") : URL(string: "https://vimeo.com/\(id)")
    }

    /// Apple TV: the YouTube app (no browser there).
    var appURL: URL? { isYouTube ? URL(string: "youtube://watch/\(id)") : nil }

    var thumbnailURL: URL? { isYouTube ? URL(string: "https://img.youtube.com/vi/\(id)/hqdefault.jpg") : nil }

    /// "Trailer · YouTube".
    var label: String { "\(Self.typeName(type)) · \(site)" }

    private static func typeName(_ type: String) -> String {
        switch type {
        case "Trailer": String(localized: "Trailer")
        case "Teaser": String(localized: "Teaser")
        case "Clip": String(localized: "Clip")
        case "Featurette": String(localized: "Featurette")
        case "Behind the Scenes": String(localized: "Behind the Scenes")
        case "Bloopers": String(localized: "Bloopers")
        default: type
        }
    }
}

struct CastMember: Identifiable, Equatable {
    let id: String
    let name: String
    let role: String?
    let photoURL: URL?
}

enum TitleExtrasLoader {
    private static let cache = Cache()

    static func load(for item: MediaItem) async -> TitleExtras? {
        guard item.kind == .movie || item.kind == .series else { return nil }
        if let cached = await cache.get(item.id) { return cached }
        let (name, year) = EpisodeMetadata.searchName(item.name, year: item.year)
        guard !name.isEmpty else { return nil }
        var extras = TitleExtras()
        if let key = TMDB.apiKey {
            extras = await fromTMDB(series: item.kind == .series, name: name, year: year, key: key) ?? TitleExtras()
        }
        if extras.cast.isEmpty, item.kind == .series {
            extras.cast = await castFromTVmaze(name: name, year: year)
        }
        await cache.set(item.id, extras)
        return extras
    }

    /// What a live channel shows now, by the guide's title: only a movie or series of exactly that title.
    static func load(programme title: String) async -> TitleExtras? {
        let name = programmeName(title)
        guard !name.isEmpty else { return nil }
        let cacheKey = "programme|\(EpisodeMetadata.key(name))"
        if let cached = await cache.get(cacheKey) { return cached }
        var extras = TitleExtras()
        if let key = TMDB.apiKey, let match = await TMDB.programmeMatch(title: name, key: key) {
            extras = await fromTMDB(series: match.series, id: match.id, key: key) ?? TitleExtras()
        } else if TMDB.apiKey == nil {
            extras.cast = await castFromTVmaze(name: name, year: nil, exactly: true)
        }
        await cache.set(cacheKey, extras)
        return extras
    }

    /// The guide's title without what isn't the programme's ("Film : Titre", "Titre (S2, ép. 3)", "Titre - Épisode 3").
    private static func programmeName(_ title: String) -> String {
        var name = title.replacingOccurrences(of: #"^(?i)(film|série|serie|téléfilm|telefilm|documentaire)\s*:\s*"#,
                                              with: "", options: .regularExpression)
        name = name.replacingOccurrences(of: #"\s*\([^)]*\)\s*$"#, with: "", options: .regularExpression)
        name = name.replacingOccurrences(of: #"(?i)\s+[-–:]\s+(saison|season|épisode|episode|ép\.?|s\d).*$"#,
                                         with: "", options: .regularExpression)
        return name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - TMDB

    private static func fromTMDB(series: Bool, name: String, year: String?, key: String) async -> TitleExtras? {
        guard let id = await TMDB.titleID(series: series, name: name, year: year, key: key) else { return nil }
        return await fromTMDB(series: series, id: id, key: key)
    }

    private static func fromTMDB(series: Bool, id: Int, key: String) async -> TitleExtras? {
        let language = TMDB.language
        let query = [URLQueryItem(name: "append_to_response", value: series ? "videos,aggregate_credits" : "videos,credits"),
                     URLQueryItem(name: "include_video_language", value: "\(language),en,null")]
        guard let url = TMDB.endpoint("\(series ? "tv" : "movie")/\(id)", key: key, query: query),
              let json = await EpisodeMetadata.json(url, bearer: TMDB.bearer(key)) else { return nil }
        let videos = ((json["videos"] as? [String: Any])?["results"] as? [[String: Any]]) ?? []
        let credits = (json[series ? "aggregate_credits" : "credits"] as? [String: Any]) ?? [:]
        let overview = (json["overview"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let poster = (json["poster_path"] as? String).flatMap { URL(string: "https://image.tmdb.org/t/p/w342\($0)") }
        return TitleExtras(videos: Self.videos(videos, language: language),
                           cast: Self.cast((credits["cast"] as? [[String: Any]]) ?? []),
                           credits: Self.creditsLine(json, crew: (credits["crew"] as? [[String: Any]]) ?? [], series: series),
                           overview: overview, posterURL: poster)
    }

    /// YouTube and Vimeo videos: trailers first, in the app's language first, the official ones first.
    private static func videos(_ results: [[String: Any]], language: String) -> [TitleVideo] {
        let order = ["Trailer", "Teaser", "Clip", "Featurette", "Behind the Scenes", "Bloopers"]
        let ranked = results.compactMap { video -> (TitleVideo, [Int])? in
            guard let key = video["key"] as? String, let site = video["site"] as? String,
                  site == "YouTube" || site == "Vimeo" else { return nil }
            let type = video["type"] as? String ?? ""
            let item = TitleVideo(id: key, name: video["name"] as? String ?? type, type: type, site: site)
            let rank = [order.firstIndex(of: type) ?? order.count,
                        (video["iso_639_1"] as? String) == language ? 0 : 1,
                        (video["official"] as? Bool) == true ? 0 : 1]
            return (item, rank)
        }
        var seen = Set<String>()
        return ranked.sorted { $0.1.lexicographicallyPrecedes($1.1) }.map(\.0)
            .filter { seen.insert($0.id).inserted }
            .prefix(12).map { $0 }
    }

    /// The first fifteen, in the credits' order.
    private static func cast(_ results: [[String: Any]]) -> [CastMember] {
        results.prefix(15).compactMap { person in
            guard let name = person["name"] as? String else { return nil }
            // Movies: `character`; series (aggregate credits): their roles.
            let role = (person["character"] as? String)
                ?? ((person["roles"] as? [[String: Any]])?.first?["character"] as? String)
            return CastMember(id: "\(person["id"] ?? name)", name: name,
                              role: role.flatMap { $0.isEmpty ? nil : $0 },
                              photoURL: (person["profile_path"] as? String).flatMap {
                                  URL(string: "https://image.tmdb.org/t/p/w185\($0)")
                              })
        }
    }

    /// "Directed by A · Music by B" (movies) / "Created by A · Music by B" (series).
    private static func creditsLine(_ json: [String: Any], crew: [[String: Any]], series: Bool) -> String? {
        func names(_ people: [[String: Any]]) -> String? {
            let list = people.compactMap { $0["name"] as? String }
            var seen = Set<String>()
            let unique = list.filter { seen.insert($0).inserted }.prefix(2)
            return unique.isEmpty ? nil : ListFormatter.localizedString(byJoining: Array(unique))
        }
        func jobs(_ person: [String: Any]) -> [String] {
            if let job = person["job"] as? String { return [job] }
            return ((person["jobs"] as? [[String: Any]]) ?? []).compactMap { $0["job"] as? String }
        }
        var parts: [String] = []
        if series, let creators = names((json["created_by"] as? [[String: Any]]) ?? []) {
            parts.append(String(localized: "Created by \(creators)"))
        } else if !series, let directors = names(crew.filter { jobs($0).contains("Director") }) {
            parts.append(String(localized: "Directed by \(directors)"))
        }
        if let music = names(crew.filter { jobs($0).contains("Original Music Composer") }) {
            parts.append(String(localized: "Music by \(music)"))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    // MARK: - TVmaze (series, no key)

    /// `exactly`: only a show of exactly that name (a live programme), not the search's best guess.
    private static func castFromTVmaze(name: String, year: String?, exactly: Bool = false) async -> [CastMember] {
        var search = URLComponents(string: "https://api.tvmaze.com/search/shows")!
        search.queryItems = [URLQueryItem(name: "q", value: name)]
        guard let url = search.url, let data = await EpisodeMetadata.fetch(url),
              let results = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        var shows = results.compactMap { $0["show"] as? [String: Any] }
        if exactly {
            shows = shows.filter { ($0["name"] as? String).map(EpisodeMetadata.key) == EpisodeMetadata.key(name) }
        }
        let show = shows.first { ($0["premiered"] as? String)?.hasPrefix(year ?? "-") == true } ?? shows.first
        guard let id = show?["id"] as? Int, let castURL = URL(string: "https://api.tvmaze.com/shows/\(id)/cast"),
              let castData = await EpisodeMetadata.fetch(castURL),
              let cast = try? JSONSerialization.jsonObject(with: castData) as? [[String: Any]] else { return [] }
        return cast.prefix(15).compactMap { entry in
            guard let person = entry["person"] as? [String: Any], let name = person["name"] as? String else { return nil }
            let character = (entry["character"] as? [String: Any])?["name"] as? String
            let photo = ((person["image"] as? [String: Any])?["medium"] as? String)
                .map { $0.replacingOccurrences(of: "http://", with: "https://") }
            return CastMember(id: "\(person["id"] ?? name)", name: name, role: character,
                              photoURL: photo.flatMap(URL.init(string:)))
        }
    }

    private actor Cache {
        private var entries: [String: TitleExtras] = [:]
        func get(_ id: String) -> TitleExtras? { entries[id] }
        func set(_ id: String, _ extras: TitleExtras) { entries[id] = extras }
    }
}
