import Foundation

extension AppStore {
    /// Qualities streamed in HEVC.
    private static let hevcQualities: Set<String> = ["8K", "4K", "HEVC"]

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
            #if os(iOS) || os(tvOS)
            // Live channels play in VLC on iPhone, iPad and Apple TV, like movies and series often do: same
            // controls for everything (channel bar, zapping), whatever the stream's format. Apple TV's system
            // player also played some channels' sound on a black picture.
            request.engine = .vlc
            #endif
        }
        // 4K channels are HEVC in MPEG-TS HLS segments, which AVFoundation doesn't decode (HLS HEVC needs fMP4):
        // the sound plays on a black picture without failing, so the system player never falls back. VLC plays
        // them (Mac; iPhone, iPad and Apple TV play every channel in VLC). Movies and series play fine.
        if item.kind == .live, isHEVC(item) { request.engine = .vlc }
        return request
    }

    /// Whether the channel's name or one of its lists says 4K, 8K or HEVC ("FR | 4K", "TF1 2160p", "FHD HEVC").
    private func isHEVC(_ item: MediaItem) -> Bool {
        if let quality = ContentTags.quality(of: item.name), Self.hevcQualities.contains(quality) { return true }
        // "FHD HEVC" reads as FHD (the highest tag wins), yet it's HEVC.
        if ["HEVC", "H265", "H.265"].contains(where: item.name.localizedCaseInsensitiveContains) { return true }
        let lists = categories(for: item.kind).filter { item.categoryIds.contains($0.id) }
        return lists.contains { list in
            ContentTags.quality(of: list.name).map(Self.hevcQualities.contains) ?? false
        }
    }
}
