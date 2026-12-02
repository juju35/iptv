import SwiftUI

/// Settings: the optional TMDB key used to fill missing episode titles and summaries.
struct TMDBSection: View {
    @State private var apiKey = TMDB.storedKey
    @State private var status: Bool?
    @State private var revealed = false

    var body: some View {
        Section {
            HStack {
                Group {
                    if revealed {
                        TextField("TMDB API key", text: $apiKey)
                    } else {
                        SecureField("TMDB API key", text: $apiKey)
                    }
                }
                .autocorrectionDisabled()
                #if !os(macOS)
                .textInputAutocapitalization(.never)
                #endif
                .font(.body.monospaced())
                .onSubmit { Task { await check() } }
                Button {
                    revealed.toggle()
                } label: {
                    Image(systemName: revealed ? "eye.slash" : "eye")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(revealed ? Text("Hide key") : Text("Show key"))
            }
        } header: {
            Text("Episode details")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                switch status {
                case true?: Text("Key accepted.")
                case false?: Text("TMDB refused this key.").foregroundStyle(.orange)
                case nil: EmptyView()
                }
                Text("""
                    Optional. With a TMDB key (API key or read access token), details show trailers and cast, and \
                    missing episode titles and summaries come from TMDB in the app's language first, then from the \
                    iTunes Store and TVmaze. Kept in your iCloud Keychain.
                    """)
            }
        }
        .onChange(of: apiKey) { TMDB.storedKey = apiKey }
        .task(id: apiKey) {
            // Typing: wait for a pause before asking TMDB.
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            await check()
        }
    }

    private func check() async {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        status = key.isEmpty ? nil : await TMDB.check(key)
    }
}
