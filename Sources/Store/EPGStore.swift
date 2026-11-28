import Foundation

/// The selected provider's whole programme guide, by `MediaItem.id`, cached on disk for a
/// configurable time so channels show what's on without asking the provider again.
@MainActor
final class EPGStore: ObservableObject {
    @Published private(set) var guide: [String: [EPGEntry]] = [:] {
        didSet { merged.removeAll() }
    }
    /// When the shown guide was downloaded.
    @Published private(set) var updatedAt: Date?
    @Published private(set) var isLoading = false
    @Published private(set) var lastError: String?

    /// How long a downloaded guide is used before downloading it again; 0 turns the guide off
    /// (channels then only show the short per-channel guide).
    @Published var lifetime: TimeInterval {
        didSet {
            UserDefaults.standard.set(lifetime, forKey: Self.lifetimeKey)
            if lifetime == 0 {
                Cache.removeAll()
                guide = [:]
                updatedAt = nil
            }
        }
    }

    static let lifetimes: [(label: String, seconds: TimeInterval)] = [
        (String(localized: "Off"), 0),
        (String(localized: "3 hours"), 3 * 3600),
        (String(localized: "6 hours"), 6 * 3600),
        (String(localized: "12 hours"), 12 * 3600),
        (String(localized: "1 day"), 24 * 3600),
        (String(localized: "3 days"), 3 * 24 * 3600),
    ]
    private static let lifetimeKey = "iptv.epgLifetime"

    private var providerID: Provider.ID?

    /// Per-channel short guides, for channels the whole guide doesn't cover (no `xmltv.php`, unmatched
    /// guide ids, guide turned off): fetched as rows and the player show them.
    @Published private(set) var shortGuide: [String: [EPGEntry]] = [:]
    /// The public fallback guide's programmes (`FallbackGuide`), by `MediaItem.id`: fills only what the
    /// provider's guides leave out.
    @Published private(set) var fallback: [String: [EPGEntry]] = [:] {
        didSet { merged.removeAll() }
    }
    @Published private(set) var isLoadingFallback = false
    /// The provider and source being loaded: a second request for them waits for that one.
    private var fallbackInFlight: String?
    /// When each channel's short guide may be asked again.
    private var shortRetryAt: [String: Date] = [:]
    /// `entries(for:)` by channel: rows ask for it at every redraw.
    private var merged: [String: [EPGEntry]] = [:]
    private var shortInFlight: Set<String> = []
    private var shortClient: IPTVClient?
    /// Bumped when the provider changes, so a late answer for the previous one is dropped.
    @Published private(set) var shortGeneration = 0
    /// Short guides fetched at once: a list scrolled quickly must not flood the provider.
    private let shortSlots = AsyncLimiter(limit: 4)

    init() {
        lifetime = UserDefaults.standard.object(forKey: Self.lifetimeKey) as? TimeInterval ?? 12 * 3600
    }

    /// The whole guide's programmes and the short guide's, merged: a whole guide often has holes (the
    /// programme on now missing, only tonight's later ones), which the short guide fills.
    func entries(for channel: MediaItem) -> [EPGEntry] {
        if let cached = merged[channel.id] { return cached }
        let entries = Self.merge(guide[channel.id] ?? [], shortGuide[channel.id] ?? [],
                                 fallback: fallback[channel.id] ?? [])
        merged[channel.id] = entries
        return entries
    }

    /// The provider's own short guide wins: the whole guide (XMLTV) often lists a channel several times
    /// from sources whose times differ. Its programmes fill the hours the short guide doesn't cover, and
    /// within each source two programmes overlapping for more than half of the shorter one are the same
    /// programme, of which the longest is kept. Programmes without a duration are dropped.
    static func merge(_ full: [EPGEntry], _ short: [EPGEntry], fallback: [EPGEntry] = []) -> [EPGEntry] {
        let fromShort = collapse(short)
        let fromFull = collapse(full).filter { entry in !fromShort.contains { isSameProgramme($0, entry) } }
        let provider = collapse(fromShort + fromFull)
        // The fallback guide only fills hours the provider's guides leave empty. Its times rarely match
        // theirs to the minute: a programme running into the provider's next one is cut where that one
        // starts (the programme on now that the provider no longer lists, 21:05–00:40 before its 00:35).
        let fills = collapse(fallback).compactMap { entry -> EPGEntry? in
            let overlapping = provider.filter { $0.start < entry.end && entry.start < $0.end }
            guard let first = overlapping.min(by: { $0.start < $1.start }) else { return entry }
            guard entry.start < first.start, first.start.timeIntervalSince(entry.start) >= 300 else { return nil }
            return EPGEntry(id: entry.id, title: entry.title, start: entry.start, end: first.start,
                            description: entry.description)
        }
        return (provider + fills).sorted { $0.start < $1.start }
    }

    private static func collapse(_ entries: [EPGEntry]) -> [EPGEntry] {
        var kept: [EPGEntry] = []
        for entry in entries.filter({ $0.end > $0.start }).sorted(by: { $0.start < $1.start }) {
            if let last = kept.last, isSameProgramme(last, entry) {
                if entry.end.timeIntervalSince(entry.start) > last.end.timeIntervalSince(last.start) {
                    kept[kept.count - 1] = entry
                }
            } else {
                kept.append(entry)
            }
        }
        return kept
    }

    /// `fetched` plus the programmes of `old` still on now that it no longer lists (providers drop a
    /// programme from their guide some time after it starts).
    private static func keepingRunning(_ old: [String: [EPGEntry]], in fetched: [String: [EPGEntry]])
        -> [String: [EPGEntry]] {
        let now = Date()
        var guide = fetched
        for (channel, entries) in old {
            let running = entries.filter { entry in
                entry.start <= now && now < entry.end
                    && !(fetched[channel] ?? []).contains { isSameProgramme($0, entry) }
            }
            if !running.isEmpty { guide[channel] = (running + (fetched[channel] ?? [])).sorted { $0.start < $1.start } }
        }
        return guide
    }

    private static func isSameProgramme(_ lhs: EPGEntry, _ rhs: EPGEntry) -> Bool {
        let overlap = min(lhs.end, rhs.end).timeIntervalSince(max(lhs.start, rhs.start))
        let shorter = min(lhs.end.timeIntervalSince(lhs.start), rhs.end.timeIntervalSince(rhs.start))
        return overlap > shorter / 2
    }

    /// What `channel` is showing right now.
    func current(for channel: MediaItem, at date: Date = Date()) -> EPGEntry? {
        entries(for: channel).first { $0.start <= date && date < $0.end }
    }

    /// What `channel` shows after the current programme.
    func next(for channel: MediaItem, at date: Date = Date()) -> EPGEntry? {
        schedule(for: channel, at: date).first { $0.start >= date }
    }

    /// The programme on now, then those starting once it ends: a programme still listed as starting
    /// during the current one (a source whose times are off) is not shown as coming next.
    func schedule(for channel: MediaItem, at date: Date = Date()) -> [EPGEntry] {
        let entries = entries(for: channel)
        let current = entries.first { $0.start <= date && date < $0.end }
        let after = current?.end ?? date
        return (current.map { [$0] } ?? []) + entries.filter { $0.start >= after }
    }

    private static let refreshInterval: TimeInterval = 600
    private static let retryAfterFailure: TimeInterval = 60

    /// Fetches `channel`'s short guide when the whole guide has nothing on now for it. A channel
    /// is asked again at most every 10 minutes, sooner once its last known programme has ended, a
    /// minute later after a failure.
    func loadShortIfNeeded(for channel: MediaItem) async {
        // On the provider's guides only: the fallback guide never stands in for the provider's short guide.
        let providerEntries = Self.merge(guide[channel.id] ?? [], shortGuide[channel.id] ?? [])
        let asked = Date()
        guard channel.kind == .live, let client = shortClient,
              !providerEntries.contains(where: { $0.start <= asked && asked < $0.end }),
              !shortInFlight.contains(channel.id) else { return }
        if let retry = shortRetryAt[channel.id], Date() < retry { return }
        shortInFlight.insert(channel.id)
        defer { shortInFlight.remove(channel.id) }
        // Cancelled while waiting (the row scrolled away): gives up its turn and its in-flight mark, so the
        // row asks again as soon as it's back.
        guard await shortSlots.acquire() else { return }
        defer { shortSlots.release() }
        let generation = shortGeneration
        let entries: [EPGEntry]
        do {
            entries = try await client.shortEPG(for: channel)
        } catch {
            // Cancelled (the row scrolled away) or failed: not a "no guide" answer. Asked again on the
            // row's next appearance, a minute later after a failure.
            if generation == shortGeneration, !Task.isCancelled {
                shortRetryAt[channel.id] = Date().addingTimeInterval(Self.retryAfterFailure)
            }
            return
        }
        guard generation == shortGeneration else { return }
        let now = Date()
        // Providers stop listing a programme some time after it starts: one learnt earlier and still on
        // stays, unless the new answer has a programme at that time.
        let running = (shortGuide[channel.id] ?? []).filter { old in
            old.start <= now && now < old.end && !entries.contains { Self.isSameProgramme($0, old) }
        }
        let kept = (entries.filter { $0.end > now } + running).sorted { $0.start < $1.start }
        // Again in 10 minutes, or once the last known programme ends if that's sooner (never under a minute).
        let refresh = min(now.addingTimeInterval(Self.refreshInterval), kept.last?.end ?? .distantFuture)
        shortRetryAt[channel.id] = max(refresh, now.addingTimeInterval(Self.retryAfterFailure))
        if !kept.isEmpty || shortGuide[channel.id] != nil {
            shortGuide[channel.id] = kept
            merged[channel.id] = nil
        }
    }

    /// Loads the fallback guide for the provider's channels in the background (cached for 12 hours); called
    /// with the provider's guide and when the fallback source changes.
    func refreshFallback(using store: AppStore, force: Bool = false) {
        guard let provider = store.selectedProvider, FallbackGuideSource.current != .off, !Demo.isOn else {
            fallback = [:]
            fallbackProviderID = nil
            return
        }
        let channels = store.liveItems
        guard !channels.isEmpty else { return }
        // The download and the parse can't be stopped midway: never two at once for the same guide.
        let request = "\(provider.id)-\(FallbackGuideSource.current.rawValue)"
        guard fallbackInFlight != request else { return }
        if fallbackProviderID != provider.id {
            fallback = [:]
            fallbackProviderID = provider.id
        }
        fallbackInFlight = request
        isLoadingFallback = true
        Task {
            defer {
                if fallbackInFlight == request {
                    fallbackInFlight = nil
                    isLoadingFallback = false
                }
            }
            let loaded = await FallbackGuide.load(for: channels, providerID: provider.id, force: force)
            // A failure keeps what was shown; another provider's answer is dropped.
            guard let loaded, store.selectedProvider?.id == provider.id,
                  "\(provider.id)-\(FallbackGuideSource.current.rawValue)" == request else { return }
            fallback = loaded
        }
    }

    private var fallbackProviderID: Provider.ID?

    /// Loads the selected provider's guide: from the cache while it's fresh, otherwise from the
    /// provider (a stale cache is shown meanwhile). `force` always downloads it.
    func refresh(using store: AppStore, force: Bool = false) async {
        refreshFallback(using: store, force: force)
        if store.selectedProvider?.id != providerID || shortClient == nil {
            shortGuide = [:]
            shortRetryAt = [:]
            merged.removeAll()
            shortGeneration += 1
            shortClient = store.selectedProvider.map { store.client(for: $0) }
        }
        guard let provider = store.selectedProvider, lifetime > 0, !Demo.isOn else {
            providerID = store.selectedProvider?.id
            guide = [:]
            updatedAt = nil
            return
        }
        if providerID != provider.id {
            providerID = provider.id
            guide = [:]
            updatedAt = nil
        }
        if !force, let cached = await Cache.load(providerID: provider.id), providerID == provider.id {
            guide = cached.guide
            updatedAt = cached.savedAt
            if Date().timeIntervalSince(cached.savedAt) < lifetime { return }
        }
        guard !isLoading, !store.liveItems.isEmpty else { return }
        isLoading = true
        lastError = nil
        defer { isLoading = false }
        do {
            let fetched = try await store.client(for: provider).fullEPG(for: store.liveItems)
            guard providerID == provider.id else { return }
            // An empty answer most likely means the provider has no full guide: keep what is shown.
            if !fetched.isEmpty || guide.isEmpty {
                guide = Self.keepingRunning(guide, in: fetched)
                updatedAt = Date()
                if !fetched.isEmpty { Cache.save(fetched, providerID: provider.id) }
            }
        } catch {
            lastError = error.localizedDescription
        }
    }

    /// One JSON file per provider in Caches/EPG.
    private enum Cache {
        struct Entry: Codable {
            let savedAt: Date
            let guide: [String: [EPGEntry]]
        }

        static func load(providerID: UUID) async -> Entry? {
            let url = fileURL(providerID)
            return await Task.detached(priority: .userInitiated) {
                guard let data = try? Data(contentsOf: url) else { return nil }
                return try? JSONDecoder().decode(Entry.self, from: data)
            }.value
        }

        static func save(_ guide: [String: [EPGEntry]], providerID: UUID) {
            let url = fileURL(providerID)
            let entry = Entry(savedAt: Date(), guide: guide)
            Task.detached(priority: .utility) {
                guard let data = try? JSONEncoder().encode(entry) else { return }
                try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                         withIntermediateDirectories: true)
                try? data.write(to: url, options: .atomic)
            }
        }

        static func removeAll() {
            try? FileManager.default.removeItem(at: directory)
        }

        private static var directory: URL {
            URL.cachesDirectory.appending(path: "EPG", directoryHint: .isDirectory)
        }

        private static func fileURL(_ providerID: UUID) -> URL {
            directory.appending(path: "\(providerID.uuidString).json")
        }
    }
}

/// At most `limit` tasks past `acquire()` at once; the others wait their turn, in order. A task
/// cancelled while waiting leaves the line.
@MainActor
final class AsyncLimiter {
    private let limit: Int
    private var running = 0
    private var waiting: [(id: UUID, continuation: CheckedContinuation<Bool, Never>)] = []

    init(limit: Int) {
        self.limit = limit
    }

    /// True once the task holds a slot (to `release()`), false when it was cancelled before.
    func acquire() async -> Bool {
        guard !Task.isCancelled else { return false }
        if running < limit {
            running += 1
            return true
        }
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                waiting.append((id, continuation))
            }
        } onCancel: {
            Task { @MainActor in self.leave(id) }
        }
    }

    /// Hands the slot to the next waiting task, else frees it.
    func release() {
        if waiting.isEmpty {
            running -= 1
        } else {
            waiting.removeFirst().continuation.resume(returning: true)
        }
    }

    private func leave(_ id: UUID) {
        guard let index = waiting.firstIndex(where: { $0.id == id }) else { return }
        waiting.remove(at: index).continuation.resume(returning: false)
    }
}
