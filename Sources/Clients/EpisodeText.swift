import Foundation

/// Cleans the episode titles and summaries panels send (Xtream and Stalker alike): release tags, the series'
/// name or "S01E03" where the title should be, the series' or a season's summary copied into every episode.
/// What's left out is then looked up by `EpisodeMetadata`.
enum EpisodeText {
    /// For comparing texts: no case, accents, spaces or punctuation.
    static func normalized(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .unicodeScalars.filter(CharacterSet.alphanumerics.contains).map(String.init).joined()
    }

    /// The episode's own title in a name like "Lost in Space S03E01 (MULTi) - Three Little Birds", "Pilot" or
    /// "Episode 3": nil when it only holds the series' name and the episode number.
    static func title(fromName name: String?, series: String) -> String? {
        guard let name = XtreamClient.meaningful(name) else { return nil }
        let title = hasNumber(name) ? titleAfterNumber(name) : withoutTags(name)
        guard let title, !title.isEmpty, normalized(title) != normalized(series),
              title.rangeOfCharacter(from: .letters) != nil else { return nil }
        return title
    }

    /// The text after "S01E03", "1x03" or "Episode 3", without release tags; nil when nothing is left.
    static func titleAfterNumber(_ raw: String) -> String? {
        guard let marker = numberMarker(in: raw) else { return nil }
        let title = withoutTags(String(raw[marker.upperBound...]))
        return title.isEmpty ? nil : title
    }

    /// Without release tags ("(MULTi)", "[VOSTFR]", "|FR|", "1080p") and the separators around the rest.
    static func withoutTags(_ text: String) -> String {
        let tags = #"(?i)[\(\[\|]\s*(multi|vostfr|vost|vf|vff|vfq|vfi|vo|french|truefrench|subfrench|fr|en|"#
            + #"eng|\d{3,4}p|hd|fhd|uhd|4k|hdr|x26[45]|hevc|web(-?dl)?|\d{4})\s*[\)\]\|]"#
        let separators = CharacterSet(charactersIn: " -–—:|·.,").union(.whitespacesAndNewlines)
        return text.replacingOccurrences(of: tags, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: separators)
    }

    /// Without the summaries that aren't the episodes' own: one of `others` (the series', its seasons'), or one
    /// several episodes share.
    static func removingSharedPlots(_ seasons: [Int: [Episode]], others: [String?]) -> [Int: [Episode]] {
        let excluded = Set(others.compactMap { $0 }.map(normalized).filter { !$0.isEmpty })
        var counts: [String: Int] = [:]
        for episode in seasons.values.joined() {
            if let plot = episode.plot { counts[normalized(plot), default: 0] += 1 }
        }
        return seasons.mapValues { episodes in
            episodes.map { episode in
                guard let plot = episode.plot else { return episode }
                let key = normalized(plot)
                let shared = excluded.contains(key) || counts[key, default: 0] > 1
                return shared || XtreamClient.meaningful(plot) == nil ? episode.withoutPlot : episode
            }
        }
    }

    private static func hasNumber(_ text: String) -> Bool { numberMarker(in: text) != nil }

    private static func numberMarker(in text: String) -> Range<String.Index>? {
        let markers = [#"(?i)\bS\d{1,2}\s*E\d{1,3}\b"#, #"(?i)\b\d{1,2}x\d{1,3}\b"#,
                       #"(?i)\b[ÉE]pisode\s*\d{1,3}\b"#]
        return markers.lazy.compactMap { text.range(of: $0, options: .regularExpression) }.first
    }
}
