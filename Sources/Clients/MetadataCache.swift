import CryptoKit
import Foundation

/// The answers of TMDB, TVmaze and the iTunes Store kept on the device for a week, so episode titles, trailers
/// and cast aren't asked again each time a detail opens. Its size is capped (Settings › Metadata cache, which also
/// shows what it takes and empties it): past the cap, the least recently used answers go first.
enum MetadataCache {
    static let limitKey = "metadataCacheLimitMB"
    static let defaultLimitMB = 100
    static let limitChoicesMB = [25, 50, 100, 250, 500]

    private static let lifetime: TimeInterval = 7 * 24 * 3600

    /// Caches/Metadata: the answers, and the episode catalogues built from them (`EpisodeMetadata`).
    static var directory: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Metadata", isDirectory: true)
    }

    private static var limitBytes: Int64 {
        let megabytes = UserDefaults.standard.object(forKey: limitKey) as? Int ?? defaultLimitMB
        return Int64(megabytes) * 1_000_000
    }

    /// A fresh answer for `url`, if one is kept.
    static func data(for url: URL) async -> Data? {
        guard let file = file(for: url) else { return nil }
        return await Task.detached(priority: .utility) {
            guard let values = try? file.resourceValues(forKeys: [.contentModificationDateKey]),
                  let saved = values.contentModificationDate, Date().timeIntervalSince(saved) < lifetime,
                  let data = try? Data(contentsOf: file) else { return nil }
            // Used: last to go when the cache is trimmed.
            try? (file as NSURL).setResourceValue(Date(), forKey: .contentAccessDateKey)
            return data
        }.value
    }

    static func store(_ data: Data, for url: URL) {
        guard let file = file(for: url), let directory else { return }
        Task.detached(priority: .utility) {
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                                     withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
            trim(directory)
        }
    }

    /// Bytes the cache takes on the device.
    static func size() async -> Int64 {
        guard let directory else { return 0 }
        return await Task.detached(priority: .utility) { files(in: directory).reduce(0) { $0 + $1.size } }.value
    }

    static func clear() async {
        guard let directory else { return }
        await Task.detached(priority: .utility) { try? FileManager.default.removeItem(at: directory) }.value
    }

    // MARK: - Files

    private static func file(for url: URL) -> URL? {
        let digest = SHA256.hash(data: Data(url.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory?.appendingPathComponent("answers", isDirectory: true).appendingPathComponent("\(digest).json")
    }

    private struct CachedFile {
        let url: URL
        let size: Int64
        let used: Date
    }

    private static func files(in directory: URL) -> [CachedFile] {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentAccessDateKey, .contentModificationDateKey, .isRegularFileKey]
        guard let enumerator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: keys)
        else { return [] }
        return enumerator.compactMap { item -> CachedFile? in
            guard let url = item as? URL, let values = try? url.resourceValues(forKeys: Set(keys)),
                  values.isRegularFile == true else { return nil }
            let used = max(values.contentAccessDate ?? .distantPast, values.contentModificationDate ?? .distantPast)
            return CachedFile(url: url, size: Int64(values.fileSize ?? 0), used: used)
        }
    }

    /// Past the cap: the least recently used files go, down to nine tenths of it.
    private static func trim(_ directory: URL) {
        let all = files(in: directory)
        var total = all.reduce(0) { $0 + $1.size }
        guard total > limitBytes else { return }
        for file in all.sorted(by: { $0.used < $1.used }) where total > limitBytes * 9 / 10 {
            try? FileManager.default.removeItem(at: file.url)
            total -= file.size
        }
    }
}
