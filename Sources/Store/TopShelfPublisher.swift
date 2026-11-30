#if os(tvOS)
import Combine
import Foundation
import ImageIO
import TVServices
import UniformTypeIdentifiers

/// Keeps the Top Shelf (the row above the Apple TV's apps when IPTV's icon is focused) showing Continue Watching:
/// the selected provider's started movies and series, most recent first.
@MainActor
final class TopShelfPublisher {
    static let shared = TopShelfPublisher()

    private static let limit = 12
    /// Progress alone moves during playback: the shelf is told at most once in this time for it.
    private static let progressInterval: TimeInterval = 60

    private var subscription: AnyCancellable?
    private var task: Task<Void, Never>?
    private var announcement: Task<Void, Never>?
    private var lastAnnounced = Date.distantPast
    /// What the extension shows now: unchanged content isn't written nor announced again.
    private var published = TopShelfSnapshot.load()

    /// Follows the store from now on: progress, provider and lists.
    func start(with store: AppStore) {
        guard subscription == nil, !Demo.isOn else { return }
        // Players save their position every few seconds: one update once things settle.
        subscription = store.objectWillChange
            .debounce(for: .seconds(2), scheduler: RunLoop.main)
            .sink { [weak self, weak store] _ in
                guard let self, let store else { return }
                self.update(from: store)
            }
        update(from: store)
    }

    private func update(from store: AppStore) {
        // A provider switch: its lists aren't in yet, the shelf keeps the last ones meanwhile. No provider left:
        // an empty shelf (the static image).
        guard !store.isPreparing || store.providers.isEmpty else { return }
        let started = store.providers.isEmpty ? []
            : store.continueWatching(nil).prefix(Self.limit).map { ($0.item, $0.progress) }
        task?.cancel()
        task = Task { [weak self] in
            let (entries, files) = await TopShelfImages.entries(for: started)
            guard !Task.isCancelled, let self else { return }
            let snapshot = TopShelfSnapshot(title: String(localized: "Continue Watching"), entries: entries)
            if snapshot != self.published {
                let sameTitles = snapshot.titles == self.published?.titles
                snapshot.save()
                self.published = snapshot
                self.announce(soon: !sameTitles)
            }
            // Once the shelf no longer points at them.
            TopShelfImages.removeAll(but: files)
        }
    }

    /// Asks the system to load the shelf again: now when titles changed, else once `progressInterval` is over.
    private func announce(soon: Bool) {
        announcement?.cancel()
        let wait = soon ? 0 : max(0, Self.progressInterval - Date().timeIntervalSince(lastAnnounced))
        announcement = Task { [weak self] in
            if wait > 0 {
                try? await Task.sleep(for: .seconds(wait))
                guard !Task.isCancelled else { return }
            }
            self?.lastAnnounced = Date()
            TVTopShelfContentProvider.topShelfContentDidChange()
        }
    }
}

private extension TopShelfSnapshot {
    /// What's shown apart from the progress bars.
    var titles: [String] { entries.map { "\($0.itemId)|\($0.title)|\($0.imageURL?.absoluteString ?? "")" } }
}

/// Copies of the posters in the App Group, scaled down: the Top Shelf loads images itself, where a provider's
/// plain-HTTP or short-lived URLs may not load, and Apple TV's storage is short.
private enum TopShelfImages {
    /// Longest side: a 2:3 poster ends 600 × 900, enough for the shelf at 2x.
    private static let maxPixelSize = 900

    private static var directory: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: TopShelfSnapshot.appGroup)?
            .appending(path: "Library/Caches/TopShelf", directoryHint: .isDirectory)
    }

    /// The entries, and the file names of the posters they use.
    static func entries(for started: [(MediaItem, PlaybackProgress)]) async
        -> (entries: [TopShelfSnapshot.Entry], files: Set<String>) {
        var entries: [TopShelfSnapshot.Entry] = []
        var files: Set<String> = []
        for (item, progress) in started {
            let copy = await localCopy(of: item.posterURL)
            if let copy { files.insert(copy.lastPathComponent) }
            let title = progress.episodeLabel.map { "\(item.name) · \($0)" } ?? item.name
            entries.append(TopShelfSnapshot.Entry(itemId: item.id, title: title, imageURL: copy ?? item.posterURL,
                                                  // Rounded: a few seconds more aren't worth a new shelf.
                                                  progress: (progress.fraction * 100).rounded() / 100))
        }
        return (entries, files)
    }

    private static func localCopy(of url: URL?) async -> URL? {
        guard let url, let directory else { return nil }
        let file = directory.appending(path: fileName(for: url))
        if FileManager.default.fileExists(atPath: file.path()) { return file }
        guard let (data, response) = try? await URLSession.shared.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200, let scaled = scaledJPEG(data) else { return nil }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return (try? scaled.write(to: file, options: .atomic)) != nil ? file : nil
    }

    /// A stable name per poster URL (FNV-1a hash).
    private static func fileName(for url: URL) -> String {
        let hash = url.absoluteString.utf8.reduce(UInt64(0xcbf2_9ce4_8422_2325)) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }
        return String(hash, radix: 16) + ".jpg"
    }

    /// The image no larger than `maxPixelSize`, as a JPEG; nil when it isn't an image.
    private static func scaledJPEG(_ data: Data) -> Data? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, image,
                                   [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }

    /// Posters of titles no longer on the shelf.
    static func removeAll(but kept: Set<String>) {
        guard let directory,
              let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        else { return }
        for file in files where !kept.contains(file.lastPathComponent) {
            try? FileManager.default.removeItem(at: file)
        }
    }
}

/// A title picked on the Top Shelf, opened by Home once the provider's lists are in.
struct TopShelfRequest: Equatable {
    let itemId: String
    let play: Bool
    /// Its provider wasn't the selected one: wait for the switch's splash to come and go.
    var awaitsSwitch: Bool
}

extension AppStore {
    /// A Top Shelf link: switches to the title's provider if needed, then lets Home open it. Links of a provider
    /// since removed are ignored.
    func openTopShelfLink(_ url: URL) {
        guard let link = TopShelfSnapshot.parse(url),
              // Item ids start with their provider's id.
              let provider = providers.first(where: { link.itemId.hasPrefix("\($0.id)-") }) else {
            topShelfRequest = nil
            return
        }
        let switches = provider.id != selectedProvider?.id
        topShelfRequest = TopShelfRequest(itemId: link.itemId, play: link.play, awaitsSwitch: switches)
        if switches { selectedProviderID = provider.id }
        topShelfOpenings += 1
    }

    /// The pending Top Shelf title, once its provider's lists are on screen; nil until then. Only Continue
    /// Watching titles open: other apps can send these links too.
    func takeTopShelfSelection() -> DetailSelection? {
        guard var request = topShelfRequest else { return nil }
        if request.awaitsSwitch {
            // The switch's splash is up: from now on, its end means the new lists are in.
            if isPreparing {
                request.awaitsSwitch = false
                topShelfRequest = request
            }
            return nil
        }
        guard !isPreparing, let provider = selectedProvider, request.itemId.hasPrefix("\(provider.id)-") else {
            return nil
        }
        let item = continueWatching(nil).first { $0.item.id == request.itemId }?.item
        // Not found while the lists still load: wait for them.
        guard item != nil || !isLoading else { return nil }
        topShelfRequest = nil
        return item.map { DetailSelection(item: $0, autoplay: request.play) }
    }
}
#endif
