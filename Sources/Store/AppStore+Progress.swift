import Foundation

extension AppStore {
    /// Unfinished progress for a movie or an episode.
    func progress(for key: String) -> PlaybackProgress? {
        playbackProgress[key].flatMap { $0.isResumable ? $0 : nil }
    }

    /// Whether a movie or episode was watched to the end.
    func isWatched(_ key: String) -> Bool {
        playbackProgress[key]?.isFinished == true
    }

    /// The most recently watched, unfinished episode of a series.
    func latestEpisodeProgress(forSeries itemId: String) -> PlaybackProgress? {
        playbackProgress.values
            .filter { $0.itemId == itemId && $0.episodeId != nil && $0.isResumable }
            .max { $0.updatedAt < $1.updatedAt }
    }

    /// Started movies and series, most recent first (`kind` nil for both).
    func continueWatching(_ kind: MediaKind?) -> [ContinueWatchingEntry] {
        var seen: Set<String> = []
        // Item ids start with their provider's id: entries of other providers stay out.
        let providerPrefix = selectedProvider.map { "\($0.id)-" } ?? "\u{0}"
        return playbackProgress.values
            .filter(\.isResumable)
            .sorted { $0.updatedAt > $1.updatedAt }
            .compactMap { progress in
                // The loaded lists first; else the item saved with the progress, unless the filters hide it (a
                // hidden list's title stayed in Continue Watching, on Home and on Movies / Series › All).
                let saved = progress.item.flatMap { $0.id.hasPrefix(providerPrefix) && !isHidden($0) ? $0 : nil }
                guard let item = visibleItemsById[progress.itemId] ?? saved, kind == nil || item.kind == kind,
                      seen.insert(item.id).inserted else { return nil }
                return ContinueWatchingEntry(item: item, progress: progress)
            }
    }

    /// Hidden by the loaded lists' filters or, before those are in, by its own list being hidden.
    private func isHidden(_ item: MediaItem) -> Bool {
        hiddenItemIds.contains(item.id) || item.categoryIds.contains {
            hiddenCategories.contains(CategoryListOption.key(provider: selectedProvider?.id, kind: item.kind,
                                                             category: $0))
        }
    }

    /// Drops a movie or series (all its episodes) from Continue Watching, on every device: the entries stay,
    /// marked, so the iCloud merge doesn't bring them back. Playing it again starts a new entry.
    func removeFromContinueWatching(_ item: MediaItem) {
        let now = Date()
        for (key, entry) in playbackProgress where entry.itemId == item.id && entry.isResumable {
            var dismissed = entry
            dismissed.isDismissed = true
            dismissed.updatedAt = now
            playbackProgress[key] = dismissed
        }
        progressSync.save(Array(playbackProgress.values))
    }

    /// Saves where playback is; called periodically by the players and when they close.
    func recordProgress(_ context: PlaybackProgressContext, position: Double, duration: Double) {
        // Live streams and unknown durations have nothing to resume.
        guard !Demo.isOn, position.isFinite, duration.isFinite, duration > 60 else { return }
        let existing = playbackProgress[context.key]
        // Barely started: not worth a Continue Watching entry.
        guard position >= 10 || existing != nil else { return }
        playbackProgress[context.key] = PlaybackProgress(
            key: context.key,
            itemId: context.itemId,
            episodeId: context.episodeId,
            season: context.season,
            episode: context.episode,
            position: position,
            duration: duration,
            updatedAt: Date(),
            // The end credits count as watched (the next episode is offered then).
            isFinished: position / duration >= 0.95 || duration - position <= 30,
            item: context.item ?? existing?.item
        )
        playbackProgress = PlaybackProgress.pruned(playbackProgress)
        progressSync.save(Array(playbackProgress.values))
    }

    /// Keeps the selected provider's session alive during playback (see `IPTVClient.keepAlive`).
    func keepPlaybackAlive() async {
        guard let provider = selectedProvider else { return }
        await client(for: provider).keepAlive()
    }
}
