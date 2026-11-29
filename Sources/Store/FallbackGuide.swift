import Compression
import Foundation

/// A public XMLTV guide used to fill what the provider's guides leave out (providers often stop listing
/// a programme some time after it starts): never in place of the provider's own programmes. Kept per
/// device; the French guides of xmltvfr.fr (XML-TV-Fr) by default.
enum FallbackGuideSource: String, CaseIterable, Identifiable {
    case off
    case complete
    case france
    case tnt
    case custom

    static let key = "fallbackGuideSource"
    static let customKey = "fallbackGuideCustomURL"

    var id: String { rawValue }

    static var current: FallbackGuideSource {
        UserDefaults.standard.string(forKey: key).flatMap(FallbackGuideSource.init(rawValue:)) ?? .complete
    }

    var label: LocalizedStringResource {
        switch self {
        case .off: "Off"
        case .complete: "xmltvfr.fr · Complete (about 780 channels)"
        case .france: "xmltvfr.fr · France (about 400 channels)"
        case .tnt: "xmltvfr.fr · TNT"
        case .custom: "Custom XMLTV address"
        }
    }

    /// Addresses to try in order, compressed first: the site asks for the compressed files (its bandwidth
    /// is what keeps it free).
    var urls: [URL] {
        let base = "https://xmltvfr.fr/xmltv/"
        let names: [String]
        switch self {
        case .off: return []
        case .complete: names = ["xmltv"]
        case .france: names = ["xmltv_fr"]
        case .tnt: names = ["xmltv_tnt"]
        case .custom:
            let text = UserDefaults.standard.string(forKey: Self.customKey) ?? ""
            return URL(string: text.trimmingCharacters(in: .whitespaces)).map { [$0] } ?? []
        }
        return names.flatMap { name in
            ["\(name).xz", "\(name).xml.xz", "\(name).xml.gz", "\(name).gz"].compactMap { URL(string: base + $0) }
        }
    }
}

/// Downloads, unpacks and reads the fallback guide for a provider's channels.
enum FallbackGuide {
    /// How long a downloaded guide is used (the sources are regenerated once a day).
    static let lifetime: TimeInterval = 12 * 3600

    /// Programmes by `MediaItem.id` of `channels`, from the cache while it's fresh; nil when the source is
    /// off or unreachable.
    static func load(for channels: [MediaItem], providerID: UUID, force: Bool = false) async
        -> [String: [EPGEntry]]? {
        let source = FallbackGuideSource.current
        guard source != .off, !channels.isEmpty else { return nil }
        let cacheKey = "\(providerID.uuidString)-\(source.rawValue)-\(stableHash(source.urls.first?.absoluteString ?? ""))"
        if !force, let cached = await Cache.load(key: cacheKey), Date().timeIntervalSince(cached.savedAt) < lifetime {
            return cached.guide
        }
        let wanted = channels.map { FallbackParser.Channel(id: $0.id, guideId: $0.epgChannelId, name: $0.name) }
        let guide: [String: [EPGEntry]]? = await Task.detached(priority: .utility) {
            guard let file = await download(source) else { return nil }
            defer { try? FileManager.default.removeItem(at: file) }
            return FallbackParser.parse(file: file, channels: wanted,
                                        window: Date().addingTimeInterval(-6 * 3600)...Date().addingTimeInterval(36 * 3600))
        }.value
        // An empty result (no channel of this provider in the guide) is kept too: not downloaded again for 12 h.
        if let guide { Cache.save(guide, key: cacheKey) }
        return guide
    }

    /// FNV-1a: the same across launches (`hashValue` isn't), to name the cache of a custom address.
    private static func stableHash(_ text: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100_0000_01b3 }
        return String(hash, radix: 36)
    }

    /// The guide unpacked into a temporary XML file (`.xz`, `.gz` or plain XML, told by its first bytes).
    private static func download(_ source: FallbackGuideSource) async -> URL? {
        for url in source.urls {
            guard let (file, response) = try? await URLSession.iptv.download(from: url),
                  (response as? HTTPURLResponse)?.statusCode == 200 else { continue }
            defer { try? FileManager.default.removeItem(at: file) }
            let output = FileManager.default.temporaryDirectory.appendingPathComponent("fallback-\(UUID().uuidString).xml")
            if unpack(file, to: output) { return output }
            try? FileManager.default.removeItem(at: output)
        }
        return nil
    }

    private static func unpack(_ input: URL, to output: URL) -> Bool {
        guard let reader = try? FileHandle(forReadingFrom: input) else { return false }
        defer { try? reader.close() }
        guard FileManager.default.createFile(atPath: output.path, contents: nil),
              let writer = try? FileHandle(forWritingTo: output) else { return false }
        defer { try? writer.close() }
        let head = (try? reader.read(upToCount: 10)) ?? Data()
        let magic = [UInt8](head)
        do {
            if magic.starts(with: [0xFD, 0x37, 0x7A, 0x58, 0x5A, 0x00]) {
                try reader.seek(toOffset: 0)
                return try decompress(reader, into: writer, algorithm: .lzma)
            } else if magic.starts(with: [0x1F, 0x8B]) {
                try reader.seek(toOffset: gzipHeaderLength(reader, flags: magic.count > 3 ? magic[3] : 0))
                return try decompress(reader, into: writer, algorithm: .zlib)
            } else if let start = String(data: head, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
                      start.hasPrefix("<?xml") || start.hasPrefix("<tv") {
                try reader.seek(toOffset: 0)
                while let chunk = try reader.read(upToCount: 1 << 20), !chunk.isEmpty { writer.write(chunk) }
                return true
            } else {
                // An error page served for an address this source doesn't have: try the next one.
                return false
            }
        } catch {
            // A gzip member ends with a checksum the raw deflate stream doesn't expect: what was unpacked
            // before that is the guide.
            let size = (try? FileManager.default.attributesOfItem(atPath: output.path)[.size] as? Int) ?? 0
            return size > 0
        }
    }

    /// Streams `reader` through the decompressor into `writer`, a megabyte at a time.
    private static func decompress(_ reader: FileHandle, into writer: FileHandle, algorithm: Algorithm) throws -> Bool {
        let filter = try OutputFilter(.decompress, using: algorithm) { data in
            if let data { writer.write(data) }
        }
        while let chunk = try reader.read(upToCount: 1 << 20), !chunk.isEmpty {
            try filter.write(chunk)
        }
        try filter.finalize()
        return true
    }

    /// Where a gzip member's deflate data starts: the fixed header, then the optional fields its flags announce.
    private static func gzipHeaderLength(_ reader: FileHandle, flags: UInt8) throws -> UInt64 {
        var offset: UInt64 = 10
        try reader.seek(toOffset: offset)
        if flags & 0x04 != 0, let extra = try reader.read(upToCount: 2), extra.count == 2 {
            offset += 2 + UInt64(extra[extra.startIndex]) + UInt64(extra[extra.startIndex + 1]) << 8
        }
        for flag: UInt8 in [0x08, 0x10] where flags & flag != 0 {
            // A zero-terminated name or comment.
            try reader.seek(toOffset: offset)
            while let byte = try reader.read(upToCount: 1), let value = byte.first {
                offset += 1
                if value == 0 { break }
            }
        }
        if flags & 0x02 != 0 { offset += 2 }
        return offset
    }

    /// The parsed result per provider and source, in Caches/EPGFallback.
    private enum Cache {
        struct Entry: Codable {
            let savedAt: Date
            let guide: [String: [EPGEntry]]
        }

        private static var directory: URL? {
            FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
                .appendingPathComponent("EPGFallback", isDirectory: true)
        }

        static func load(key: String) async -> Entry? {
            guard let url = directory?.appendingPathComponent("\(key).json") else { return nil }
            return await Task.detached(priority: .userInitiated) {
                guard let data = try? Data(contentsOf: url) else { return nil }
                return try? JSONDecoder().decode(Entry.self, from: data)
            }.value
        }

        static func save(_ guide: [String: [EPGEntry]], key: String) {
            guard let directory else { return }
            Task.detached(priority: .utility) {
                try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                guard let data = try? JSONEncoder().encode(Entry(savedAt: Date(), guide: guide)) else { return }
                try? data.write(to: directory.appendingPathComponent("\(key).json"), options: .atomic)
            }
        }
    }
}

/// Reads an XMLTV file as a stream (the complete guide is over 100 MB unpacked): the channel list first,
/// to match the provider's channels by guide id or by name, then only those channels' programmes.
private final class FallbackParser: NSObject, XMLParserDelegate {
    struct Channel: Sendable {
        let id: String
        let guideId: String?
        let name: String
    }

    private struct Programme {
        let channel: String
        let start: Date
        let stop: Date
    }

    private let channels: [Channel]
    private let window: ClosedRange<Date>
    /// XMLTV channel id → its names, as read.
    private var guideNames: [String: [String]] = [:]
    /// XMLTV channel id → the provider's `MediaItem.id`s it stands for; built at the first programme.
    private var matches: [String: [String]]?
    private(set) var programmes: [String: [EPGEntry]] = [:]

    private var channelId: String?
    private var programme: Programme?
    private var title = ""
    private var desc = ""
    private var text = ""
    private var count = 0

    init(channels: [Channel], window: ClosedRange<Date>) {
        self.channels = channels
        self.window = window
    }

    static func parse(file: URL, channels: [Channel], window: ClosedRange<Date>) -> [String: [EPGEntry]] {
        guard let stream = InputStream(url: file) else { return [:] }
        let delegate = FallbackParser(channels: channels, window: window)
        let parser = XMLParser(stream: stream)
        parser.delegate = delegate
        parser.parse()
        return delegate.programmes.mapValues { $0.sorted { $0.start < $1.start } }
    }

    /// Countries whose channels the French guides can describe.
    private static let frenchSpeaking: Set<String> = ["fr", "be", "ch", "lu", "mc", "ca", "qc"]

    /// The country tag a provider puts before a channel's name ("FR | TF1", "UK: BBC One"), if any.
    static func countryPrefix(_ name: String) -> String? {
        let separator = name.firstIndex { $0 == "|" || $0 == ":" }
        guard let separator else { return nil }
        let tag = name[..<separator].trimmingCharacters(in: .whitespaces).lowercased()
        return (2...3).contains(tag.count) && tag.allSatisfy(\.isLetter) ? tag : nil
    }

    /// "FR | TF1 FHD", "TF1", "TF1.fr" → "tf1": no country prefix, quality tag, domain, accent or punctuation.
    static func key(_ name: String) -> String {
        var text = name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
        if let separator = text.firstIndex(where: { $0 == "|" || $0 == ":" }), countryPrefix(name) != nil {
            text = String(text[text.index(after: separator)...])
        }
        for suffix in [".fr", ".be", ".ch", ".ca", ".lu", ".mc"] where text.hasSuffix(suffix) {
            text = String(text.dropLast(suffix.count))
        }
        let noise: Set<String> = ["uhd", "fhd", "hd", "sd", "4k", "8k", "hevc", "h265", "h264", "50fps", "60fps",
                                  "hdr", "backup", "raw", "fr", "france"]
        let words = text.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let kept = words.enumerated().filter { index, word in
            // "France" is noise as a prefix tag, not in "France 2".
            !(noise.contains(word) && (word != "france" || index == words.count - 1 && words.count > 1))
        }.map(\.element)
        return kept.joined()
    }

    private func buildMatches() -> [String: [String]] {
        var byKey: [String: String] = [:]
        var byId: [String: String] = [:]
        for (guideId, names) in guideNames {
            byId[guideId.lowercased()] = guideId
            for name in names + [guideId] where byKey[Self.key(name)] == nil { byKey[Self.key(name)] = guideId }
        }
        var matches: [String: [String]] = [:]
        byKey[""] = nil
        for channel in channels {
            let key = Self.key(channel.name)
            // By name only for channels of French-speaking countries (or without a country tag): a German
            // "RTL" isn't the guide's RTL.
            let nameMatches = Self.countryPrefix(channel.name).map(Self.frenchSpeaking.contains) ?? true
            let byName = nameMatches && !key.isEmpty ? byKey[key] : nil
            let guideId = channel.guideId.flatMap { byId[$0.lowercased()] } ?? byName
            if let guideId { matches[guideId, default: []].append(channel.id) }
        }
        return matches
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        switch elementName {
        case "channel":
            channelId = attributeDict["id"]
        case "programme":
            if matches == nil { matches = buildMatches() }
            programme = nil
            guard let channel = attributeDict["channel"], matches?[channel] != nil,
                  let start = XMLTVParser.date(attributeDict["start"]),
                  let stop = XMLTVParser.date(attributeDict["stop"]),
                  stop > window.lowerBound, start < window.upperBound else { return }
            programme = Programme(channel: channel, start: start, stop: stop)
            title = ""
            desc = ""
        case "display-name", "title", "desc":
            text = ""
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        text += string
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?) {
        switch elementName {
        case "display-name":
            if let channelId { guideNames[channelId, default: []].append(text.trimmingCharacters(in: .whitespaces)) }
        case "channel":
            channelId = nil
        case "title" where programme != nil && title.isEmpty:
            title = text.trimmingCharacters(in: .whitespacesAndNewlines)
        case "desc" where programme != nil && desc.isEmpty:
            desc = text.trimmingCharacters(in: .whitespacesAndNewlines)
        case "programme":
            guard let programme, let ids = matches?[programme.channel] else { return }
            count += 1
            for id in ids {
                programmes[id, default: []].append(EPGEntry(
                    id: "fallback-\(count)", title: title.isEmpty ? "—" : title, start: programme.start,
                    end: programme.stop, description: desc.isEmpty ? nil : desc))
            }
            self.programme = nil
        default:
            break
        }
        text = ""
    }
}
