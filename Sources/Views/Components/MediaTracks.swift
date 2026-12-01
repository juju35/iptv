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

    /// The languages offered in Settings: the ones IPTV streams carry most, the device's, and those already chosen
    /// (a track picked in the player may be in any language).
    static var choices: [String] {
        let common = ["en", "fr", "es", "de", "it", "pt", "nl", "pl", "tr", "ar", "ru", "zh", "ja", "ko", "hi"]
        let others = [Locale.current.language.languageCode?.identifier, audioLanguage, subtitleLanguage]
        return others.compactMap { $0 }.reduce(into: common) { list, code in
            if !list.contains(code) { list.append(code) }
        }
    }

    /// A track picked in the player becomes the language of the next ones, as streaming apps do; a track without a
    /// known language changes nothing.
    static func remember(audioTag tag: String?) {
        guard let code = shortCode(tag) else { return }
        UserDefaults.standard.set(code, forKey: audioKey)
    }

    /// `subtitlesOn` false: subtitles turned off. A subtitle track without a known language changes nothing.
    static func remember(subtitlesOn: Bool, tag: String?) {
        if !subtitlesOn {
            UserDefaults.standard.set("", forKey: subtitleKey)
        } else if let code = shortCode(tag) {
            UserDefaults.standard.set(code, forKey: subtitleKey)
        }
    }

    /// "fr" from a track's tag: "fr", "fr-FR", "fra" or "fre".
    static func shortCode(_ tag: String?) -> String? {
        guard let base = tag?.split(whereSeparator: { $0 == "-" || $0 == "_" }).first?.lowercased(),
              base != "und", base != "mul", base != "zxx" else { return nil }
        if base.count == 2 { return base }
        guard base.count == 3 else { return nil }
        if let code = bibliographicCodes.first(where: { $0.value == base })?.key { return code }
        return Locale.LanguageCode(base).identifier(.alpha2)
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
    /// The menu opens: the player keeps its controls up meanwhile.
    var onOpen: () -> Void = {}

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
            .simultaneousGesture(TapGesture().onEnded { onOpen() })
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
                Used when the stream offers several tracks; otherwise its own plays. A track picked in the player's \
                audio and subtitles menu becomes the language used next.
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
