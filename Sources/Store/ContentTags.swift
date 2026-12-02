import Foundation

/// Language and quality tags that providers put in category and channel names
/// ("FR | Sport", "|UK| BBC One FHD", "One Piece (VOSTFR)", "TF1 4K").
enum ContentTags {
    /// A tag found in the catalog, with how many items carry it.
    struct Option: Identifiable, Hashable {
        let tag: String
        let count: Int
        var id: String { tag }
    }

    /// Language tag: a leading country/language code ("FR | …", "[UK] …", "|AR| …", "DE: …"),
    /// else a French release tag anywhere in the name (VOSTFR, VFF, VFQ, MULTI…).
    static func language(of name: String) -> String? {
        if let match = name.firstMatch(of: leadingCode) {
            return String(match.1)
        }
        if let match = name.firstMatch(of: releaseTag) {
            let tag = match.1.uppercased()
            return tag.hasPrefix("MULTI") ? "MULTI" : tag
        }
        return nil
    }

    /// Quality tag of a channel name, normalized: 8K, 4K, FHD, HD, SD or HEVC.
    static func quality(of name: String) -> String? {
        let tokens = name.uppercased().split { !$0.isLetter && !$0.isNumber && $0 != "+" }.map(String.init)
        // Highest quality wins when a name carries several tags ("FHD HEVC").
        for (quality, aliases) in qualityAliases where tokens.contains(where: aliases.contains) {
            return quality
        }
        return nil
    }

    /// Whether a channel or list name marks a provider's test stream ("TEST 1", "FR | Test", "Tests HD"),
    /// the whole word only so "Testament" stays, or a section header posing as a channel
    /// ("--•★● FR | TNT FRANCE | FR ●★•--", "##### SPORTS #####").
    static func isTest(_ name: String) -> Bool {
        isSeparator(name)
            || name.uppercased().split { !$0.isLetter && !$0.isNumber }.contains { $0 == "TEST" || $0 == "TESTS" }
    }

    /// A name framed by decoration on both sides: "-•★● … ●★•-", "==== … ====", "▬▬ … ▬▬".
    /// Brackets, parentheses and "+" don't count, so "[FR] Canal+" or "(FR) TF1 (HD)" stay channels.
    static func isSeparator(_ name: String) -> Bool {
        // Providers' names often end with "\r" or invisible marks (zero-width space, BOM).
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
        func isDecoration(_ char: Character) -> Bool {
            !char.isLetter && !char.isNumber && !char.isWhitespace && !"[]()+".contains(char)
        }
        guard let first = trimmed.first, let last = trimmed.last,
              isDecoration(first), isDecoration(last) else { return false }
        return trimmed.contains { $0.isLetter }
    }

    /// Two or three capital letters opening the name, followed by a separator.
    private static let leadingCode = /^\s*[\[\(|]?\s*([A-Z]{2,3})\s*(?:[\]\)|:•]|\s-\s)/
    private static let releaseTag = /(?i)\b(VOSTFR|VOST|VFF|VFQ|VFI|VF|VO|MULTI(?:SUBS)?)\b/

    private static let qualityAliases: [(String, Set<String>)] = [
        ("8K", ["8K", "4320P"]),
        ("4K", ["4K", "UHD", "2160P"]),
        ("FHD", ["FHD", "1080P", "FULLHD"]),
        ("HD", ["HD", "HD+", "720P"]),
        ("SD", ["SD", "480P", "576P"]),
        ("HEVC", ["HEVC", "H265"]),
    ]

    /// `name` without each of `removals` (case-insensitive), then without the separators and spaces
    /// left at its ends: "FR | Sport" minus "FR" gives "Sport". The original name if nothing is left.
    /// Decoration providers put in list names: pipes, symbols (® © ★ ● ▬…) and enclosed letters
    /// ("ⓣⓥ", "🅵🆁"). "+" (Canal+) and other math signs stay.
    private static func isInvisible(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .format: return true
        case .control: return !scalar.properties.isWhitespace
        default: return false
        }
    }

    private static func isDecoration(_ scalar: Unicode.Scalar) -> Bool {
        if "|│┃‖¦".unicodeScalars.contains(scalar) { return true }
        switch scalar.value {
        case 0x2460...0x24FF, 0x1F100...0x1F1FF: return true  // Enclosed alphanumerics
        default: break
        }
        switch scalar.properties.generalCategory {
        case .otherSymbol, .modifierSymbol: return true
        default: return scalar.properties.isEmojiPresentation
        }
    }

    static func cleanedName(_ name: String, removing removals: [String]) -> String {
        var result = name
        for removal in removals where !removal.isEmpty {
            // Whole words only where the text starts / ends with a letter or digit: "FR" leaves "FRANCE" alone.
            let isWordy: (Character?) -> Bool = { $0?.isLetter == true || $0?.isNumber == true }
            let pattern = (isWordy(removal.first) ? "(?<![\\p{L}\\p{N}])" : "")
                + NSRegularExpression.escapedPattern(for: removal)
                + (isWordy(removal.last) ? "(?![\\p{L}\\p{N}])" : "")
            guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { continue }
            result = regex.stringByReplacingMatches(in: result, range: NSRange(result.startIndex..., in: result),
                                                    withTemplate: " ")
        }
        // Invisible marks (zero-width space, BOM, "\r") go too; tabs, no-break spaces and line breaks become plain spaces.
        var scalars = String.UnicodeScalarView()
        for scalar in result.unicodeScalars where !isDecoration(scalar) && !isInvisible(scalar) {
            scalars.append(scalar.properties.isWhitespace ? " " : scalar)
        }
        result = String(scalars)
        let edges = CharacterSet.whitespaces.union(CharacterSet(charactersIn: "-:•·/[]()"))
        result = result.trimmingCharacters(in: edges)
            .split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
        return result.isEmpty ? name : result
    }

    /// Distinct tags with their number of occurrences, most common first.
    static func options(_ tags: [String]) -> [Option] {
        var counts: [String: Int] = [:]
        for tag in tags {
            counts[tag, default: 0] += 1
        }
        return counts.map { Option(tag: $0.key, count: $0.value) }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.tag < $1.tag }
    }
}
