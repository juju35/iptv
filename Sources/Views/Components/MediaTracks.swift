import MediaAccessibility
import SwiftUI

/// The languages the player picks first, kept per device: the audio track's, and the subtitles' (none: subtitles
/// stay off, apart from the forced ones the stream marks as such).
enum TrackPreferences {
    static let audioKey = "preferredAudioLanguage"
    static let subtitleKey = "preferredSubtitleLanguage"

    /// ISO 639-1 code, nil for the stream's default track.
    static var audioLanguage: String? { language(for: audioKey) }
    /// ISO 639-1 code, nil for no subtitles.
    static var subtitleLanguage: String? { language(for: subtitleKey) }

    /// The system's accessibility settings ask for subtitles on everything (Subtitles & Captioning): "Off" in the
    /// app's Settings then leaves them alone rather than hiding them.
    static var systemWantsSubtitles: Bool {
        MACaptionAppearanceGetDisplayType(.user) == .alwaysOn
    }

    /// The subtitles VLC looks for: the chosen language, else the device's when the system asks for subtitles.
    static var vlcSubtitleLanguage: String? {
        subtitleLanguage ?? (systemWantsSubtitles ? Locale.current.language.languageCode?.identifier : nil)
    }

    private static func language(for key: String) -> String? {
        let code = UserDefaults.standard.string(forKey: key) ?? ""
        return code.isEmpty ? nil : code
    }

    /// The languages offered in Settings: the device's, the app's, then the ones IPTV streams carry most.
    static var choices: [String] {
        let common = ["en", "fr", "es", "de", "it", "pt", "nl", "pl", "tr", "ar", "ru", "zh", "ja", "ko", "hi"]
        guard let device = Locale.current.language.languageCode?.identifier, !common.contains(device) else { return common }
        return common + [device]
    }

    static func name(of code: String) -> String {
        Locale.current.localizedString(forLanguageCode: code)?.localizedCapitalized ?? code
    }

    /// The codes a stream may tag a track with: 639-1 ("fr"), 639-2/T ("fra") and, where it differs, 639-2/B ("fre").
    static func codes(for code: String) -> [String] {
        let language = Locale.LanguageCode(code)
        var codes = [code]
        if let alpha3 = language.identifier(.alpha3) { codes.append(alpha3) }
        if let bibliographic = bibliographicCodes[code] { codes.append(bibliographic) }
        return codes
    }

    private static let bibliographicCodes = [
        "fr": "fre", "de": "ger", "nl": "dut", "zh": "chi", "cs": "cze", "el": "gre", "ro": "rum", "sk": "slo",
        "sq": "alb", "hy": "arm", "fa": "per", "ka": "geo", "mk": "mac", "ms": "may", "is": "ice", "cy": "wel",
    ]
}

/// One audio or subtitle track of the stream playing.
struct PlayerTrack: Identifiable, Hashable {
    let id: Int
    let name: String
}

/// The stream's audio and subtitle tracks, which ones play, and how to switch: what the track menu shows.
struct TrackChoice {
    var audio: [PlayerTrack] = []
    var subtitles: [PlayerTrack] = []
    var currentAudio: Int?
    /// nil: subtitles off.
    var currentSubtitle: Int?
    var selectAudio: (Int) -> Void = { _ in }
    var selectSubtitle: (Int?) -> Void = { _ in }

    /// Worth a menu: a choice of audio tracks, or subtitles to turn on.
    var hasChoice: Bool { audio.count > 1 || !subtitles.isEmpty }
}

/// The menu's sections: audio tracks, then subtitles with "Off" first. Shared by the button's menu and Apple TV's
/// context menu.
struct TrackMenuContent: View {
    let choice: TrackChoice

    var body: some View {
        if choice.audio.count > 1 {
            Section("Audio") {
                ForEach(choice.audio) { track in
                    toggle(track.name, isOn: choice.currentAudio == track.id) { choice.selectAudio(track.id) }
                }
            }
        }
        if !choice.subtitles.isEmpty {
            Section("Subtitles") {
                toggle(String(localized: "Off"), isOn: choice.currentSubtitle == nil) { choice.selectSubtitle(nil) }
                ForEach(choice.subtitles) { track in
                    toggle(track.name, isOn: choice.currentSubtitle == track.id) { choice.selectSubtitle(track.id) }
                }
            }
        }
    }

    private func toggle(_ title: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            if isOn {
                Label(title, systemImage: "checkmark")
            } else {
                Text(title)
            }
        }
    }
}

#if !os(tvOS)
/// The player's audio and subtitles button, shown when the stream offers a choice.
struct TrackMenu: View {
    let choice: TrackChoice
    var font: Font = .title2

    var body: some View {
        if choice.hasChoice {
            Menu {
                TrackMenuContent(choice: choice)
            } label: {
                Image(systemName: choice.currentSubtitle == nil ? "captions.bubble" : "captions.bubble.fill")
                    .font(font)
            }
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("Audio and subtitles")
        }
    }
}
#endif

/// Settings: the audio and subtitle languages picked when a stream starts.
struct TrackLanguagesSection: View {
    @AppStorage(TrackPreferences.audioKey) private var audio = ""
    @AppStorage(TrackPreferences.subtitleKey) private var subtitles = ""

    var body: some View {
        Section {
            Picker("Audio language", selection: $audio) {
                Text("Stream default").tag("")
                languages
            }
            Picker("Subtitles", selection: $subtitles) {
                Text("Off").tag("")
                languages
            }
        } header: {
            Text("Languages")
        } footer: {
            Text("""
                Used when the stream offers several tracks; otherwise its own plays. The player's audio and subtitles \
                menu switches track while watching.
                """)
        }
    }

    private var languages: some View {
        ForEach(TrackPreferences.choices.sorted { TrackPreferences.name(of: $0) < TrackPreferences.name(of: $1) },
                id: \.self) { code in
            Text(TrackPreferences.name(of: code)).tag(code)
        }
    }
}
