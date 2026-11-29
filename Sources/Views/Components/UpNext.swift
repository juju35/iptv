import SwiftUI

/// Going on to the series' next episode, the following season's first after a season's last.
struct UpNextAction: Equatable {
    let episode: Episode
    let play: () -> Void

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.episode.id == rhs.episode.id }
}

extension EnvironmentValues {
    /// Set by `PlayerView` while an episode with a next one plays.
    @Entry var upNext: UpNextAction?
}

extension PlaybackRequest {
    /// The episode after the one playing in `episodes` (in viewing order, seasons one after another).
    var nextEpisode: Episode? {
        guard let id = progress?.episodeId, let index = episodes.firstIndex(where: { $0.id == id }),
              episodes.indices.contains(index + 1) else { return nil }
        return episodes[index + 1]
    }
}

extension Episode {
    /// "S1 E3 · Title", the player's second line.
    var playerLabel: String { String(localized: "S\(season) E\(episode) · \(title)") }
}

extension AppStore {
    /// The request for the episode after the one `request` plays, resumed where it was left.
    func nextEpisodeRequest(after request: PlaybackRequest) async -> PlaybackRequest? {
        guard let series = request.progress?.item, let next = request.nextEpisode else { return nil }
        let context = PlaybackProgressContext.episode(next, of: series)
        guard var nextRequest = try? await playbackRequest(
            for: series, ref: next.playbackRef, containerExtension: next.containerExtension,
            progress: context, from: progress(for: context.key)?.position ?? 0
        ) else { return nil }
        if let still = next.posterURL, still != nextRequest.artworkURL {
            nextRequest.fallbackArtworkURL = nextRequest.artworkURL
            nextRequest.artworkURL = still
        }
        nextRequest.subtitle = next.playerLabel
        if let plot = next.plot { nextRequest.summary = plot }
        nextRequest.episodes = request.episodes
        return nextRequest
    }
}

/// "Next episode", discreet at the bottom right for the last 30 seconds of an episode; the next one starts by
/// itself when the episode ends.
struct UpNextButton: View {
    @Environment(\.upNext) private var upNext
    /// Position and duration of what plays, in seconds.
    let sample: () -> (position: Double, duration: Double)?
    /// The episode played to its end.
    let ended: Bool

    @State private var remaining: Double?

    var body: some View {
        Group {
            if let upNext, let remaining, remaining <= 30 {
                Button(action: upNext.play) {
                    HStack(spacing: 10) {
                        VStack(alignment: .trailing, spacing: 2) {
                            Text("Next episode")
                                .font(.subheadline.weight(.semibold))
                            Text("S\(upNext.episode.season) E\(upNext.episode.episode)")
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.7))
                        }
                        Image(systemName: "forward.end.fill")
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.ultraThinMaterial, in: Capsule())
                }
                #if !os(tvOS)
                .buttonStyle(.plain)
                #endif
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .padding(.trailing, Self.inset)
        .padding(.bottom, Self.bottomInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        .animation(.easeOut(duration: 0.3), value: remaining.map { $0 <= 30 })
        .task(id: upNext?.episode.id) {
            guard upNext != nil else { return }
            while !Task.isCancelled {
                remaining = sample().flatMap { sample in
                    sample.duration.isFinite && sample.duration > 60 ? sample.duration - sample.position : nil
                }
                try? await Task.sleep(for: .seconds(1))
            }
        }
        .onChange(of: ended) { _, ended in
            if ended { upNext?.play() }
        }
    }

    #if os(tvOS)
    private static let inset: CGFloat = 80
    private static let bottomInset: CGFloat = 160
    #else
    private static let inset: CGFloat = 20
    private static let bottomInset: CGFloat = 110
    #endif
}
