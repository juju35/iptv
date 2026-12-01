import AVFoundation
import Observation

/// The audio and subtitle options of the item an `AVPlayer` plays: picks the languages chosen in Settings when it
/// starts, and lists and switches them for the iPhone Duo controls (the system player has its own menu).
@MainActor
@Observable
final class AVTrackSelector {
    private(set) var audioTracks: [PlayerTrack] = []
    private(set) var subtitleTracks: [PlayerTrack] = []
    private(set) var currentAudioTrack: Int?
    private(set) var currentSubtitleTrack: Int?
    @ObservationIgnored private weak var item: AVPlayerItem?
    @ObservationIgnored private var audioGroup: AVMediaSelectionGroup?
    @ObservationIgnored private var subtitleGroup: AVMediaSelectionGroup?
    /// The system player's own menu switches tracks too: the list follows, and the choice is remembered.
    @ObservationIgnored private var selectionObserver: (any NSObjectProtocol)?
    /// The Settings languages are applied: later selection changes are the viewer's.
    @ObservationIgnored private var isLoaded = false

    /// What the audio and subtitles menu shows and switches.
    var choice: TrackChoice {
        TrackChoice(audio: audioTracks, subtitles: subtitleTracks,
                    currentAudio: currentAudioTrack, currentSubtitle: currentSubtitleTrack,
                    selectAudio: { [weak self] in self?.selectAudio($0) },
                    selectSubtitle: { [weak self] in self?.selectSubtitle($0) })
    }

    /// Reads the item's options once it is ready and picks the languages chosen in Settings.
    func load(from item: AVPlayerItem) {
        self.item = item
        selectionObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.mediaSelectionDidChangeNotification, object: item, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if isLoaded { rememberSelection() }
                sync()
            }
        }
        Task { @MainActor [weak self, weak item] in
            guard let asset = item?.asset else { return }
            let audio = try? await asset.loadMediaSelectionGroup(for: .audible)
            let legible = try? await asset.loadMediaSelectionGroup(for: .legible)
            guard let self, let item, item === self.item else { return }
            audioGroup = audio
            subtitleGroup = legible
            if let audio, let language = TrackPreferences.audioLanguage,
               let option = Self.option(in: audio.options, language: language) {
                item.select(option, in: audio)
            }
            if let legible { Self.applySubtitlePreference(to: item, in: legible, audio: audio) }
            sync()
            // Past the notifications of the selections just made (posted a moment later).
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(1))
                self?.isLoaded = true
            }
        }
    }

    func reset() {
        if let selectionObserver { NotificationCenter.default.removeObserver(selectionObserver) }
        selectionObserver = nil
        isLoaded = false
        item = nil
        audioGroup = nil
        subtitleGroup = nil
        audioTracks = []
        subtitleTracks = []
        currentAudioTrack = nil
        currentSubtitleTrack = nil
    }

    func selectAudio(_ index: Int) {
        guard let item, let group = audioGroup, group.options.indices.contains(index) else { return }
        item.select(group.options[index], in: group)
        sync()
    }

    /// nil turns the subtitles off.
    func selectSubtitle(_ index: Int?) {
        guard let item, let group = subtitleGroup else { return }
        let options = Self.subtitleOptions(group)
        if let index {
            guard options.indices.contains(index) else { return }
            item.select(options[index], in: group)
        } else {
            item.select(nil, in: group)
        }
        sync()
    }

    /// The viewer's choice (the system player's menu or ours) becomes the language of the next videos.
    private func rememberSelection() {
        guard let selection = item?.currentMediaSelection else { return }
        if let audioGroup, let option = selection.selectedMediaOption(in: audioGroup) {
            TrackPreferences.remember(audioTag: Self.tag(option))
        }
        // Subtitles the system asks for aren't the viewer's choice in the app.
        if let subtitleGroup, !TrackPreferences.systemWantsSubtitles {
            let option = selection.selectedMediaOption(in: subtitleGroup)
            let isForced = option?.hasMediaCharacteristic(.containsOnlyForcedSubtitles) ?? true
            TrackPreferences.remember(subtitlesOn: !isForced, tag: option.flatMap(Self.tag))
        }
    }

    private func sync() {
        guard let selection = item?.currentMediaSelection else { return }
        if let audioGroup {
            audioTracks = Self.tracks(audioGroup.options)
            let selected = selection.selectedMediaOption(in: audioGroup)
            currentAudioTrack = audioGroup.options.firstIndex { $0 == selected }
        }
        if let subtitleGroup {
            let options = Self.subtitleOptions(subtitleGroup)
            subtitleTracks = Self.tracks(options)
            let selected = selection.selectedMediaOption(in: subtitleGroup)
            currentSubtitleTrack = options.firstIndex { $0 == selected }
        }
    }

    private static func tag(_ option: AVMediaSelectionOption) -> String? {
        option.extendedLanguageTag ?? option.locale?.identifier
    }

    private static func tracks(_ options: [AVMediaSelectionOption]) -> [PlayerTrack] {
        options.enumerated().map { PlayerTrack(id: $0.offset, name: $0.element.displayName) }
    }

    /// The chosen language's subtitles; without one, none, even those the stream turns on by default (the forced
    /// subtitles in the audio's language stay, where the stream has them), unless the system asks for subtitles.
    private static func applySubtitlePreference(to item: AVPlayerItem, in group: AVMediaSelectionGroup,
                                                audio: AVMediaSelectionGroup?) {
        if let language = TrackPreferences.subtitleLanguage {
            if let option = option(in: subtitleOptions(group), language: language) { item.select(option, in: group) }
            return
        }
        // AVFoundation already follows the system's request for subtitles on everything.
        guard !TrackPreferences.systemWantsSubtitles else { return }
        let audioLanguage = audio.flatMap { item.currentMediaSelection.selectedMediaOption(in: $0) }?.extendedLanguageTag
        let forced = group.options.filter { $0.hasMediaCharacteristic(.containsOnlyForcedSubtitles) }
        if let audioLanguage, let option = option(in: forced, language: audioLanguage) {
            item.select(option, in: group)
        } else if group.allowsEmptySelection {
            item.select(nil, in: group)
        }
    }

    /// The subtitles a viewer picks: forced ones come with the audio on their own.
    private static func subtitleOptions(_ group: AVMediaSelectionGroup) -> [AVMediaSelectionOption] {
        group.options.filter { !$0.hasMediaCharacteristic(.containsOnlyForcedSubtitles) }
    }

    private static func option(in options: [AVMediaSelectionOption], language: String) -> AVMediaSelectionOption? {
        AVMediaSelectionGroup.mediaSelectionOptions(from: options,
                                                    filteredAndSortedAccordingToPreferredLanguages: [language]).first
    }
}
