import SwiftUI

/// What Home presents: a title's detail, possibly starting it straight away.
struct DetailSelection: Identifiable {
    let item: MediaItem
    var autoplay = false
    var id: String { item.id + (autoplay ? "#play" : "") }
}

/// One shelf of Home, worked out once per catalogue change rather than on every redraw.
struct HomeRow: Identifiable, Hashable {
    let id: String
    let title: String
    let kind: MediaKind
    /// The list "See All" opens; nil for a catch-all row (all the series).
    let categoryId: String?
    let items: [MediaItem]
    var isRanked = false
    /// My List and Continue Watching of the Movies or Series tab: that kind only (Home: both).
    var onlyKind: MediaKind?

    /// My List: the favorite movies and series, all of them in "See All".
    static func myList(_ items: [MediaItem], kind: MediaKind? = nil) -> HomeRow {
        HomeRow(id: myListID, title: String(localized: "My List"), kind: kind ?? .movie, categoryId: nil, items: items,
                onlyKind: kind)
    }

    static let myListID = "my-list"

    /// Continue Watching, all of it in "See All", with each title's progress.
    static func continueWatching(_ items: [MediaItem], kind: MediaKind? = nil) -> HomeRow {
        HomeRow(id: continueWatchingID, title: String(localized: "Continue Watching"), kind: kind ?? .movie,
                categoryId: nil, items: items, onlyKind: kind)
    }

    static let continueWatchingID = "continue-watching"

    static func == (lhs: HomeRow, rhs: HomeRow) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// Landing page: Continue Watching, My List, then each kind's Top 10 and lists (movies, then series).
struct HomeView: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var layout: HomeLayoutStore
    @State private var selection: DetailSelection?
    @State private var seeAll: HomeRow?

    @State private var rows: [HomeRow] = []

    private static let rowLength = 25

    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// Larger posters on iPad, where the phone's leave the screen half empty.
    private var rowPosterWidth: CGFloat { sizeClass == .regular ? 160 : Theme.rowPosterWidth }
    #else
    private var rowPosterWidth: CGFloat { Theme.rowPosterWidth }
    #endif

    /// What the rows are built from: a new catalogue, other filters or other chosen lists.
    private struct Inputs: Hashable {
        let updatedAt: Date?
        let movies: Int
        let series: Int
        let firstMovie: String?
        let firstSeries: String?
        let lists: [String]
        let categories: Int
    }

    private var inputs: Inputs {
        Inputs(updatedAt: store.catalogUpdatedAt, movies: store.movieItems.count, series: store.seriesItems.count,
               firstMovie: store.movieItems.first?.id, firstSeries: store.seriesItems.first?.id,
               lists: layout.listKeys, categories: store.movieCategories.count + store.seriesCategories.count)
    }

    /// Nothing to show yet: launch or a provider switch, before its lists arrive.
    private var isWaitingForCatalog: Bool {
        store.isLoading && store.liveItems.isEmpty && store.movieItems.isEmpty && store.seriesItems.isEmpty
    }

    var body: some View {
        NavigationStack {
            content
                .background(SectionBackdrop())
                // In a task of its own: the pull to refresh's task can be cancelled while the lists redraw, which
                // cancelled the requests and showed "cancelled" as an error.
                .refreshableIfSupported { await Task { await store.reload(force: true) }.value }
                .providerToolbar(barHasTitle: false)
                .navigationDestination(item: $seeAll) { row in
                    HomeListGrid(row: row) { selection = DetailSelection(item: $0) }
                }
                .detailPresentation(item: $selection) { selection in
                    MediaDetailView(item: selection.item, autoplay: selection.autoplay)
                }
                .onChange(of: inputs, initial: true) { rebuild() }
                #if os(tvOS)
                // A Top Shelf title, once its provider's lists are in.
                .onChange(of: store.topShelfRequest, initial: true) { openTopShelfSelection() }
                .onChange(of: store.isPreparing) { openTopShelfSelection() }
                .onChange(of: store.catalogUpdatedAt) { openTopShelfSelection() }
                #endif
        }
    }

    #if os(tvOS)
    private func openTopShelfSelection() {
        guard let picked = store.takeTopShelfSelection() else { return }
        seeAll = nil
        selection = picked
    }
    #endif

    @ViewBuilder
    private var content: some View {
        if isWaitingForCatalog {
            // In place of Home only: the tabs and the provider switcher stay.
            HomeSkeleton(posterWidth: rowPosterWidth)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Self.rowSpacing) {
                    shelves
                }
                .padding(.top, Self.topPadding)
                .padding(.bottom, Self.bottomPadding)
            }
            #if os(tvOS)
            .scrollClipDisabled()
            #endif
        }
    }

    #if os(tvOS)
    private static let rowSpacing: CGFloat = 10
    private static let topPadding: CGFloat = 40
    private static let bottomPadding: CGFloat = 60
    #else
    private static let rowSpacing: CGFloat = 26
    private static let topPadding: CGFloat = 8
    private static let bottomPadding: CGFloat = 40
    #endif

    /// The rows.
    @ViewBuilder
    private var shelves: some View {
        if let error = store.lastError {
            ErrorBanner(message: error) { Task { await store.reload(force: true) } }
        }

        let favorites = store.favorites(nil).filter { $0.kind != .live }
        HomeHeader(onMyList: favorites.isEmpty ? nil : { seeAll = HomeRow.myList(favorites) })

        // Continue Watching, My List, then each kind's Top 10 and its lists (movies, then series).
        let continueWatching = store.continueWatching(nil)
        ContinueWatchingRow(entries: continueWatching, posterWidth: rowPosterWidth,
                            onSeeAll: { seeAll = HomeRow.continueWatching(continueWatching.map(\.item)) },
                            onSelect: { selection = DetailSelection(item: $0) })

        if !favorites.isEmpty {
            MediaRow(title: String(localized: "My List"), items: favorites, posterWidth: rowPosterWidth,
                     onSeeAll: { seeAll = HomeRow.myList(favorites) },
                     onSelect: { selection = DetailSelection(item: $0) })
        }

        ForEach(rows) { row in
            MediaRow(title: row.title, items: row.items, posterWidth: rowPosterWidth, isRanked: row.isRanked,
                     onSeeAll: row.isRanked ? nil : { seeAll = row }) {
                selection = DetailSelection(item: $0)
            }
        }

    }

    // MARK: - Rows

    private func rebuild() {
        rows = Self.buildRows(store: store, layout: layout)
    }

    /// For movies then series: the Top 10, then the lists chosen in Settings › Home lists (else the first six movie
    /// lists, or all the series).
    private static func buildRows(store: AppStore, layout: HomeLayoutStore) -> [HomeRow] {
        var rows: [HomeRow] = []
        for kind in [MediaKind.movie, .series] {
            let items = store.items(for: kind)
            guard !items.isEmpty else { continue }
            // One pass over the catalogue, rather than a filter per row.
            var byList: [String: [MediaItem]] = [:]
            for item in items {
                for id in item.categoryIds where byList[id, default: []].count < rowLength {
                    byList[id, default: []].append(item)
                }
            }
            var kindRows: [HomeRow] = []
            if let chosen = layout.chosen(among: store.listOptions[kind] ?? []) {
                for option in chosen {
                    let id = HomeLayoutStore.categoryID(of: option.key)
                    if let listItems = byList[id], !listItems.isEmpty {
                        kindRows.append(HomeRow(id: option.key, title: option.name, kind: kind, categoryId: id,
                                                items: listItems))
                    }
                }
            } else if kind == .series {
                kindRows.append(HomeRow(id: "series", title: String(localized: "Series"), kind: kind, categoryId: nil,
                                        items: Array(items.prefix(rowLength))))
            } else {
                // No catch-all "Movies" row: the first lists say more.
                for category in store.movieCategories {
                    guard kindRows.count < 6 else { break }
                    if let listItems = byList[category.id], !listItems.isEmpty {
                        kindRows.append(HomeRow(id: "movie|" + category.id, title: category.name, kind: kind,
                                                categoryId: category.id, items: listItems))
                    }
                }
            }
            if let top = topTen(items, kind: kind) {
                kindRows.insert(top, at: 0)
            }
            rows += kindRows
        }
        return rows
    }

    /// The ten best-rated titles with artwork; the provider's first ten (its newest, usually) when it rates too few.
    private static func topTen(_ items: [MediaItem], kind: MediaKind) -> HomeRow? {
        let withArtwork = items.filter { $0.posterURL != nil }
        let rated = withArtwork.filter { ($0.rating ?? 0) > 0 }
        let top = rated.count >= 10 ? Array(rated.sorted { ($0.rating ?? 0) > ($1.rating ?? 0) }.prefix(10))
            : Array(withArtwork.prefix(10))
        guard top.count >= 5 else { return nil }
        let title = kind == .movie ? String(localized: "Top 10 Movies") : String(localized: "Top 10 Series")
        return HomeRow(id: "top10|\(kind.rawValue)", title: title, kind: kind, categoryId: nil, items: top,
                       isRanked: true)
    }
}

// MARK: - See All

/// A row's whole list as a grid of posters: Home's "See All", and My List / Continue Watching in Movies and Series.
struct HomeListGrid: View {
    private struct ListInputs: Equatable {
        let favorites: [String]
        /// Continue Watching's titles, in order (a removed one goes; a newly started one comes first).
        let started: [String]
    }

    @EnvironmentObject private var store: AppStore
    let row: HomeRow
    let onSelect: (MediaItem) -> Void
    @State private var items: [MediaItem] = []
    /// Continue Watching: each title's progress, by item id.
    @State private var progress: [String: PlaybackProgress] = [:]

    private var listInputs: ListInputs {
        ListInputs(favorites: store.favoriteIDs,
                   started: row.id == HomeRow.continueWatchingID ? store.continueWatching(row.onlyKind).map(\.item.id) : [])
    }

    private var columns: [GridItem] {
        [GridItem(.adaptive(minimum: Theme.posterWidth, maximum: Theme.posterWidth * 1.4),
                  spacing: LockupMetrics.gridSpacing)]
    }

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: LockupMetrics.gridRowSpacing) {
                ForEach(items) { item in
                    Button { onSelect(item) } label: {
                        if let entry = progress[item.id] {
                            PosterCard(item: item, progress: entry.fraction, subtitle: entry.episodeLabel)
                        } else {
                            PosterCard(item: item)
                        }
                    }
                    .lockupButtonStyle()
                    .favoriteContextMenu(item, inContinueWatching: row.id == HomeRow.continueWatchingID)
                }
            }
            .padding()
        }
        .background(AppBackdrop())
        .navigationTitle(row.title)
        // My List and Continue Watching follow their titles as they change (removed here, added from a detail).
        .onChange(of: listInputs, initial: true) {
            if row.id == HomeRow.myListID {
                items = store.favorites(row.onlyKind).filter { $0.kind != .live }
            } else if row.id == HomeRow.continueWatchingID {
                let entries = store.continueWatching(row.onlyKind)
                items = entries.map(\.item)
                progress = Dictionary(entries.map { ($0.item.id, $0.progress) }, uniquingKeysWith: { first, _ in first })
            } else if items.isEmpty {
                let all = store.items(for: row.kind)
                items = row.categoryId.map { id in all.filter { $0.belongs(to: id) } } ?? all
            }
        }
    }
}

struct ErrorBanner: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .multilineTextAlignment(.center)
            Button("Retry", action: retry)
                .buttonStyle(.bordered)
        }
        .frame(maxWidth: .infinity)
        .padding()
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal)
    }
}

extension View {
    @ViewBuilder
    func refreshableIfSupported(_ action: @escaping @Sendable () async -> Void) -> some View {
        #if os(iOS)
        self.refreshable(action: action)
        #else
        self
        #endif
    }
}
