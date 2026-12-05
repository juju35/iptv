// VLCKitSPM only re-exports MobileVLCKit / TVVLCKit / VLCKit, which the analyzer reads as an unused import.
// swiftlint:disable:next unused_import
import VLCKitSPM

/// VLC players on their way out: each one is stopped, then kept until VLC has stopped it (its decoding and
/// network threads still use it, and its drawable, until then), and only then let go.
@MainActor
enum VLCPlayerRetirement {
    private static var retiring: [ObjectIdentifier: VLCMediaPlayer] = [:]

    static func retire(_ player: VLCMediaPlayer) {
        let key = ObjectIdentifier(player)
        guard retiring[key] == nil else { return }
        // The controller going away no longer hears about it.
        player.delegate = nil
        retiring[key] = player
        player.stop()
        Task { @MainActor in
            // A stream that won't let go is released after ten seconds anyway.
            for _ in 0..<40 where !isStopped(player) {
                try? await Task.sleep(for: .milliseconds(250))
            }
            player.drawable = nil
            retiring[key] = nil
        }
    }

    private static func isStopped(_ player: VLCMediaPlayer) -> Bool {
        switch player.state {
        case .stopped, .ended, .error: true
        default: !player.isPlaying && player.media == nil
        }
    }
}
