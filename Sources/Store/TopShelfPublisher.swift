#if os(tvOS)
import Combine
import CryptoKit
import Foundation
import TVServices
import UIKit

/// Keeps the Top Shelf (the row above the Apple TV's apps when IPTV's icon is focused) showing Continue Watching:
/// the selected provider's started movies and series, most recent first.
@MainActor
final class TopShelfPublisher {
    static let shared = TopShelfPublisher()

    private static let limit = 12

    private var subscription: AnyCancellable?
    private var task: Task<Void, Never>?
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
        // A provider switch: its lists aren't in yet, the shelf keeps the last ones meanwhile.
        guard !store.isPreparing else { return }
        let started = store.continueWatching(nil).prefix(Self.limit).map { ($0.item, $0.progress) }
        task?.cancel()
        task = Task { [weak self] in
            let entries = await TopShelfImages.entries(for: started)
            guard !Task.isCancelled, let self else { return }
            let snapshot = TopShelfSnapshot(title: String(localized: "Continue Watching"), entries: entries)
            guard snapshot != self.published else { return }
            snapshot.save()
            self.published = snapshot
            TVTopShelfContentProvider.topShelfContentDidChange()
        }
    }
}

/// Copies of the posters in the App Group: the Top Shelf loads images itself, where a provider's plain-HTTP or
/// short-lived URLs may not load.
private enum TopShelfImages {
    private static var directory: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: TopShelfSnapshot.appGroup)?
            .appending(path: "Library/Caches/TopShelf", directoryHint: .isDirectory)
    }

    static func entries(for started: [(MediaItem, PlaybackProgress)]) async -> [TopShelfSnapshot.Entry] {
        var entries: [TopShelfSnapshot.Entry] = []
        var kept: Set<String> = []
        for (item, progress) in started {
            let copy = await localCopy(of: item.posterURL)
            if let copy { kept.insert(copy.lastPathComponent) }
            let title = progress.episodeLabel.map { "\(item.name) · \($0)" } ?? item.name
            entries.append(TopShelfSnapshot.Entry(itemId: item.id, title: title, imageURL: copy ?? item.posterURL,
                                                  // Rounded: a few seconds more aren't worth a new shelf.
                                                  progress: (progress.fraction * 100).rounded() / 100))
        }
        if !Task.isCancelled { removeAll(but: kept) }
        return entries
    }

    private static func localCopy(of url: URL?) async -> URL? {
        guard let url, let directory else { return nil }
        let name = SHA256.hash(data: Data(url.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined()
        let file = directory.appending(path: name)
        if FileManager.default.fileExists(atPath: file.path()) { return file }
        guard let (data, response) = try? await URLSession.shared.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200, UIImage(data: data) != nil else { return nil }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return (try? data.write(to: file, options: .atomic)) != nil ? file : nil
    }

    /// Posters of titles no longer on the shelf.
    private static func removeAll(but kept: Set<String>) {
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
}

extension AppStore {
    /// A Top Shelf link: switches to the title's provider if needed, then lets Home open it.
    func openTopShelfLink(_ url: URL) {
        guard let link = TopShelfSnapshot.parse(url) else { return }
        // Item ids start with their provider's id.
        if let provider = providers.first(where: { link.itemId.hasPrefix("\($0.id)-") }),
           provider.id != selectedProvider?.id {
            selectedProviderID = provider.id
        }
        topShelfRequest = TopShelfRequest(itemId: link.itemId, play: link.play)
        topShelfOpenings += 1
    }

    /// The pending Top Shelf title, once its provider's lists are on screen; nil until then.
    func takeTopShelfSelection() -> DetailSelection? {
        guard let request = topShelfRequest, !isPreparing,
              let provider = selectedProvider, request.itemId.hasPrefix("\(provider.id)-") else { return nil }
        let item = continueWatching(nil).first { $0.item.id == request.itemId }?.item ?? visibleItemsById[request.itemId]
        // Not found while the lists still load: wait for them.
        guard item != nil || !isLoading else { return nil }
        topShelfRequest = nil
        return item.map { DetailSelection(item: $0, autoplay: request.play) }
    }
}
#endif
