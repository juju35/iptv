import SwiftUI

/// Settings: the optional TMDB key used to fill missing episode titles and summaries.
struct TMDBSection: View {
    @AppStorage(TMDB.key) private var apiKey = ""
    @State private var status: Bool?

    var body: some View {
        Section {
            TextField("TMDB API key", text: $apiKey)
                .autocorrectionDisabled()
                #if !os(macOS)
                .textInputAutocapitalization(.never)
                #endif
                .font(.body.monospaced())
                .onSubmit { Task { await check() } }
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
                    Optional. With a TMDB key (API key or read access token), missing episode titles and summaries \
                    come from TMDB in the app's language first, then from the iTunes Store and TVmaze. \
                    Synced through iCloud.
                    """)
            }
        }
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
