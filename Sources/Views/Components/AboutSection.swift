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
                .focusableOnTV()
            row(String(localized: "Privacy policy"), url: Self.privacyURL)
            row(String(localized: "Source code and licenses"), url: Self.sourceURL)
            #if os(tvOS)
            // Apple TV only scrolls to what can take focus: the credits are a row there, not the section's footer.
            credits
                .focusable()
            #endif
        } header: {
            Text("About")
        } footer: {
            #if !os(tvOS)
            credits
            #endif
        }
    }

    private var credits: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("""
                Zaptiva doesn't provide any channels or content: it plays the subscription you get from your \
                provider, who is responsible for it.
                """)
            // TMDB asks for its logo next to this notice (themoviedb.org/about/logos-attribution).
            logo("TMDBLogo", name: "TMDB", height: 12)
            Text(verbatim: "This product uses the TMDB API but is not endorsed or certified by TMDB.")
            logo("TVmazeLogo", name: "TVmaze", height: 16)
            Text("Cast and episode details may come from TVmaze (CC BY-SA 4.0) and the iTunes Store.")
            logo("VLCLogo", name: "VLC", height: 20)
            Text("Playback of some formats uses VLCKit by VideoLAN (LGPL 2.1).")
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
    }

    /// A credited service's or library's logo, above its line.
    private func logo(_ asset: String, name: String, height: CGFloat) -> some View {
        Image(asset)
            .resizable()
            .scaledToFit()
            .frame(height: height)
            .padding(.top, 4)
            .accessibilityLabel(Text(verbatim: name))
    }

    /// A link, or the address on Apple TV, which has no browser.
    @ViewBuilder
    private func row(_ title: String, url: URL?) -> some View {
        if let url {
            #if os(tvOS)
            LabeledContent(title, value: url.absoluteString)
                .focusable()
            #else
            Link(title, destination: url)
            #endif
        }
    }
}

private extension View {
    /// Apple TV only reaches, and scrolls to, rows that can take focus.
    @ViewBuilder
    func focusableOnTV() -> some View {
        #if os(tvOS)
        focusable()
        #else
        self
        #endif
    }
}
