import SwiftUI
import AVFoundation
#if os(tvOS)
// VideoPlayer, Apple TV's system player.
import AVKit
#endif

/// Full-screen player shared by iOS, macOS and tvOS. Starts with the engine chosen for the
/// request and falls back to VLC when the system player can't open the stream.
struct PlayerView: View {
    #if os(macOS)
    @Environment(\.closePlayer) private var closePlayer
    #endif
    @EnvironmentObject private var store: AppStore

    /// Replaced when zapping to another channel.
    @State private var request: PlaybackRequest
    @State private var engine: PlaybackEngine
    @State private var showsChannelList = false
    @State private var isAdvancing = false
    /// The channel being opened: a newer zap replaces it, so quick zaps end on the last channel asked for.
    @State private var zapTask: Task<Void, Never>?

    init(request: PlaybackRequest) {
        _request = State(initialValue: request)
        _engine = State(initialValue: request.engine)
    }

    var body: some View {
        Group {
            switch engine {
            case .system:
                SystemPlayerView(request: request) {
                    // AVFoundation gave up (unsupported container, HLS refused…): retry with VLC.
                    debugLog("[Player] system engine failed, falling back to VLC")
                    engine = .vlc
                }
            case .vlc:
                VLCPlayerView(request: request)
            }
        }
        // A new request (zapping) restarts the player from scratch.
        .id(request.id)
        .environment(\.channelSwitcher, channelSwitcher)
        .environment(\.upNext, request.nextEpisode.map { UpNextAction(episode: $0) { playNext() } })
        .overlay(alignment: .trailing) {
            if showsChannelList {
                ChannelListPanel(channels: request.channelList, current: request.channel,
                                 onSelect: { zap(to: $0) }, onClose: { showsChannelList = false })
                    .transition(.move(edge: .trailing))
            }
        }
        .animation(.easeOut(duration: 0.2), value: showsChannelList)
        .onAppear { store.playersShown += 1 }
        .onDisappear { store.playersShown -= 1 }
        .task {
            // Reports in to the portal while playing (Stalker), whichever engine plays.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                guard !Task.isCancelled else { return }
                await store.keepPlaybackAlive()
            }
        }
        #if os(macOS)
        // Escape closes the window-overlay player, as it would a sheet.
        .onExitCommand { closePlayer?() }
        #endif
    }

    /// Zapping, when a live channel plays from a list of several.
    private var channelSwitcher: ChannelSwitcher? {
        guard let channel = request.channel, request.channelList.count > 1 else { return nil }
        return ChannelSwitcher(
            channelName: channel.name,
            previous: { zap(by: -1) },
            next: { zap(by: 1) },
            toggleList: { showsChannelList.toggle() },
            isListShown: showsChannelList
        )
    }

    private func zap(by offset: Int) {
        let list = request.channelList
        guard let index = list.firstIndex(where: { $0.id == request.channel?.id }) else { return }
        zap(to: list[(index + offset + list.count) % list.count])
    }

    private func playNext() {
        guard !isAdvancing else { return }
        isAdvancing = true
        Task { @MainActor in
            defer { isAdvancing = false }
            guard let next = await store.nextEpisodeRequest(after: request) else { return }
            engine = next.engine
            request = next
        }
    }

    private func zap(to channel: MediaItem) {
        showsChannelList = false
        guard channel.id != request.channel?.id else { return }
        let list = request.channelList
        zapTask?.cancel()
        zapTask = Task { @MainActor in
            guard var next = try? await store.playbackRequest(for: channel), !Task.isCancelled else { return }
            next.channelList = list
            engine = next.engine
            request = next
        }
    }
}

/// AVFoundation-backed player (HLS, MP4). Reports failures through `onFailure`.
/// On iPhone Duo (iOS 27.1+), half-folding the device switches to a
/// Laptop layout: video above the fold, controls below.
struct SystemPlayerView: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var guide: EPGStore
    @Environment(\.dismiss) private var dismissPresentation
    @Environment(\.closePlayer) private var closePlayer
    let request: PlaybackRequest
    let onFailure: () -> Void

    @State private var controller = PlayerController()

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let player = controller.player {
                #if os(iOS)
                if #available(iOS 27.1, *) {
                    FoldAwarePlayerView(player: player, request: request, trackChoice: controller.tracks.choice) {
                        dismiss()
                    }
                } else {
                    StandardPlayerView(player: player) { dismiss() }
                }
                #else
                StandardPlayerView(player: player, request: request) { dismiss() }
                #endif
            } else {
                #if !os(tvOS)
                Button { dismiss() } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title)
                        .foregroundStyle(.white.opacity(0.8))
                        .padding()
                }
                .buttonStyle(.plain)
                #endif
            }

            UpNextButton(sample: { controller.progressSample }, ended: controller.didEnd, inSystemPlayer: true)

            if let message = controller.errorMessage {
                errorOverlay(message)
            } else if !controller.isReady {
                ProgressView()
                    .tint(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Color.black.ignoresSafeArea())
        .onAppear {
            let programme = request.channel.flatMap { guide.current(for: $0)?.title }
            controller.start(request, subtitle: programme ?? request.subtitle)
        }
        .task(id: controller.isReady) {
            guard controller.isReady else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                saveProgress()
            }
        }
        .onDisappear {
            saveProgress()
            controller.stop()
        }
        .onChange(of: controller.errorMessage) { _, message in
            if message != nil { onFailure() }
        }
    }

    /// Closes the player: the macOS window overlay's action, else the sheet / full-screen cover.
    private func dismiss() {
        if let closePlayer { closePlayer() } else { dismissPresentation() }
    }

    private func saveProgress() {
        guard let context = request.progress, let sample = controller.progressSample else { return }
        store.recordProgress(context, position: sample.position, duration: sample.duration)
    }

    /// The failing URL; selectable where the platform allows copying it (not on tvOS).
    private var urlText: some View {
        #if os(tvOS)
        Text(request.url.absoluteString)
        #else
        Text(request.url.absoluteString).textSelection(.enabled)
        #endif
    }

    private func errorOverlay(_ message: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.largeTitle)
                .foregroundStyle(.orange)
            Text("Playback failed").font(.headline)
            Text(message)
                .font(.subheadline)
                .multilineTextAlignment(.center)
            urlText
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(4)
            #if os(tvOS)
            Button("Close") { dismiss() }
            #endif
        }
        .padding(24)
        .frame(maxWidth: 600)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(.white)
    }
}

/// System video player. On macOS with our close button; on iOS AVKit shows its own (the player inherits the
/// full-screen presentation), so ours would be a second one. The close button / channel bar and the status bar /
/// home indicator (iOS) stay hidden during playback; a click or tap brings them back. On macOS the window's title
/// bar and tabs stay hidden for the whole playback.
struct StandardPlayerView: View {
    let player: AVPlayer
    /// What plays, shown with the controls on macOS (iOS and tvOS have their own transport info).
    var request: PlaybackRequest? // swiftlint:disable:this unused_declaration
    let onClose: () -> Void

    #if !os(tvOS)
    @State private var controlsVisible = true
    @State private var hideControlsTask: Task<Void, Never>?
    #endif

    var body: some View {
        #if os(tvOS)
        VideoPlayer(player: player)
            .ignoresSafeArea()
        #else
        ZStack(alignment: .topLeading) {
            video

            if controlsVisible {
                #if os(macOS)
                HStack(alignment: .top) {
                    closeButton
                    Spacer()
                    FullScreenButton()
                }
                if let request {
                    nowPlaying(request)
                }
                #endif
                ChannelSwitchBar()
                    .padding(.top, 12)
                    .frame(maxWidth: .infinity)
            }
        }
        .onAppear { scheduleHide() }
        .onDisappear { hideControlsTask?.cancel() }
        #if os(iOS)
        .statusBarHidden(!controlsVisible)
        .persistentSystemOverlays(controlsVisible ? .automatic : .hidden)
        #endif
        #endif
    }

    #if os(macOS)
    /// AppKit controls follow ours; a transparent layer catches the click while they're hidden.
    private var video: some View {
        ZStack {
            AppKitPlayerView(player: player, showsControls: controlsVisible)
                .ignoresSafeArea()
            if !controlsVisible {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture { showControls() }
                    .ignoresSafeArea()
            }
        }
        .onContinuousHover { _ in
            if controlsVisible { scheduleHide() }
        }
    }
    #elseif os(iOS)
    /// The system controls toggle on tap; ours follow the same tap without stealing it.
    private var video: some View {
        UIKitPlayerView(player: player, onTap: {
            if controlsVisible {
                withAnimation { controlsVisible = false }
            } else {
                showControls()
            }
        }, onDismiss: onClose)
        .ignoresSafeArea()
    }
    #endif

    #if os(macOS)
    /// The channel and its programme (or the title) at the bottom left, above AppKit's floating controls,
    /// on a gradient so it reads over a bright picture.
    private func nowPlaying(_ request: PlaybackRequest) -> some View {
        VStack {
            Spacer()
            NowPlayingInfo(request: request)
                .frame(maxWidth: 560, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.bottom, 96)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(alignment: .bottom) {
                    LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .top, endPoint: .bottom)
                        .frame(height: 300)
                        .allowsHitTesting(false)
                }
        }
        .allowsHitTesting(false)
        .ignoresSafeArea()
    }

    private var closeButton: some View {
        Button(action: onClose) {
            Image(systemName: "xmark.circle.fill")
                .font(.title)
                .foregroundStyle(.white.opacity(0.8))
                .padding()
        }
        .buttonStyle(.plain)
    }

    #endif

    #if !os(tvOS)
    private func showControls() {
        withAnimation { controlsVisible = true }
        scheduleHide()
    }

    /// Hides the controls after a few seconds without interaction, while playing.
    private func scheduleHide() {
        hideControlsTask?.cancel()
        hideControlsTask = Task {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, player.timeControlStatus != .paused else { return }
            withAnimation { controlsVisible = false }
        }
    }
    #endif
}
