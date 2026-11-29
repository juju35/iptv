import SwiftUI

/// Detail sheet: artwork, metadata, play button, episodes for series, EPG for live.
/// On Apple TV a full screen instead: artwork behind, title and actions low on the left, episodes below.
struct MediaDetailView: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var guide: EPGStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.presentPlayer) private var presentPlayer
    let item: MediaItem
    /// Starts the title as soon as the sheet opens (Home's banner Play): resume, else the first episode.
    var autoplay = false

    @State private var detail: SeriesDetail?
    /// Fetched when the list didn't carry it (Xtream movies, some series).
    @State private var loadedPlot: String?
    @State private var selectedSeason: Int?
    /// What's on the channel and next, from the shared guide.
    private var epg: [EPGEntry] { item.kind == .live ? guide.schedule(for: item) : [] }
    @State private var playback: PlaybackRequest?
    @State private var loadError: String?
    @State private var isResolving = false

    var body: some View {
        #if os(tvOS)
        tvBody
            .task { await loadDetails() }
            .task(id: detail != nil) { startIfAutoplay() }
            .fullScreenCover(item: $playback) { request in
                PlayerView(request: request)
            }
        #else
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    DetailBackdrop(item: item)
                    VStack(alignment: .leading, spacing: 14) {
                        DetailHeader(item: item)
                        HStack(alignment: .top, spacing: 8) {
                            VStack(spacing: 8) {
                                primaryActions
                                if item.kind == .series {
                                    seriesPlayAction
                                }
                            }
                            DetailMyListButton(item: item)
                        }
                        if let plot = displayedPlot {
                            Text(plot)
                                .font(.subheadline)
                                .foregroundStyle(.white.opacity(0.85))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if let loadError {
                            Label(loadError, systemImage: "exclamationmark.triangle")
                                .foregroundStyle(.orange)
                        }
                        if item.kind == .live, !epg.isEmpty {
                            epgSection
                        }
                        if item.kind == .series {
                            seasonEpisodes
                                .padding(.top, 8)
                        }
                    }
                    .padding(.horizontal)
                    .padding(.bottom, 30)
                    // Up into the artwork's fade.
                    .offset(y: -Self.titleOverlap)
                    .padding(.bottom, -Self.titleOverlap)
                }
            }
            .background(Theme.background.ignoresSafeArea())
            #if os(iOS)
            .ignoresSafeArea(edges: .top)
            .toolbarBackground(.hidden, for: .navigationBar)
            #endif
            .toolbar {
                ToolbarItem(placement: Self.closePlacement) {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(width: 30, height: 30)
                            .background(.black.opacity(0.6), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close")
                }
            }
            .task { await loadDetails() }
            .task(id: detail != nil) { startIfAutoplay() }
            .fullScreenCoverCompat(item: $playback) { request in
                PlayerView(request: request)
            }
        }
        .preferredColorScheme(.dark)
        #if os(macOS)
        .frame(minWidth: 560, idealWidth: 640, minHeight: 640, idealHeight: 760)
        #endif
        #endif
    }

    /// Watch Live, Play / Resume + Start Over; a series' play button comes with its episodes.
    @ViewBuilder
    private var primaryActions: some View {
        switch item.kind {
        case .live:
            playButton(label: "Watch Live") {
                play(ref: item.playbackRef, ext: item.containerExtension)
            }
        case .movie:
            movieButtons
        case .series:
            EmptyView()
        }
    }

    // MARK: - Sections

    #if !os(tvOS)
    private static let titleOverlap: CGFloat = 40
    /// Top right on iPhone and iPad; where the system puts it on the Mac.
    #if os(iOS)
    private static let closePlacement = ToolbarItemPlacement.topBarTrailing
    #else
    private static let closePlacement = ToolbarItemPlacement.cancellationAction
    #endif
    #endif

    #if os(tvOS)
    /// Channels have favorites; movies and series go to My List.
    private var favoriteButton: some View {
        let isFavorite = store.isFavorite(item)
        return Button {
            store.toggleFavorite(item)
        } label: {
            Group {
                if item.kind == .live {
                    Label(isFavorite ? "In Favorites" : "Add to Favorites", systemImage: isFavorite ? "heart.fill" : "heart")
                } else {
                    Label(isFavorite ? "In My List" : "Add to My List", systemImage: isFavorite ? "checkmark" : "plus")
                }
            }
            .font(.subheadline.weight(.semibold))
        }
        .buttonStyle(.bordered)
    }
    #endif

    /// Play, or Resume + Start Over when the movie was started.
    @ViewBuilder
    private var movieButtons: some View {
        let context = PlaybackProgressContext.movie(item)
        if let saved = store.progress(for: context.key) {
            playButton(label: "Resume from \(Self.timeText(saved.position))") {
                play(ref: item.playbackRef, ext: item.containerExtension, progress: context,
                     from: saved.position)
            }
            startOverButton {
                play(ref: item.playbackRef, ext: item.containerExtension, progress: context)
            }
        } else {
            playButton(label: "Play") {
                play(ref: item.playbackRef, ext: item.containerExtension, progress: context)
            }
        }
    }

    private func startOverButton(action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label("Start Over", systemImage: "arrow.counterclockwise")
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: Self.actionMaxWidth)
                .padding(.vertical, 6)
        }
        .secondaryActionStyle()
        .disabled(isResolving)
    }

    /// Full-width actions in the sheet; side by side, at their own size, on Apple TV.
    #if os(tvOS)
    private static let actionMaxWidth: CGFloat? = nil
    #else
    private static let actionMaxWidth: CGFloat? = .infinity
    #endif

    /// "1:02:03" or "12:34".
    private static func timeText(_ seconds: Double) -> String {
        let total = Int(seconds)
        let (hours, minutes, secs) = (total / 3600, total / 60 % 60, total % 60)
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, secs)
            : String(format: "%d:%02d", minutes, secs)
    }

    private func playButton(label: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                if isResolving {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "play.fill")
                }
                Text(isResolving ? "Loading…" : label)
            }
            .font(.headline)
            .frame(maxWidth: Self.actionMaxWidth)
            .padding(.vertical, 10)
        }
        .primaryActionStyle()
        .disabled(isResolving)
    }

    private var epgSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Program Guide").font(.headline)
            ForEach(epg.prefix(6)) { entry in
                HStack(alignment: .top) {
                    Text(entry.start, style: .time)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Theme.textSecondary)
                        .frame(width: 54, alignment: .leading)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.title).font(.subheadline)
                        if let desc = entry.description, !desc.isEmpty {
                            Text(desc).font(.caption)
                                .foregroundStyle(Theme.textSecondary)
                                .lineLimit(2)
                        }
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    /// The season shown: picked by the user, else the one being watched, else the first.
    private func shownSeason(in detail: SeriesDetail) -> Int? {
        guard let first = detail.seasons.keys.min() else { return nil }
        return selectedSeason ?? resumedEpisode(in: detail)?.episode.season ?? first
    }

    /// Resume the episode being watched, else play the first one of the season shown.
    @ViewBuilder
    private var seriesPlayAction: some View {
        if let detail, let season = shownSeason(in: detail) {
            if let resumed = resumedEpisode(in: detail) {
                let position = Self.timeText(resumed.progress.position)
                playButton(label: "Resume S\(resumed.episode.season) E\(resumed.episode.episode) · \(position)") {
                    playEpisode(resumed.episode)
                }
            } else if let first = detail.seasons[season]?.first {
                playButton(label: "Play S\(season) E\(first.episode)") {
                    playEpisode(first)
                }
            }
        } else if detail != nil {
            playButton(label: "Play") {
                play(ref: item.playbackRef, ext: item.containerExtension)
            }
        }
    }

    @ViewBuilder
    private var seasonEpisodes: some View {
        if let detail, let season = shownSeason(in: detail) {
            SeasonEpisodesView(
                detail: detail,
                season: Binding(get: { season }, set: { selectedSeason = $0 }),
                fallbackArtwork: item.posterURL,
                progress: { store.progress(for: PlaybackProgressContext.episode($0, of: item).key)?.fraction },
                isWatched: { store.isWatched(PlaybackProgressContext.episode($0, of: item).key) },
                onPlay: playEpisode
            )
        } else if detail == nil {
            ProgressView().frame(maxWidth: .infinity)
        }
    }
}

// MARK: - Actions

extension MediaDetailView {
    /// The list's summary, else the one fetched with the details.
    var displayedPlot: String? {
        [item.plot, detail?.item.plot, loadedPlot].compactMap { $0 }.first { !$0.isEmpty }
    }

    private func loadDetails() async {
        guard let provider = store.selectedProvider else { return }
        let client = store.client(for: provider)
        if item.kind == .series, let loaded = try? await client.seriesDetail(for: item) {
            // Titles and summaries the panel left out, from TMDB / public catalogues. The episodes wait for them
            // so their titles don't change under the user's eyes, unless that takes long: then the panel's come
            // first and the found ones replace them.
            let completion = Task { await EpisodeMetadata.complete(loaded) }
            let fallback = Task {
                try? await Task.sleep(for: .seconds(4))
                if !Task.isCancelled, detail == nil { detail = loaded }
            }
            let completed = await completion.value
            fallback.cancel()
            guard !Task.isCancelled else { return }
            detail = completed
        }
        if item.kind == .movie, item.plot?.isEmpty ?? true {
            loadedPlot = try? await client.plot(for: item)
        }
        if item.kind == .live {
            await guide.loadShortIfNeeded(for: item)
        }
    }

    /// Home's banner Play: the main action once the details it needs are in (a series' episodes).
    private func startIfAutoplay() {
        guard autoplay, playback == nil, !isResolving else { return }
        switch item.kind {
        case .live:
            play(ref: item.playbackRef, ext: item.containerExtension)
        case .movie:
            let context = PlaybackProgressContext.movie(item)
            play(ref: item.playbackRef, ext: item.containerExtension, progress: context,
                 from: store.progress(for: context.key)?.position ?? 0)
        case .series:
            guard let detail else { return }
            if let resumed = resumedEpisode(in: detail) {
                playEpisode(resumed.episode)
            } else if let season = detail.seasons.keys.min(), let first = detail.seasons[season]?.first {
                playEpisode(first)
            }
        }
    }

    /// The most recently watched, unfinished episode, if it is still in the series.
    private func resumedEpisode(in detail: SeriesDetail) -> (episode: Episode, progress: PlaybackProgress)? {
        guard let saved = store.latestEpisodeProgress(forSeries: item.id),
              let episode = detail.seasons.values.joined().first(where: { $0.id == saved.episodeId }) else {
            return nil
        }
        return (episode, saved)
    }

    /// Plays an episode, resuming where it was left.
    private func playEpisode(_ episode: Episode) {
        let context = PlaybackProgressContext.episode(episode, of: item)
        play(ref: episode.playbackRef, ext: episode.containerExtension, progress: context,
             from: store.progress(for: context.key)?.position ?? 0, artwork: episode.posterURL,
             subtitle: String(localized: "S\(episode.season) E\(episode.episode) · \(episode.title)"),
             summary: episode.plot)
    }

    private func play(ref: String, ext: String?, progress: PlaybackProgressContext? = nil, from start: Double = 0,
                      artwork: URL? = nil, subtitle: String? = nil, summary: String? = nil) {
        guard !isResolving else { return }
        isResolving = true
        loadError = nil
        // Stay on the main actor: `playback` and `loadError` drive the UI.
        Task { @MainActor in
            defer { isResolving = false }
            do {
                var request = try await store.playbackRequest(for: item, ref: ref, containerExtension: ext,
                                                              progress: progress, from: start)
                if let artwork, artwork != request.artworkURL {
                    request.fallbackArtworkURL = request.artworkURL
                    request.artworkURL = artwork
                }
                request.subtitle = subtitle
                // The episode's own summary, else the movie's or series' one.
                if let summary { request.summary = summary } else if let plot = displayedPlot { request.summary = plot }
                if item.kind == .live {
                    // Zap through the channel's list.
                    request.channelList = store.liveItems.filter { channel in
                        item.categoryId.map(channel.belongs(to:)) ?? (channel.categoryId == nil)
                    }
                }
                if let presentPlayer {
                    // macOS: close this sheet so the window-sized player isn't hidden behind it.
                    dismiss()
                    presentPlayer(request)
                } else {
                    playback = request
                }
            } catch {
                loadError = error.localizedDescription
            }
        }
    }
}

extension View {
    @ViewBuilder
    func fullScreenCoverCompat<Item: Identifiable, Content: View>(
        item: Binding<Item?>,
        @ViewBuilder content: @escaping (Item) -> Content
    ) -> some View {
        #if os(macOS)
        self.sheet(item: item, content: content)
        #else
        self.fullScreenCover(item: item, content: content)
        #endif
    }
}

#if os(tvOS)
// MARK: - Apple TV

/// Full-screen detail (kept apart from the struct's body, which is long enough).
extension MediaDetailView {
    private var tvBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 56) {
                VStack(alignment: .leading, spacing: 20) {
                    Text(item.name)
                        .font(.title.weight(.bold))
                        .lineLimit(2)
                    if !tvMetadata.isEmpty {
                        Text(tvMetadata)
                            .font(.callout.weight(.medium))
                            .foregroundStyle(.white.opacity(0.75))
                    }
                    if let plot = displayedPlot {
                        Text(plot)
                            .font(.callout)
                            .foregroundStyle(.white.opacity(0.8))
                            .lineLimit(4)
                    }
                    if let loadError {
                        Label(loadError, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                    }
                    HStack(spacing: 30) {
                        primaryActions
                        if item.kind == .series {
                            seriesPlayAction
                        }
                        favoriteButton
                    }
                    .padding(.top, 10)
                }
                .frame(maxWidth: 1100, alignment: .leading)
                // The first screen: title and actions low on the left, the poster on the right.
                .frame(maxWidth: .infinity, minHeight: 640, alignment: .bottomLeading)
                .overlay(alignment: .bottomTrailing) {
                    // Channel logos aren't posters.
                    if item.kind != .live { tvPoster }
                }

                if item.kind == .live, !epg.isEmpty {
                    epgSection
                }
                if item.kind == .series {
                    seasonEpisodes
                }
            }
            .padding(.horizontal, 80)
            .padding(.vertical, 60)
        }
        .scrollClipDisabled()
        .background { tvBackdrop }
    }

    /// The poster itself, sharp: the backdrop behind is too blurred and shaded to show it.
    private var tvPoster: some View {
        RemoteImage(url: item.posterURL, maxPixelSize: 900) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            RemoteImage(url: item.posterURL) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                GeneratedArtwork(title: item.name, kind: item.kind, showsTitle: true)
            }
        }
        .frame(width: 400, height: 400 / Theme.posterAspect)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .shadow(color: .black.opacity(0.5), radius: 30, y: 12)
    }

    /// The artwork across the whole screen, softened and shaded from the left and the bottom for the text.
    private var tvBackdrop: some View {
        ZStack {
            Theme.background
            // The poster already loaded for the grid: no wait, no second download.
            RemoteImage(url: item.posterURL) { image in
                image.resizable().scaledToFill().blur(radius: 20)
            } placeholder: {
                GeneratedArtwork(title: item.name, kind: item.kind, showsTitle: false)
            }
            .opacity(0.7)
            LinearGradient(colors: [Theme.background.opacity(0.95), Theme.background.opacity(0.4), .clear],
                           startPoint: .leading, endPoint: .trailing)
            LinearGradient(colors: [.clear, Theme.background.opacity(0.85), Theme.background],
                           startPoint: .top, endPoint: .bottom)
        }
        .ignoresSafeArea()
    }

    /// "2025 · ★ 4.3 · Drama".
    private var tvMetadata: String {
        var parts: [String] = []
        if let year = item.year, !year.isEmpty { parts.append(year) }
        if let rating = item.rating, rating > 0 { parts.append("★ " + String(format: "%.1f", rating)) }
        parts.append(store.categoryName(item.categoryId, kind: item.kind))
        return parts.joined(separator: " · ")
    }
}
#endif
