import AVKit

#if !os(macOS)
extension AVPlayerItem {
    /// The title, second line and artwork (the logo or poster, once downloaded) shown in the system player's
    /// chrome and info panel, and in Now Playing. Unavailable on macOS.
    @MainActor
    func setNowPlayingMetadata(title: String, subtitle: String?, artworkURLs: [URL]) {
        var metadata = [Self.metadataItem(.commonIdentifierTitle, value: title as NSString)]
        if let subtitle {
            metadata.append(Self.metadataItem(.iTunesMetadataTrackSubTitle, value: subtitle as NSString))
        }
        externalMetadata = metadata
        guard !artworkURLs.isEmpty else { return }
        // Weak: an item already replaced (channel switch) is not kept alive nor updated.
        Task { @MainActor [weak self] in
            // The first that loads: the episode still, else the series' poster.
            var loaded: CGImage?
            for url in artworkURLs where loaded == nil {
                loaded = await ImageLoader.shared.image(for: url, maxPixelSize: 600)
            }
            guard let image = loaded, let self,
                  let data = UIImage(cgImage: image).pngData() else { return }
            let artwork = Self.metadataItem(.commonIdentifierArtwork, value: data as NSData)
            artwork.dataType = kCMMetadataBaseDataType_PNG as String
            externalMetadata = metadata + [artwork]
        }
    }

    private static func metadataItem(_ identifier: AVMetadataIdentifier,
                                     value: NSCopying & NSObjectProtocol) -> AVMutableMetadataItem {
        let item = AVMutableMetadataItem()
        item.identifier = identifier
        item.value = value
        item.extendedLanguageTag = "und"
        return item
    }
}
#endif
