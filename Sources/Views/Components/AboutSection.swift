import SwiftUI

/// Settings: the app's version, its privacy policy and the credits the services and libraries it uses ask for.
struct AboutSection: View {
    static let privacyURL = URL(string: "https://github.com/juju35/iptv-apple/blob/main/PRIVACY.md")
    static let sourceURL = URL(string: "https://github.com/juju35/iptv-apple")

    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(short) (\(build))"
    }

    var body: some View {
        Section {
            LabeledContent("Version", value: version)
            row(String(localized: "Privacy policy"), url: Self.privacyURL)
            row(String(localized: "Source code and licenses"), url: Self.sourceURL)
        } header: {
            Text("About")
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                Text("""
                    Zaptiva doesn't provide any channels or content: it plays the subscription you get from your \
                    provider, who is responsible for it.
                    """)
                // TMDB asks for its logo next to this notice (themoviedb.org/about/logos-attribution).
                Image("TMDBLogo")
                    .resizable()
                    .scaledToFit()
                    .frame(height: 12)
                    .padding(.top, 4)
                    .accessibilityLabel(Text(verbatim: "TMDB"))
                Text(verbatim: "This product uses the TMDB API but is not endorsed or certified by TMDB.")
                Text("Cast and episode details may come from TVmaze (CC BY-SA 4.0) and the iTunes Store.")
                Text("Playback of some formats uses VLCKit by VideoLAN (LGPL 2.1).")
            }
        }
    }

    /// A link, or the address on Apple TV, which has no browser.
    @ViewBuilder
    private func row(_ title: String, url: URL?) -> some View {
        if let url {
            #if os(tvOS)
            LabeledContent(title, value: url.absoluteString)
            #else
            Link(title, destination: url)
            #endif
        }
    }
}
