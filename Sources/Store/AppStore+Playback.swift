import Foundation

extension AppStore {
    #if os(macOS)
    /// Live qualities streamed in HEVC, which only the VLC engine plays on macOS.
    private static let vlcOnlyLiveQualities: Set<String> = ["8K", "4K", "HEVC"]
    #endif

    /// Resolves the stream URL of `item` (or of one of its episodes, through `ref`) for the player.
    func playbackRequest(for item: MediaItem, ref: String? = nil, containerExtension: String? = nil,
                         progress: PlaybackProgressContext? = nil, from start: Double = 0) async throws
        -> PlaybackRequest {
        guard let provider = selectedProvider else { throw IPTVError.invalidURL }
        let client = client(for: provider)
        let url = try await client.streamURL(
            kind: item.kind,
            playbackRef: ref ?? item.playbackRef,
            containerExtension: ref == nil ? item.containerExtension : containerExtension
        )
        var request = PlaybackRequest(url: url, title: item.name, headers: client.streamHeaders)
        request.progress = progress
        request.startPosition = start
        request.artworkURL = item.posterURL
        if item.kind != .live { request.summary = item.plot }
        if item.kind == .live {
            request.channel = item
            #if os(iOS)
            // Live channels play in VLC on iPhone and iPad, like movies and series often do: same controls
            // for everything (channel bar, tap to show), whatever the stream's format.
            request.engine = .vlc
            #elseif os(macOS)
            // 4K channels are HEVC in MPEG-TS HLS segments, which AVFoundation doesn't decode (HLS HEVC needs fMP4):
            // the system player stays black without failing, so it never falls back. VLC plays them.
            if let quality = ContentTags.quality(of: item.name), Self.vlcOnlyLiveQualities.contains(quality) {
                request.engine = .vlc
            }
            #endif
        }
        return request
    }
}
