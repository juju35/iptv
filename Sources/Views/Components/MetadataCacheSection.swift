import SwiftUI

/// Settings: the cache of TMDB, TVmaze and iTunes answers (episode titles, trailers, cast): its cap, what it takes
/// now, and a way to empty it.
struct MetadataCacheSection: View {
    @AppStorage(MetadataCache.limitKey) private var limit = MetadataCache.defaultLimitMB
    @State private var size: Int64?
    @State private var isClearing = false

    #if os(tvOS)
    private static let emptyRole: ButtonRole? = nil
    #else
    private static let emptyRole: ButtonRole? = .destructive
    #endif

    var body: some View {
        Section {
            Picker("Maximum size", selection: $limit) {
                ForEach(MetadataCache.limitChoicesMB, id: \.self) { megabytes in
                    Text(ByteCountFormatter.string(fromByteCount: Int64(megabytes) * 1_000_000, countStyle: .file))
                        .tag(megabytes)
                }
            }
            LabeledContent("Used") {
                if let size {
                    Text(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
                } else {
                    ProgressView()
                }
            }
            // Not red on Apple TV: the system's focus look reads better than red on the light platter.
            Button("Empty Cache", role: Self.emptyRole) {
                Task {
                    isClearing = true
                    await MetadataCache.clear()
                    size = await MetadataCache.size()
                    isClearing = false
                }
            }
            .disabled(isClearing || size == 0)
        } header: {
            Text("Metadata Cache")
        } footer: {
            Text("""
                Answers from TMDB, TVmaze and the iTunes Store (episode titles, trailers, cast) kept for a week, so \
                they aren't asked again. Past the maximum size, the least recently used go first.
                """)
        }
        .task(id: limit) { size = await MetadataCache.size() }
    }
}
