import SwiftUI
import AVKit
import os

/// TEMPORARY diagnostics: why the next episode prompt doesn't show (macOS).
let upNextLog = Logger(subsystem: "me.jstephan.iptv", category: "UpNext")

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
/// itself when the episode ends. On Apple TV the remote's focus stays on the player: the prompt says to press
/// down (`TVTransportOverlay`), and the system player shows its own button instead (`TVSystemPlayer`).
struct UpNextButton: View {
    @Environment(\.upNext) private var upNext
    /// Position and duration of what plays, in seconds.
    let sample: () -> (position: Double, duration: Double)?
    /// The episode played to its end.
    let ended: Bool
    /// The system player: on Apple TV it shows its own button.
    var inSystemPlayer = false

    @State private var remaining: Double?

    var body: some View {
        // A ZStack, not a Group: a Group's modifiers go to its content, and without a prompt there is none, so the
        // task that watches the time would never run.
        ZStack(alignment: .bottomTrailing) {
            Color.clear.allowsHitTesting(false)
            if showsPrompt, let upNext, let remaining, remaining <= 30 {
                #if os(tvOS)
                label(upNext.episode, icon: "chevron.down.circle.fill")
                    .transition(.move(edge: .trailing).combined(with: .opacity))
                #else
                Button(action: upNext.play) {
                    label(upNext.episode, icon: "forward.end.fill")
                }
                .buttonStyle(.plain)
                .transition(.move(edge: .trailing).combined(with: .opacity))
                #endif
            }
        }
        .padding(.trailing, Self.inset)
        .padding(.bottom, Self.bottomInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        .animation(.easeOut(duration: 0.3), value: remaining.map { $0 <= 30 })
        .task(id: upNext?.episode.id) {
            upNextLog.notice("prompt: next \(upNext?.episode.id ?? "none", privacy: .public)")
            guard upNext != nil else { return }
            var ticks = 0
            while !Task.isCancelled {
                let current = sample()
                remaining = current.flatMap { sample in
                    sample.duration.isFinite && sample.duration > 60 ? sample.duration - sample.position : nil
                }
                if ticks % 10 == 0 {
                    upNextLog.notice("""
                        sample \(String(describing: current), privacy: .public) \
                        remaining \(String(describing: remaining), privacy: .public)
                        """)
                }
                ticks += 1
                try? await Task.sleep(for: .seconds(1))
            }
        }
        .onChange(of: ended) { _, ended in
            if ended { upNext?.play() }
        }
    }

    private var showsPrompt: Bool {
        #if os(tvOS)
        !inSystemPlayer
        #else
        true
        #endif
    }

    private func label(_ episode: Episode, icon: String) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .trailing, spacing: 2) {
                Text("Next episode")
                    .font(.subheadline.weight(.semibold))
                Text("S\(episode.season) E\(episode.episode)")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.7))
            }
            Image(systemName: icon)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial, in: Capsule())
    }

    #if os(tvOS)
    private static let inset: CGFloat = 80
    private static let bottomInset: CGFloat = 160
    #else
    private static let inset: CGFloat = 20
    private static let bottomInset: CGFloat = 110
    #endif
}

/// Whether what plays is in its last 30 seconds, when the next episode is offered.
func isNearEnd(_ sample: (position: Double, duration: Double)?) -> Bool {
    guard let sample, sample.duration.isFinite, sample.duration > 60 else { return false }
    return sample.duration - sample.position <= 30
}

#if os(tvOS)
/// Apple TV's system player, with its own "Next episode" button (a contextual action, reached with the remote)
/// for the last 30 seconds of an episode.
struct TVSystemPlayer: UIViewControllerRepresentable {
    let player: AVPlayer
    let upNext: UpNextAction?

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = player
        context.coordinator.observe(player, in: controller)
        return controller
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        context.coordinator.upNext = upNext
    }

    static func dismantleUIViewController(_ controller: AVPlayerViewController, coordinator: Coordinator) {
        coordinator.stop()
    }

    func makeCoordinator() -> Coordinator { Coordinator(upNext: upNext) }

    @MainActor
    final class Coordinator {
        var upNext: UpNextAction?
        private weak var player: AVPlayer?
        private var token: Any?

        init(upNext: UpNextAction?) { self.upNext = upNext }

        func observe(_ player: AVPlayer, in controller: AVPlayerViewController) {
            self.player = player
            token = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 1, preferredTimescale: 1),
                                                   queue: .main) { [weak self, weak controller, weak player] time in
                MainActor.assumeIsolated {
                    guard let self, let controller, let player else { return }
                    let duration = player.currentItem?.duration.seconds ?? .nan
                    let offered = self.upNext != nil && isNearEnd((time.seconds, duration))
                    guard offered == controller.contextualActions.isEmpty else { return }
                    controller.contextualActions = offered ? [self.action] : []
                }
            }
        }

        func stop() {
            if let token { player?.removeTimeObserver(token) }
            token = nil
        }

        private var action: UIAction {
            let title = String(localized: "Next episode")
            return UIAction(title: title, image: UIImage(systemName: "forward.end.fill")) { [weak self] _ in
                self?.upNext?.play()
            }
        }
    }
}
#endif
