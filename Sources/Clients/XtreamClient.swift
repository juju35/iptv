import Foundation
import os

/// Xtream Codes client (player_api.php).
final class XtreamClient: IPTVClient {
    let provider: Provider
    private static let diagnostics = Logger(subsystem: "me.jstephan.iptv", category: "Series")

    /// Set once `get_simple_data_table` answers nothing: not asked again for this client. Locked: channels
    /// ask their guides at the same time.
    private let dayTableState = OSAllocatedUnfairLock(initialState: false)
    private var dayTableUnavailable: Bool { dayTableState.withLock { $0 } }

    init(provider: Provider) {
        self.provider = provider
    }

    // MARK: - Requests

    private func apiURL(action: String?, extra: [URLQueryItem] = []) throws -> URL {
        guard let base = provider.baseURL,
              var components = URLComponents(url: base.appendingPathComponent("player_api.php"),
                                             resolvingAgainstBaseURL: false) else {
            throw IPTVError.invalidURL
        }
        var items = [
            URLQueryItem(name: "username", value: provider.username),
            URLQueryItem(name: "password", value: provider.password)
        ]
        if let action { items.append(URLQueryItem(name: "action", value: action)) }
        items.append(contentsOf: extra)
        components.queryItems = items
        guard let url = components.url else { throw IPTVError.invalidURL }
        return url
    }

    private func fetchJSON(action: String?, extra: [URLQueryItem] = []) async throws -> Any {
        let url = try apiURL(action: action, extra: extra)
        let (data, response) = try await URLSession.iptv.data(from: url)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw IPTVError.badResponse(http.statusCode)
        }
        return try JSONSerialization.jsonObject(with: data)
    }

    // MARK: - IPTVClient

    func authenticate() async throws {
        let json = try await fetchJSON(action: nil)
        guard let dict = json as? [String: Any],
              let userInfo = dict["user_info"] as? [String: Any] else {
            throw IPTVError.decoding("user_info")
        }
        let auth = (userInfo["auth"] as? Int) ?? Int("\(userInfo["auth"] ?? "")") ?? 0
        guard auth == 1 else {
            let status = userInfo["status"] as? String ?? "unknown"
            throw IPTVError.authenticationFailed(status)
        }
        if let formats = userInfo["allowed_output_formats"] as? [String] {
            allowedOutputFormats = formats.map { $0.lowercased() }
        }
    }

    func accountInfo() async throws -> AccountInfo {
        guard let userInfo = (try await fetchJSON(action: nil) as? [String: Any])?["user_info"] as? [String: Any] else {
            throw IPTVError.decoding("user_info")
        }
        // `exp_date` is a Unix timestamp, or null / empty for accounts that never expire.
        let expiresAt = AccountInfo.date(from: userInfo["exp_date"].flatMap { $0 is NSNull ? nil : $0 })
        return AccountInfo(expiresAt: expiresAt, isUnlimited: expiresAt == nil,
                           maxConnections: Self.int(userInfo["max_connections"]))
    }

    /// Live output formats the panel allows for this account (e.g. ["m3u8", "ts"]).
    private var allowedOutputFormats: [String] = []

    func categories(for kind: MediaKind) async throws -> [ContentCategory] {
        let action: String
        switch kind {
        case .live: action = "get_live_categories"
        case .movie: action = "get_vod_categories"
        case .series: action = "get_series_categories"
        }
        guard let array = try await fetchJSON(action: action) as? [[String: Any]] else {
            throw IPTVError.decoding(action)
        }
        return array.compactMap { dict in
            guard let id = Self.string(dict["category_id"]),
                  let name = dict["category_name"] as? String else { return nil }
            return ContentCategory(id: id, name: name)
        }
    }

    func items(kind: MediaKind, categoryId: String?) async throws -> [MediaItem] {
        let action: String
        switch kind {
        case .live: action = "get_live_streams"
        case .movie: action = "get_vod_streams"
        case .series: action = "get_series"
        }
        var extra: [URLQueryItem] = []
        if let categoryId { extra.append(URLQueryItem(name: "category_id", value: categoryId)) }
        guard let array = try await fetchJSON(action: action, extra: extra) as? [[String: Any]] else {
            throw IPTVError.decoding(action)
        }
        return array.compactMap { dict in
            let idKey = kind == .series ? "series_id" : "stream_id"
            guard let rawId = Self.string(dict[idKey]),
                  let name = dict["name"] as? String else { return nil }
            let posterKey = kind == .series ? "cover" : "stream_icon"
            let poster = Self.imageURL(dict[posterKey])
            // Recent panels list every category in `category_ids` and may leave `category_id` empty.
            let categoryIds = ((dict["category_ids"] as? [Any]) ?? []).compactMap(Self.string)
            let categoryId = Self.string(dict["category_id"]) ?? categoryIds.first
            return MediaItem(
                id: "\(provider.id)-\(kind.rawValue)-\(rawId)",
                kind: kind,
                name: name,
                posterURL: poster,
                categoryId: categoryId,
                playbackRef: rawId,
                containerExtension: dict["container_extension"] as? String,
                rating: Self.double(dict["rating"] ?? dict["rating_5based"]),
                plot: Self.meaningful(dict["plot"]),
                year: Self.string(dict["year"] ?? dict["releaseDate"]),
                otherCategoryIds: categoryIds.filter { $0 != categoryId }.nilIfEmpty,
                epgChannelId: (dict["epg_channel_id"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            )
        }
    }

    /// `get_vod_streams` carries no summary: `get_vod_info` has it.
    func plot(for item: MediaItem) async throws -> String? {
        if let plot = item.plot, !plot.isEmpty { return plot }
        guard item.kind == .movie else { return nil }
        let json = try await fetchJSON(action: "get_vod_info",
                                       extra: [URLQueryItem(name: "vod_id", value: item.playbackRef)])
        let info = (json as? [String: Any])?["info"] as? [String: Any]
        return Self.summary(in: info)
    }

    private static func summary(in info: [String: Any]?) -> String? {
        meaningful(info?["plot"]) ?? meaningful(info?["description"])
    }

    /// The episode's own title: `info.name` / `info.title` when the panel has it, else what follows the
    /// episode number in `title` ("Lost in Space S03E01 (MULTi) - Three Little Birds" → "Three Little Birds"):
    /// what comes before it is the series' name, in whatever language. Nil when there's none.
    private static func episodeTitle(info: [String: Any]?, episode: [String: Any], series: String) -> String? {
        let seriesKey = normalizedSummary(series)
        let named = [info?["name"], info?["title"]].compactMap { $0 as? String }.map(withoutTags)
        if let title = named.first(where: { !$0.isEmpty && normalizedSummary($0) != seriesKey }) { return title }
        if let raw = episode["title"] as? String, let title = titleAfterNumber(raw),
           normalizedSummary(title) != seriesKey {
            return title
        }
        return nil
    }

    /// The text after "S01E03", "1x03" or "Episode 3", without release tags; nil when nothing is left.
    private static func titleAfterNumber(_ raw: String) -> String? {
        let markers = [#"(?i)\bS\d{1,2}\s*E\d{1,3}\b"#, #"(?i)\b\d{1,2}x\d{1,3}\b"#,
                       #"(?i)\b[ÉE]pisode\s*\d{1,3}\b"#]
        guard let marker = markers.lazy.compactMap({ raw.range(of: $0, options: .regularExpression) }).first
        else { return nil }
        let title = withoutTags(String(raw[marker.upperBound...]))
        return title.isEmpty ? nil : title
    }

    /// Without release tags ("(MULTi)", "[VOSTFR]", "|FR|", "1080p") and the separators around the rest.
    private static func withoutTags(_ text: String) -> String {
        let tags = #"(?i)[\(\[\|]\s*(multi|vostfr|vost|vf|vff|vfq|vfi|vo|french|truefrench|subfrench|fr|en|"#
            + #"eng|\d{3,4}p|hd|fhd|uhd|4k|hdr|x26[45]|hevc|web(-?dl)?|\d{4})\s*[\)\]\|]"#
        let separators = CharacterSet(charactersIn: " -–—:|·.,").union(.whitespacesAndNewlines)
        return text.replacingOccurrences(of: tags, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: separators)
    }

    /// The episode's own summary (`plot`, `overview` or `description`), unless it is the series' one.
    private static func episodeSummary(in info: [String: Any]?, episode: [String: Any],
                                       excluding seriesSummaries: Set<String>) -> String? {
        let candidates = [info?["plot"], info?["overview"], info?["description"], episode["plot"]]
        return candidates.compactMap(meaningful)
            .first { !seriesSummaries.contains(normalizedSummary($0)) }
    }

    /// The text, unless empty or one of the placeholders panels fill missing fields with ("n/A", "-"…).
    static func meaningful(_ value: Any?) -> String? {
        guard let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty
        else { return nil }
        let placeholders: Set<String> = ["n/a", "na", "n.a.", "none", "null", "nil", "-", "--", "0", "?",
                                         "no plot", "no description", "not available", "aucun", "aucune"]
        return placeholders.contains(text.lowercased()) ? nil : text
    }

    /// The artwork address, unless missing or a panel's "no image" placeholder (`…/not-found.jpg`).
    static func imageURL(_ value: Any?) -> URL? {
        guard let text = meaningful(value), let url = URL(string: text), url.host != nil else { return nil }
        let file = url.lastPathComponent.lowercased()
        let placeholders = ["not-found", "notfound", "no-image", "no_image", "noimage", "nopic", "no-poster",
                            "noposter", "default", "placeholder"]
        return placeholders.contains { file.hasPrefix($0) } ? nil : url
    }

    /// Compared without case, accents, spacing or punctuation: panels re-encode the same text.
    private static func normalizedSummary(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .unicodeScalars.filter(CharacterSet.alphanumerics.contains).map(String.init).joined()
    }

    func seriesDetail(for item: MediaItem) async throws -> SeriesDetail {
        let seriesQuery = [URLQueryItem(name: "series_id", value: item.playbackRef)]
        // TEMPORARY diagnostics (episode titles and summaries): the request, credentials included.
        if let url = try? apiURL(action: "get_series_info", extra: seriesQuery) {
            // Ready to paste in a terminal: the series' info and its first two episodes.
            let filter = #"{info: .info | {name, plot}, episodes: ((.episodes | if type == "object" then [.[]] "#
                + #"else . end)[0][0:2] | map({title, episode_num, info}))}"#
            let curl = "curl -s -A 'IPTV/1.0' '\(url.absoluteString)' | jq '\(filter)'"
            Self.diagnostics.notice("get_series_info \(item.name, privacy: .public):\n\(curl, privacy: .public)")
        }
        let json = try await fetchJSON(action: "get_series_info", extra: seriesQuery)
        guard let dict = json as? [String: Any] else {
            return SeriesDetail(item: item, seasons: [:])
        }
        // The series' own summary, when its list entry had none.
        var item = item
        let seriesPlot = Self.summary(in: dict["info"] as? [String: Any])
        if item.plot?.isEmpty ?? true { item.plot = seriesPlot }
        // Many panels copy the series' summary into every episode: that's not the episode's.
        // Panels also copy a season's overview into its episodes.
        let seasonOverviews = (dict["seasons"] as? [[String: Any]] ?? []).compactMap { $0["overview"] as? String }
        let seriesSummaries = Set(([seriesPlot, item.plot].compactMap { $0 } + seasonOverviews)
            .map(Self.normalizedSummary).filter { !$0.isEmpty })
        // Panels send `episodes` either as {"1": [...], "2": [...]} or as an array of season arrays.
        let groups: [(key: Int?, list: [[String: Any]])]
        if let byKey = dict["episodes"] as? [String: [[String: Any]]] {
            groups = byKey.map { (Int($0.key), $0.value) }
        } else if let byIndex = dict["episodes"] as? [[[String: Any]]] {
            groups = byIndex.map { (nil, $0) }
        } else {
            return SeriesDetail(item: item, seasons: [:])
        }

        var seasons: [Int: [Episode]] = [:]
        for group in groups {
            for (index, ep) in group.list.enumerated() {
                guard let id = Self.string(ep["id"]) else { continue }
                let info = ep["info"] as? [String: Any]
                // The episode's own `season` field is more reliable than the grouping key.
                let season = Self.int(ep["season"]) ?? group.key ?? 1
                let number = Self.int(ep["episode_num"]).flatMap { $0 > 0 ? $0 : nil } ?? index + 1
                let ownTitle = Self.episodeTitle(info: info, episode: ep, series: item.name)
                let episode = Episode(
                    id: id,
                    title: ownTitle ?? String(localized: "Episode \(number)"),
                    season: season,
                    episode: number,
                    plot: Self.episodeSummary(in: info, episode: ep, excluding: seriesSummaries),
                    posterURL: Self.imageURL(info?["movie_image"]),
                    playbackRef: id,
                    containerExtension: ep["container_extension"] as? String,
                    titleIsGeneric: ownTitle == nil
                )
                seasons[season, default: []].append(episode)
            }
        }
        for key in seasons.keys {
            seasons[key]?.sort { $0.episode < $1.episode }
        }
        // A summary several episodes share is the series' or a season's, not theirs.
        var counts: [String: Int] = [:]
        for episode in seasons.values.joined() {
            if let plot = episode.plot { counts[Self.normalizedSummary(plot), default: 0] += 1 }
        }
        seasons = seasons.mapValues { episodes in
            episodes.map { episode in
                guard let plot = episode.plot, counts[Self.normalizedSummary(plot), default: 0] > 1 else { return episode }
                return episode.withoutPlot
            }
        }
        return SeriesDetail(item: item, seasons: seasons)
    }

    func streamURL(kind: MediaKind, playbackRef: String, containerExtension: String?) async throws -> URL {
        guard let base = provider.baseURL else { throw IPTVError.invalidURL }
        let user = provider.username
        let pass = provider.password
        let path: String
        switch kind {
        case .live:
            // Prefer HLS (system player, AirPlay); fall back to raw TS for the VLC engine
            // when the account doesn't allow m3u8 output.
            let useHLS = allowedOutputFormats.isEmpty || allowedOutputFormats.contains("m3u8")
            path = "live/\(user)/\(pass)/\(playbackRef).\(useHLS ? "m3u8" : "ts")"
        case .movie:
            path = "movie/\(user)/\(pass)/\(playbackRef).\(containerExtension ?? "mp4")"
        case .series:
            path = "series/\(user)/\(pass)/\(playbackRef).\(containerExtension ?? "mp4")"
        }
        return base.appendingPathComponent(path)
    }

    func shortEPG(forChannelRef ref: String) async throws -> [EPGEntry] {
        let channel = URLQueryItem(name: "stream_id", value: ref)
        let upcoming = try await listings(action: "get_short_epg",
                                          extra: [channel, URLQueryItem(name: "limit", value: "10")])
        let now = Date()
        // No short guide: the provider has none for this channel, no need for the (big) day table; nor
        // when this panel's table came back empty before (some panels don't serve it).
        guard !upcoming.isEmpty, !dayTableUnavailable,
              !upcoming.contains(where: { $0.start <= now && now < $0.end }) else {
            return upcoming
        }
        // Many panels' short guide starts after the programme on now: the day's table has it.
        let table = (try? await listings(action: "get_simple_data_table", extra: [channel])) ?? []
        // A cancelled table request is not "no table": don't hand back an incomplete guide as an answer.
        try Task.checkCancellation()
        let window = now.addingTimeInterval(-6 * 3600)...now.addingTimeInterval(24 * 3600)
        if table.isEmpty { dayTableState.withLock { $0 = true } }
        let day = table.filter { $0.end > window.lowerBound && $0.start < window.upperBound }
        return day.isEmpty ? upcoming : day
    }

    /// `epg_listings` of a guide action, with base64 titles and summaries decoded.
    private func listings(action: String, extra: [URLQueryItem]) async throws -> [EPGEntry] {
        let json = try await fetchJSON(action: action, extra: extra)
        guard let dict = json as? [String: Any],
              let listings = dict["epg_listings"] as? [[String: Any]] else { return [] }
        return listings.compactMap { entry in
            guard let id = Self.string(entry["id"]),
                  let startTs = Self.double(entry["start_timestamp"]),
                  let endTs = Self.double(entry["stop_timestamp"]) else { return nil }
            return EPGEntry(
                id: id,
                title: Self.base64Decoded(entry["title"] as? String) ?? "—",
                start: Date(timeIntervalSince1970: startTs),
                end: Date(timeIntervalSince1970: endTs),
                description: Self.base64Decoded(entry["description"] as? String)
            )
        }
    }

    // MARK: - Helpers

    private static func string(_ value: Any?) -> String? {
        if let s = value as? String { return s }
        if let i = value as? Int { return String(i) }
        if let d = value as? Double { return String(Int(d)) }
        return nil
    }

    private static func int(_ value: Any?) -> Int? {
        if let i = value as? Int { return i }
        if let s = value as? String { return Int(s) }
        return nil
    }

    private static func double(_ value: Any?) -> Double? {
        if let d = value as? Double { return d }
        if let i = value as? Int { return Double(i) }
        if let s = value as? String { return Double(s) }
        return nil
    }

    private static func base64Decoded(_ string: String?) -> String? {
        guard let string else { return nil }
        if let data = Data(base64Encoded: string), let decoded = String(data: data, encoding: .utf8) {
            return decoded
        }
        return string
    }
}

// MARK: - Programme guide

extension XtreamClient {
    /// The panel's XMLTV guide (`xmltv.php`), matched to channels through their `epg_channel_id`.
    func fullEPG(for channels: [MediaItem]) async throws -> [String: [EPGEntry]] {
        guard let base = provider.baseURL,
              var components = URLComponents(url: base.appending(path: "xmltv.php"), resolvingAgainstBaseURL: false)
        else { throw IPTVError.invalidURL }
        components.queryItems = [URLQueryItem(name: "username", value: provider.username),
                                 URLQueryItem(name: "password", value: provider.password)]
        guard let url = components.url else { throw IPTVError.invalidURL }
        var request = URLRequest(url: url)
        request.timeoutInterval = 120
        let (data, response) = try await URLSession.iptv.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw IPTVError.badResponse(http.statusCode)
        }
        let window = EPGWindow.current
        let byGuideId = await Task.detached(priority: .utility) { XMLTVParser.parse(data, window: window) }.value
        // Panels often differ from their own list in case or surrounding spaces ("TF1.fr" / "tf1.fr ").
        let byKey = Dictionary(byGuideId.map { (Self.guideKey($0.key), $0.value) }, uniquingKeysWith: { lhs, _ in lhs })
        var guide: [String: [EPGEntry]] = [:]
        for channel in channels {
            guard let guideId = channel.epgChannelId,
                  let entries = byGuideId[guideId] ?? byKey[Self.guideKey(guideId)] else { continue }
            guide[channel.id] = entries
        }
        return guide
    }

    private static func guideKey(_ id: String) -> String {
        id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

private extension Array {
    var nilIfEmpty: Self? { isEmpty ? nil : self }
}
