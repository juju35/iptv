import Observation
#if !os(macOS)
// The audio session.
import AVFAudio
#endif
// VLCKitSPM only re-exports MobileVLCKit / TVVLCKit / VLCKit (@_exported), which the analyzer
// reads as an unused import; it is the module the package exposes, so keep it.
// swiftlint:disable:next unused_import
import VLCKitSPM

/// Drives a `VLCMediaPlayer` and exposes its state to SwiftUI.
@MainActor
@Observable
final class VLCPlayerController: NSObject, VLCMediaPlayerDelegate {
    /// Made on first use: SwiftUI builds a `@State` default each time the view is re-created and keeps only the
    /// first, so the throwaway controllers (one per re-render while zapping) don't make a VLC player each.
    @ObservationIgnored private(set) lazy var player: VLCMediaPlayer = {
        let player = VLCMediaPlayer()
        player.delegate = self
        #if !os(macOS)
        player.drawable = videoView
        #endif
        hasPlayer = true
        return player
    }()
    @ObservationIgnored private var hasPlayer = false
    #if !os(macOS)
    /// The one view VLC renders into for the whole playback. On iOS VLC can't switch to another view
    /// mid-stream (the picture vanishes, the sound goes on), so layout changes (iPhone Duo folding,
    /// moving to the other screen) move this view into the new surface instead.
    let videoView: UIView = {
        let view = UIView()
        view.backgroundColor = .black
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        // Touches go to the SwiftUI controls above, not to VLC's views.
        view.isUserInteractionEnabled = false
        return view
    }()
    #endif

    private(set) var isPlaying = false
    private(set) var isBuffering = true
    private(set) var isSeekable = false
    private(set) var errorMessage: String?
    /// The stream has a picture (radios don't): Live TV's preview keeps the logo until then.
    private(set) var hasVideo = false
    /// Played to the end (the next episode then starts), not stopped by closing the player.
    private(set) var didEnd = false
    @ObservationIgnored private var isStopping = false
    @ObservationIgnored private var wasSeekable = false
    /// 0…1 progress; only meaningful when `isSeekable`.
    var position: Float = 0
    /// Where the user is dragging the playhead (0…1): applied once they stop moving (see `scrub(to:)`).
    private(set) var scrubPosition: Float?
    @ObservationIgnored private var scrubCommit: Task<Void, Never>?
    private(set) var elapsedText = "--:--"
    private(set) var remainingText = "--:--"
    /// The user's audio offset (Settings, or the player's menu), applied once the stream plays.
    var audioDelay = AudioDelay.milliseconds {
        didSet {
            AudioDelay.milliseconds = audioDelay
            applyAudioDelay()
        }
    }
    @ObservationIgnored private var delayApplied = false
    /// The stream's audio and subtitle tracks (VLC's indexes), read again whenever VLC finds a new one.
    private(set) var audioTracks: [PlayerTrack] = []
    private(set) var subtitleTracks: [PlayerTrack] = []
    private(set) var currentAudioTrack: Int?
    private(set) var currentSubtitleTrack: Int?
    /// Subtitles off in Settings: any track VLC still turns on (some streams' own) is turned off, until the user
    /// picks one from the menu.
    @ObservationIgnored private var subtitlesUserChosen = false

    /// `muted`: a silent preview (Live TV's channel panel), which leaves the audio session alone.
    func start(_ request: PlaybackRequest, muted: Bool = false) {
        startTask?.cancel()
        startTask = Task {
            #if !os(macOS)
            if !muted {
                // A movie-playback session makes VLC's audio output read the route's latency (AirPods,
                // Bluetooth speakers, AirPlay) and play the sound that much earlier, so it stays on the
                // picture: set before VLC opens its output. Off the main thread (flagged as a hang risk).
                await Task.detached(priority: .userInitiated) {
                    try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
                    try? AVAudioSession.sharedInstance().setActive(true)
                }.value
            }
            #endif
            let url = await EncryptedDNS.playableByVLC(request.url)
            guard !Task.isCancelled else { return }
            play(url, request: request, muted: muted)
        }
    }

    @ObservationIgnored private var startTask: Task<Void, Never>?

    private func play(_ url: URL, request: PlaybackRequest, muted: Bool) {
        let media = VLCMedia(url: url)
        if muted { media.addOption(":no-audio") }
        // A bigger buffer rides out the hiccups of IPTV servers instead of freezing on them.
        media.addOption(":network-caching=3000")
        media.addOption(":live-caching=3000")
        media.addOption(":http-reconnect")
        if let userAgent = request.headers["User-Agent"] {
            media.addOption(":http-user-agent=\(userAgent)")
        }
        // The languages chosen in Settings, if the stream has them (VLC matches its tracks' language tags).
        if let audio = TrackPreferences.audioLanguage {
            media.addOption(":audio-language=\(TrackPreferences.codes(for: audio).joined(separator: ","))")
        }
        // "none": VLC then picks no subtitle track by itself, not even one the stream flags as default.
        let subtitles = TrackPreferences.vlcSubtitleLanguage
        let subtitleCodes = subtitles.map(TrackPreferences.codes(for:)) ?? ["none"]
        media.addOption(":sub-language=\(subtitleCodes.joined(separator: ","))")
        subtitlesUserChosen = subtitles != nil
        if request.startPosition > 0 {
            media.addOption(":start-time=\(Int(request.startPosition))")
        }
        player.media = media
        delayApplied = false
        // The host only: Xtream stream URLs carry the account's username and password.
        #if DEBUG
        print("[VLC] playing a stream from \(url.host ?? "?")")
        #endif
        player.play()
    }

    /// Lets go of the stream. The VLC player is kept until it has stopped (`VLCPlayerRetirement`): released while
    /// still stopping, it crashed (quick channel changes in Live TV's preview and while zapping).
    func stop() {
        guard !isStopping else { return }
        isStopping = true
        startTask?.cancel()
        scrubCommit?.cancel()
        guard hasPlayer else { return }
        VLCPlayerRetirement.retire(player)
    }

    /// Current position and duration in seconds, for saving watch progress.
    var progressSample: (position: Double, duration: Double)? {
        guard player.isSeekable, let length = player.media?.length else { return nil }
        return (Double(player.time.intValue) / 1000, Double(length.intValue) / 1000)
    }

    func togglePlayPause() {
        if player.isPlaying { player.pause() } else { player.play() }
    }

    func seek(to fraction: Float) {
        guard player.isSeekable else { return }
        player.position = fraction
    }

    /// The playhead shown: where the user drags it, else where playback is.
    var displayedPosition: Float { scrubPosition ?? position }

    /// The time the user drags to ("12:34"), nil when not dragging.
    var scrubTimeText: String? {
        guard let scrubPosition, let length = player.media?.length.intValue, length > 0 else { return nil }
        return VLCTime(int: Int32(Float(length) * scrubPosition)).stringValue
    }

    /// Moves the playhead without seeking; the stream follows once it rests for a moment (or `commitScrub()`).
    func scrub(to fraction: Float) {
        guard player.isSeekable else { return }
        scrubPosition = min(max(fraction, 0), 1)
        scrubCommit?.cancel()
        scrubCommit = Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.7))
            guard !Task.isCancelled else { return }
            self?.commitScrub()
        }
    }

    #if os(tvOS)
    /// Moves the playhead by `seconds` from where it is shown (Apple TV's remote).
    func scrub(bySeconds seconds: Double) {
        guard let length = player.media?.length.intValue, length > 0 else { return }
        scrub(to: displayedPosition + Float(seconds * 1000 / Double(length)))
    }
    #endif

    /// Seeks to where the playhead was dragged.
    func commitScrub() {
        scrubCommit?.cancel()
        guard let target = scrubPosition else { return }
        seek(to: target)
        position = target
        scrubPosition = nil
    }

    func jump(seconds: Int32) {
        guard player.isSeekable else { return }
        if seconds >= 0 { player.jumpForward(seconds) } else { player.jumpBackward(-seconds) }
    }

    // MARK: - Tracks

    /// What the player's audio and subtitles menu shows and switches.
    var trackChoice: TrackChoice {
        TrackChoice(audio: audioTracks, subtitles: subtitleTracks,
                    currentAudio: currentAudioTrack, currentSubtitle: currentSubtitleTrack,
                    selectAudio: { [weak self] in self?.selectAudioTrack($0) },
                    selectSubtitle: { [weak self] in self?.selectSubtitleTrack($0) })
    }

    func selectAudioTrack(_ index: Int) {
        player.currentAudioTrackIndex = Int32(index)
        currentAudioTrack = index
        TrackPreferences.remember(audioTag: language(ofTrack: index))
    }

    /// nil turns the subtitles off.
    func selectSubtitleTrack(_ index: Int?) {
        subtitlesUserChosen = true
        player.currentVideoSubTitleIndex = Int32(index ?? -1)
        currentSubtitleTrack = index
        TrackPreferences.remember(subtitlesOn: index != nil, tag: index.flatMap(language(ofTrack:)))
    }

    /// The language tag VLC read for a track (its index is the elementary stream's id).
    private func language(ofTrack index: Int) -> String? {
        let tracks = player.media?.tracksInformation as? [[String: Any]] ?? []
        let track = tracks.first { ($0[VLCMediaTracksInformationId] as? NSNumber)?.intValue == index }
        return track?[VLCMediaTracksInformationLanguage] as? String
    }

    /// VLC lists a "Disable" entry (index -1) with the tracks: the menu has its own "Off".
    private func syncTracks() {
        audioTracks = Self.tracks(names: player.audioTrackNames, indexes: player.audioTrackIndexes)
        subtitleTracks = Self.tracks(names: player.videoSubTitlesNames, indexes: player.videoSubTitlesIndexes)
        enforceSubtitlesOff()
        let audio = Int(player.currentAudioTrackIndex)
        currentAudioTrack = audio >= 0 ? audio : nil
        let subtitle = Int(player.currentVideoSubTitleIndex)
        currentSubtitleTrack = subtitle >= 0 ? subtitle : nil
    }

    private func enforceSubtitlesOff() {
        guard !subtitlesUserChosen, player.currentVideoSubTitleIndex >= 0 else { return }
        player.currentVideoSubTitleIndex = -1
        currentSubtitleTrack = nil
    }

    private static func tracks(names: [Any], indexes: [Any]) -> [PlayerTrack] {
        zip(indexes, names).compactMap { index, name in
            guard let index = (index as? NSNumber)?.intValue, index >= 0 else { return nil }
            let label = (name as? String).flatMap { $0.isEmpty ? nil : $0 }
            return PlayerTrack(id: index, name: label ?? String(localized: "Track \(index)"))
        }
    }

    // MARK: - VLCMediaPlayerDelegate (VLCKit posts these on the main thread)

    nonisolated func mediaPlayerStateChanged(_ aNotification: Notification) {
        MainActor.assumeIsolated { syncState() }
    }

    nonisolated func mediaPlayerTimeChanged(_ aNotification: Notification) {
        MainActor.assumeIsolated { syncTime() }
    }

    /// VLC takes the offset per stream, in microseconds, and only once the stream has started.
    private func applyAudioDelay() {
        guard player.isPlaying else { return }
        player.currentAudioPlaybackDelay = audioDelay * 1000
        delayApplied = true
    }

    private func syncState() {
        if !delayApplied { applyAudioDelay() }
        let state = player.state
        isPlaying = player.isPlaying
        isSeekable = player.isSeekable
        switch state {
        case .opening, .buffering:
            isBuffering = true
        case .playing, .paused, .esAdded:
            isBuffering = false
            syncTracks()
        case .error:
            isBuffering = false
            errorMessage = String(localized: "VLC could not open this stream.")
        case .ended, .stopped:
            isBuffering = false
            // Only a movie or episode that played (live streams have no end to go on from).
            if !isStopping, wasSeekable { didEnd = true }
        @unknown default:
            break
        }
    }

    private func syncTime() {
        isBuffering = false
        enforceSubtitlesOff()
        if !hasVideo, player.hasVideoOut { hasVideo = true }
        if player.isSeekable {
            wasSeekable = true
            position = player.position
            elapsedText = player.time.stringValue
            remainingText = player.remainingTime?.stringValue ?? "--:--"
        } else {
            elapsedText = String(localized: "LIVE")
            remainingText = ""
        }
    }
}

/// VLC players on their way out: each one is stopped, then kept until VLC has stopped it (its decoding and
/// network threads still use it, and its drawable, until then), and only then let go.
@MainActor
enum VLCPlayerRetirement {
    private static var retiring: [ObjectIdentifier: VLCMediaPlayer] = [:]

    static func retire(_ player: VLCMediaPlayer) {
        let key = ObjectIdentifier(player)
        guard retiring[key] == nil else { return }
        // The controller going away no longer hears about it.
        player.delegate = nil
        retiring[key] = player
        player.stop()
        Task { @MainActor in
            // A stream that won't let go is released after ten seconds anyway.
            for _ in 0..<40 where !isStopped(player) {
                try? await Task.sleep(for: .milliseconds(250))
            }
            player.drawable = nil
            retiring[key] = nil
        }
    }

    private static func isStopped(_ player: VLCMediaPlayer) -> Bool {
        switch player.state {
        case .stopped, .ended, .error: true
        default: !player.isPlaying && player.media == nil
        }
    }
}
