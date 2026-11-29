import SwiftUI

/// Live TV's channel panel: the selected channel playing, silent, in place of its logo. Starts once the selection
/// rests (not for every channel passed while scrolling), and stops while a player is on screen: providers often
/// allow a single stream at a time. The logo stays until the picture comes; a tap opens the player.
struct ChannelPreview: View {
    @EnvironmentObject private var store: AppStore
    let channel: MediaItem
    /// The player is being opened: the preview lets go of the stream first.
    let isPaused: Bool
    let onWatch: () -> Void

    @State private var controller: VLCPlayerController?

    private var showsPicture: Bool {
        guard let controller else { return false }
        return controller.hasVideo && controller.isPlaying && !controller.isBuffering && controller.errorMessage == nil
    }

    var body: some View {
        ZStack {
            ChannelLogo(channel: channel)
            if let controller {
                VLCVideoSurface(controller: controller)
                    .opacity(showsPicture ? 1 : 0)
                    .allowsHitTesting(false)
            }
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .background(Color.black)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .animation(.easeIn(duration: 0.3), value: showsPicture)
        #if !os(tvOS)
        .contentShape(Rectangle())
        .onTapGesture(perform: onWatch)
        #endif
        .accessibilityHidden(true)
        .task(id: store.playersShown == 0 && !isPaused) {
            guard store.playersShown == 0, !isPaused, !Demo.isOn else { return }
            try? await Task.sleep(for: .seconds(0.3))
            guard !Task.isCancelled, let request = try? await store.playbackRequest(for: channel),
                  !Task.isCancelled else { return }
            let preview = VLCPlayerController()
            controller = preview
            preview.start(request, muted: true)
            // Until the selection or the player changes, or the panel goes.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3600))
            }
            preview.stop()
            controller = nil
        }
    }
}
