/// Tells a frozen live channel from one that plays: its clock or its decoding (pictures shown, audio decoded) must
/// move on. Some streams' clocks stand still while their picture moves, so either counts.
struct LiveStallDetector {
    /// `moving`: it moved on since the last tick; `waiting`: not yet, but not for long; `slow`: long enough to show
    /// the spinner; `frozen`: to be opened again.
    enum Verdict { case moving, waiting, slow, frozen }

    private var lastProgressAt = ContinuousClock.now
    private var lastTick = ContinuousClock.now
    private var decodedCount: Int64 = 0
    /// Reopenings in a row, reset once the channel plays on 30 seconds past the last one.
    private var reopenings = 0
    private var reopenedAt = ContinuousClock.now

    /// A stream (re)opened: nothing decoded yet, its opening counts from now.
    mutating func streamOpened() {
        lastProgressAt = .now
        decodedCount = 0
    }

    /// The clock moved on (VLC's time changed), or playback resumed after a pause.
    mutating func progressed() {
        lastProgressAt = .now
        if reopenings > 0, ContinuousClock.now - reopenedAt > .seconds(30) { reopenings = 0 }
    }

    /// Each second. `decoded`: pictures shown plus audio blocks decoded so far; `hasPlayed`: the channel played at
    /// some point (opening a channel — portal link, redirects, the 3-second buffer — can take longer than a freeze).
    mutating func tick(decoded: Int64, hasPlayed: Bool) -> Verdict {
        // A tick that came late: the app was suspended (background), not the stream frozen.
        if ContinuousClock.now - lastTick > .seconds(5) { lastProgressAt = .now }
        lastTick = .now
        if decoded > decodedCount {
            decodedCount = decoded
            progressed()
            return .moving
        }
        let frozen = ContinuousClock.now - lastProgressAt
        if frozen > (hasPlayed ? Self.stallTimeout : Self.openTimeout) { return .frozen }
        return frozen > Self.slowAfter ? .slow : .waiting
    }

    /// The next reopening's number (1, 2…), nil once there have been too many in a row.
    mutating func nextReopening() -> Int? {
        guard reopenings < Self.maxReopenings else { return nil }
        reopenings += 1
        reopenedAt = .now
        return reopenings
    }

    private static let slowAfter = Duration.seconds(3)
    /// Without moving on for this long, a channel that played is frozen (the buffer is 3 seconds).
    private static let stallTimeout = Duration.seconds(10)
    private static let openTimeout = Duration.seconds(25)
    private static let maxReopenings = 5
}
