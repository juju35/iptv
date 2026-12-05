import Combine
import Foundation

/// Central observable store: providers, their clients, and loaded content.
@MainActor
final class AppStore: ObservableObject {
    @Published var providers: [Provider] = [] {
        didSet { persistProviders() }
    }
    @Published var selectedProviderID: Provider.ID? {
        didSet {
            if !Demo.isOn { UserDefaults.standard.set(selectedProviderID?.uuidString, forKey: Self.selectedKey) }
            Task { await reload() }
        }
    }

    // Content after the language / quality filters; the unfiltered catalog is in `catalog`.
    @Published private(set) var liveCategories: [ContentCategory] = []
    @Published private(set) var movieCategories: [ContentCategory] = []
    @Published private(set) var seriesCategories: [ContentCategory] = []
    @Published private(set) var liveItems: [MediaItem] = []
    @Published private(set) var movieItems: [MediaItem] = []
    @Published private(set) var seriesItems: [MediaItem] = []

    /// Languages to hide, matched against category names and item names (see `ContentTags`).
    @Published var hiddenLanguages: Set<String> {
        didSet { persistFilters(); applyFilters() }
    }
    /// Live channel qualities to hide.
    @Published var hiddenQualities: Set<String> {
        didSet { persistFilters(); applyFilters() }
    }
    /// Lists (categories) to hide, as `<provider id>|<kind>|<category id>` (see `CategoryListOption.key`).
    @Published var hiddenCategories: Set<String> {
        didSet { persistFilters(); applyFilters() }
    }
    /// Hide live channels and lists named "test" (see `ContentTags.isTest`).
    @Published var hidesTestChannels: Bool {
        didSet { persistFilters(); applyFilters() }
    }
    /// List names without their special characters (★, emojis, |) nor stray spaces; on by default.
    @Published var cleansListNames: Bool {
        didSet { persistFilters(); applyFilters() }
    }
    /// Text removed from list names for display ("FR |", "VIP"…); synced through iCloud.
    @Published var listNameRemovals: [String] {
        didSet {
            if !Demo.isOn { listNameRemovalsSync.save(listNameRemovals) }
            applyFilters()
        }
    }
    let listNameRemovalsSync = CloudStringListStore(key: CloudStringListStore.listNameRemovalsKey)
    /// The selected provider's lists of each kind, hidden ones included, offered in Settings.
    @Published private(set) var listOptions: [MediaKind: [CategoryListOption]] = [:]
    /// Tags found in the current provider's catalog, offered in Settings.
    @Published private(set) var languageOptions: [ContentTags.Option] = []
    @Published private(set) var qualityOptions: [ContentTags.Option] = []

    /// Everything the provider returned, before filtering.
    private(set) var catalog = Catalog() {
        didSet { uniqueItems = nil }
    }
    /// `catalog`'s items once each (see `mergingDuplicates`), worked out once per catalog rather than at every
    /// filter change.
    private var uniqueItems: [MediaKind: [MediaItem]]?
    /// Provider `catalog` belongs to, so switching providers doesn't show the previous lists.
    private var catalogProviderID: Provider.ID?
    /// When the shown lists were fetched from the provider (from the cache or just now).
    @Published private(set) var catalogUpdatedAt: Date?
    /// Kinds the provider has nothing of (before filtering), so their tabs can be hidden.
    /// Empty until the lists are known: tabs stay while loading or after a failed load.
    @Published private(set) var missingKinds: Set<MediaKind> = []

    /// How long cached lists are used without asking the provider; 0 disables the cache.
    @Published var cacheLifetime: TimeInterval {
        didSet {
            UserDefaults.standard.set(cacheLifetime, forKey: Self.cacheLifetimeKey)
            if cacheLifetime == 0 { CatalogCache.removeAll() }
        }
    }
    private static let cacheLifetimeKey = "iptv.cacheLifetime"
    /// Visible items by id, to resolve Continue Watching entries and favorites.
    private(set) var visibleItemsById: [String: MediaItem] = [:]
    /// The loaded items the filters hide (hidden lists, languages…): Continue Watching leaves them out too.
    private(set) var hiddenItemIds: Set<String> = []

    /// Watch progress by `PlaybackProgress.key`, synced through iCloud.
    /// Written by recordProgress / removeFromContinueWatching (AppStore+Progress.swift) and the iCloud merge.
    @Published var playbackProgress: [String: PlaybackProgress] = [:]
    let progressSync = PlaybackProgressSyncStore()

    #if os(tvOS)
    /// A Continue Watching title picked on the Top Shelf, until Home opens it (TopShelfPublisher.swift).
    @Published var topShelfRequest: TopShelfRequest?
    /// Bumped by each Top Shelf link: back to the Home tab.
    @Published var topShelfOpenings = 0
    #endif

    /// Favorite channels, movies and series (`MediaItem.id`s), most recently added first; synced through iCloud.
    @Published var favoriteIDs: [String] = []
    let favoritesSync = CloudStringListStore(key: CloudStringListStore.favoritesKey)

    /// Players on screen: Live TV's preview stops meanwhile, providers often allow a single stream at a time.
    @Published var playersShown = 0

    /// Subscription details by provider, refreshed when Settings opens and kept between launches.
    @Published var accountInfo: [Provider.ID: AccountInfo] =
        (UserDefaults.standard.data(forKey: "iptv.accountInfo"))
            .flatMap { try? JSONDecoder().decode([Provider.ID: AccountInfo].self, from: $0) } ?? [:]

    @Published var isLoading = false
    /// The selected provider's lists aren't on screen yet (launch, provider switch): a splash covers the
    /// app meanwhile, as it can't be used and its first lists take a moment to build.
    @Published private(set) var isPreparing = true

    /// The splash's way out when the provider is slow to answer: the app shows what it has meanwhile.
    func stopPreparing() {
        isPreparing = false
    }
    /// Fresh install signed in to iCloud: its providers haven't arrived yet (see `ProviderSyncStore`).
    @Published var isWaitingForCloudProviders = false
    @Published var lastError: String?

    var clients: [Provider.ID: IPTVClient] = [:] // Not private: see AppStore+Providers.swift.
    var isLeavingDemo = false
    let syncStore = ProviderSyncStore()

    static let selectedKey = "iptv.selectedProvider"
    /// Where the recently watched live channels were kept before they were removed.
    private static let legacyRecentChannelsKey = "iptv.recentChannels"
    let filterSync = FilterSyncStore()

    var selectedProvider: Provider? {
        providers.first { $0.id == selectedProviderID } ?? providers.first
    }

    init() {
        // Screenshot mode shows everything and leaves the user's iCloud filters alone.
        let filters = Demo.isOn ? FilterSyncStore.Filters() : filterSync.load()
        hiddenLanguages = filters.hiddenLanguages
        hiddenQualities = filters.hiddenQualities
        hiddenCategories = filters.hiddenCategories
        hidesTestChannels = filters.hidesTestChannels
        cleansListNames = filters.cleansListNames
        listNameRemovals = Demo.isOn ? [] : listNameRemovalsSync.load()
        cacheLifetime = UserDefaults.standard.object(forKey: Self.cacheLifetimeKey) as? TimeInterval
            ?? CatalogCache.defaultLifetime
        if !Demo.isOn {
            favoriteIDs = favoritesSync.load()
            favoritesSync.onExternalChange = { [weak self] remote in
                Task { @MainActor in
                    guard let self, self.favoriteIDs != remote else { return }
                    self.favoriteIDs = remote
                }
            }
            // The recently watched channels are gone: free their room in iCloud.
            NSUbiquitousKeyValueStore.default.removeObject(forKey: Self.legacyRecentChannelsKey)
            UserDefaults.standard.removeObject(forKey: Self.legacyRecentChannelsKey)
            listNameRemovalsSync.onExternalChange = { [weak self] remote in
                Task { @MainActor in
                    guard let self, self.listNameRemovals != remote else { return }
                    self.listNameRemovals = remote
                }
            }
            filterSync.onExternalChange = { [weak self] remote in
                Task { @MainActor in self?.applyExternal(remote) }
            }
            playbackProgress = PlaybackProgress.merged(progressSync.load(), into: [:])
            progressSync.onExternalChange = { [weak self] remote in
                Task { @MainActor in
                    guard let self else { return }
                    self.playbackProgress = PlaybackProgress.merged(remote, into: self.playbackProgress)
                }
            }
        }
        if Demo.isOn {
            // Screenshot mode: one made-up provider, nothing read from or written to iCloud.
            providers = [Demo.provider]
            selectedProviderID = Demo.provider.id
            return
        }
        providers = syncStore.load()
        if let raw = UserDefaults.standard.string(forKey: Self.selectedKey),
           let id = UUID(uuidString: raw) {
            selectedProviderID = id
        } else {
            selectedProviderID = providers.first?.id
        }
        syncStore.onExternalChange = { [weak self] remote in
            Task { @MainActor in self?.applyExternal(remote) }
        }
        isWaitingForCloudProviders = providers.isEmpty && syncStore.waitForCloud(timeout: 15) { [weak self] in
            Task { @MainActor in self?.isWaitingForCloudProviders = false }
        }
    }

    // MARK: - Persistence (iCloud KVS + UserDefaults fallback)

    private func persistProviders() {
        guard !Demo.isOn, !isLeavingDemo else { return }
        syncStore.save(providers)
    }

    private func persistFilters() {
        guard !Demo.isOn else { return }
        filterSync.save(FilterSyncStore.Filters(hiddenLanguages: hiddenLanguages, hiddenQualities: hiddenQualities,
                                                hiddenCategories: hiddenCategories,
                                                hidesTestChannels: hidesTestChannels,
                                                cleansListNames: cleansListNames))
    }

    /// Applies filters changed on another device via iCloud.
    func applyExternal(_ remote: FilterSyncStore.Filters) {
        if hiddenLanguages != remote.hiddenLanguages { hiddenLanguages = remote.hiddenLanguages }
        if hiddenQualities != remote.hiddenQualities { hiddenQualities = remote.hiddenQualities }
        if hiddenCategories != remote.hiddenCategories { hiddenCategories = remote.hiddenCategories }
        if hidesTestChannels != remote.hidesTestChannels { hidesTestChannels = remote.hidesTestChannels }
        if cleansListNames != remote.cleansListNames { cleansListNames = remote.cleansListNames }
    }

    /// Merges providers changed on another device via iCloud.
    private func applyExternal(_ remote: [Provider]) {
        if !remote.isEmpty { endDemo() } // The user's providers came from iCloud: they replace the demo.
        guard !Demo.isOn, remote != providers else { return }
        // Edited elsewhere (URL, credentials…): their cached lists may be wrong.
        for provider in remote where providers.first(where: { $0.id == provider.id }) != provider {
            CatalogCache.remove(providerID: provider.id)
        }
        clients.removeAll()
        providers = remote
        if let selected = selectedProviderID, !remote.contains(where: { $0.id == selected }) {
            selectedProviderID = remote.first?.id
        } else {
            Task { await reload() }
        }
    }

    // MARK: - Loading

    /// Loads the selected provider's lists: from the cache while it is fresh, otherwise from the
    /// provider (an expired cache is shown meanwhile). `force` always asks the provider.
    func reload(force: Bool = false) async {
        guard let provider = selectedProvider else {
            catalog = Catalog()
            catalogProviderID = nil
            catalogUpdatedAt = nil
            applyFilters()
            isPreparing = false
            return
        }
        if catalogProviderID != provider.id {
            if !isPreparing {
                isPreparing = true
                // Lets the splash show before the old lists go and the new ones are built.
                try? await Task.sleep(for: .milliseconds(80))
                guard selectedProvider?.id == provider.id else { return }
            }
            // Don't keep showing another provider's lists.
            catalog = Catalog()
            catalogProviderID = provider.id
            catalogUpdatedAt = nil
            applyFilters()
        }
        // Whatever happens below (cache, download, failure), the splash goes once this provider's turn ends.
        defer { if selectedProvider?.id == provider.id { isPreparing = false } }
        // From the start, cache read included: Home shows "Loading" while nothing is there yet.
        isLoading = true
        defer { isLoading = false }
        let usesCache = cacheLifetime > 0 && !Demo.isOn
        if usesCache, !force, let cached = await CatalogCache.load(providerID: provider.id),
           selectedProvider?.id == provider.id {
            catalog = cached.catalog
            catalogUpdatedAt = cached.savedAt
            applyFilters()
            // The cached lists are on screen: the app is usable while they're refreshed.
            isPreparing = false
            if Date().timeIntervalSince(cached.savedAt) < cacheLifetime { return }
        }

        lastError = nil

        let client = client(for: provider)
        do {
            try await client.authenticate()
            async let liveCats = client.categories(for: .live)
            async let movieCats = client.categories(for: .movie)
            async let seriesCats = client.categories(for: .series)
            async let live = client.items(kind: .live, categoryId: nil)
            async let movies = client.items(kind: .movie, categoryId: nil)
            async let series = client.items(kind: .series, categoryId: nil)

            let fetched = Catalog(
                liveCategories: (try? await liveCats) ?? [],
                movieCategories: (try? await movieCats) ?? [],
                seriesCategories: (try? await seriesCats) ?? [],
                liveItems: (try? await live) ?? [],
                movieItems: (try? await movies) ?? [],
                seriesItems: (try? await series) ?? []
            )
            // The user may have switched providers while this one was loading.
            guard selectedProvider?.id == provider.id else { return }
            // An empty answer is more likely a portal hiccup than an empty catalog:
            // keep what is shown (and cached) rather than wiping it.
            if !fetched.isEmpty || catalog.isEmpty {
                catalog = fetched
                catalogUpdatedAt = Date()
                if usesCache, !fetched.isEmpty { CatalogCache.save(fetched, providerID: provider.id) }
            }
        } catch where error is CancellationError || (error as? URLError)?.code == .cancelled {
            // Cancelled by the caller, not a provider failure: "cancelled" showed up as the error after a pull
            // to refresh.
        } catch {
            lastError = error.localizedDescription
        }
        applyFilters()
    }

    func items(for kind: MediaKind) -> [MediaItem] {
        switch kind {
        case .live: return liveItems
        case .movie: return movieItems
        case .series: return seriesItems
        }
    }

    func categories(for kind: MediaKind) -> [ContentCategory] {
        switch kind {
        case .live: return liveCategories
        case .movie: return movieCategories
        case .series: return seriesCategories
        }
    }

    func categoryName(_ id: String?, kind: MediaKind) -> String {
        guard let id else { return String(localized: "Other") }
        return categories(for: kind).first { $0.id == id }?.name ?? String(localized: "Other")
    }
}

// MARK: - Playback, favorites and progress

extension AppStore {
    // MARK: - Filters

    /// Kinds the provider has nothing of, once its lists are known (their tabs are hidden).
    private func updateMissingKinds() {
        var missing: Set<MediaKind> = []
        if catalogUpdatedAt != nil {
            if catalog.movieItems.isEmpty { missing.insert(.movie) }
            if catalog.seriesItems.isEmpty { missing.insert(.series) }
        }
        if missing != missingKinds { missingKinds = missing }
    }

    /// Recomputes the published content and the available tags from `catalog`.
    private func applyFilters() {
        updateMissingKinds()

        let categoryLanguage = categoryLanguages()
        // An item's own tag ("… (VOSTFR)") wins over its category's ("FR | Movies").
        func language(of item: MediaItem) -> String? {
            ContentTags.language(of: item.name) ?? item.categoryId.flatMap { categoryLanguage[$0] }
        }

        let unique = uniqueCatalogItems()
        let (catalogLive, catalogMovies, catalogSeries) = (unique[.live] ?? [], unique[.movie] ?? [], unique[.series] ?? [])
        let allItems = catalogLive + catalogMovies + catalogSeries
        languageOptions = ContentTags.options(allItems.compactMap(language(of:)))
        qualityOptions = ContentTags.options(catalogLive.compactMap { ContentTags.quality(of: $0.name) })

        let removals = listNameRemovals
        let cleans = cleansListNames
        // Cleaned by default; turned off, names stay as sent unless a text is to be taken out.
        func displayName(_ name: String) -> String {
            cleans || !removals.isEmpty ? ContentTags.cleanedName(name, removing: removals) : name
        }
        func displayed(_ category: ContentCategory) -> ContentCategory {
            ContentCategory(id: category.id, name: displayName(category.name))
        }

        let provider = catalogProviderID
        let hiddenLists = hiddenCategories
        func isHiddenList(_ kind: MediaKind, _ categoryId: String) -> Bool {
            hiddenLists.contains(CategoryListOption.key(provider: provider, kind: kind, category: categoryId))
        }
        updateListOptions(provider: provider, displayName: displayName, items: unique)

        let (hiddenLanguages, hiddenQualities) = (self.hiddenLanguages, self.hiddenQualities)
        let hidesTest = hidesTestChannels
        let testLiveLists: Set<String> = hidesTest
            ? Set(catalog.liveCategories.filter { ContentTags.isTest($0.name) }.map(\.id)) : []
        let languageHiddenLists = listsHiddenByLanguage(hiddenLanguages)
        func isVisible(_ item: MediaItem) -> Bool {
            // Hidden as soon as one of its lists is, by hand or by its language: a hidden list's items stay out
            // of "All" and of the search too, whatever their own tag.
            if item.categoryIds.contains(where: { isHiddenList(item.kind, $0) }) { return false }
            if !languageHiddenLists.isEmpty,
               item.categoryIds.contains(where: { languageHiddenLists.contains("\(item.kind.rawValue)-\($0)") }) {
                return false
            }
            if hidesTest, item.kind == .live,
               ContentTags.isTest(item.name) || item.categoryIds.contains(where: testLiveLists.contains) {
                return false
            }
            if let tag = language(of: item), hiddenLanguages.contains(tag) { return false }
            if item.kind == .live, let tag = ContentTags.quality(of: item.name), hiddenQualities.contains(tag) {
                return false
            }
            return true
        }
        func isVisible(_ category: ContentCategory) -> Bool {
            guard let tag = categoryLanguage[category.id] else { return true }
            return !hiddenLanguages.contains(tag)
        }

        liveCategories = catalog.liveCategories
            .filter { isVisible($0) && !isHiddenList(.live, $0.id) && !testLiveLists.contains($0.id) }
            .map(displayed)
        movieCategories = catalog.movieCategories.filter { isVisible($0) && !isHiddenList(.movie, $0.id) }
            .map(displayed)
        seriesCategories = catalog.seriesCategories.filter { isVisible($0) && !isHiddenList(.series, $0.id) }
            .map(displayed)
        liveItems = catalogLive.filter(isVisible)
        movieItems = catalogMovies.filter(isVisible)
        seriesItems = catalogSeries.filter(isVisible)
        updateVisibleIds(allItems: allItems)
    }

    /// Visible items by id, and the loaded ones the filters hide, for Continue Watching and favorites.
    private func updateVisibleIds(allItems: [MediaItem]) {
        visibleItemsById = Dictionary((liveItems + movieItems + seriesItems).map { ($0.id, $0) },
                                      uniquingKeysWith: { first, _ in first })
        hiddenItemIds = Set(allItems.filter { visibleItemsById[$0.id] == nil }.map(\.id))
    }

    /// The lists offered in Settings, with their item counts.
    private func updateListOptions(provider: Provider.ID?, displayName: (String) -> String,
                                   items: [MediaKind: [MediaItem]]) {
        func options(_ kind: MediaKind, _ categories: [ContentCategory], _ items: [MediaItem])
            -> [CategoryListOption] {
            let counts = Dictionary(items.flatMap(\.categoryIds).map { ($0, 1) }, uniquingKeysWith: +)
            return categories.map {
                CategoryListOption(key: CategoryListOption.key(provider: provider, kind: kind, category: $0.id),
                                   name: displayName($0.name), originalName: $0.name, count: counts[$0.id] ?? 0)
            }
        }
        listOptions = [
            .live: options(.live, catalog.liveCategories, items[.live] ?? []),
            .movie: options(.movie, catalog.movieCategories, items[.movie] ?? []),
            .series: options(.series, catalog.seriesCategories, items[.series] ?? []),
        ]
    }

    /// `catalog`'s items once each, by kind. Panels list a stream again for each of its lists, and the copy from a
    /// visible list brought a hidden list's item back into "All" and the search: its lists are merged, so it is
    /// hidden with any of them.
    private func uniqueCatalogItems() -> [MediaKind: [MediaItem]] {
        if let uniqueItems { return uniqueItems }
        let unique: [MediaKind: [MediaItem]] = [.live: Self.mergingDuplicates(catalog.liveItems),
                                                .movie: Self.mergingDuplicates(catalog.movieItems),
                                                .series: Self.mergingDuplicates(catalog.seriesItems)]
        uniqueItems = unique
        return unique
    }

    /// Each id once, where the provider first lists it, with the lists of all its entries: an item listed again
    /// in another list belongs to both, so hiding either one hides it. One pass; an item is only copied when it
    /// comes again with a list it isn't in yet.
    static func mergingDuplicates(_ items: [MediaItem]) -> [MediaItem] {
        var merged: [MediaItem] = []
        merged.reserveCapacity(items.count)
        var position: [String: Int] = [:]
        position.reserveCapacity(items.count)
        for item in items {
            guard let index = position[item.id] else {
                position[item.id] = merged.count
                merged.append(item)
                continue
            }
            let known = merged[index].categoryIds
            let added = item.categoryIds.filter { !known.contains($0) }
            if !added.isEmpty { merged[index].otherCategoryIds = (merged[index].otherCategoryIds ?? []) + added }
        }
        return merged
    }

    // MARK: - Favorites

    func isFavorite(_ item: MediaItem) -> Bool {
        favoriteIDs.contains(item.id)
    }

    func toggleFavorite(_ item: MediaItem) {
        if let index = favoriteIDs.firstIndex(of: item.id) {
            favoriteIDs.remove(at: index)
        } else {
            favoriteIDs.insert(item.id, at: 0)
        }
        if !Demo.isOn { favoritesSync.save(favoriteIDs) }
    }

    /// Visible favorites, most recently added first (`kind` nil for all kinds).
    func favorites(_ kind: MediaKind?) -> [MediaItem] {
        favoriteIDs.compactMap { visibleItemsById[$0] }.filter { kind == nil || $0.kind == kind }
    }
}
