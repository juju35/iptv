import SwiftUI

/// Live TV: categories, channels and what's on side by side on large screens
/// (Mac, iPad, Apple TV); category chips above the channel list on iPhone.
struct LiveTVView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.presentPlayer) private var presentPlayer
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif

    /// Sidebar / chip selection.
    enum ChannelGroup: Hashable {
        case all, favorites
        case category(String)
    }

    @State private var group: ChannelGroup = .all
    /// The provider's first list is selected on entering the tab (it comes back reset each time).
    @State private var pickedFirstList = false
    @State private var search = ""
    /// Channel shown in the info panel (large screens).
    @State private var highlighted: MediaItem?
    /// Channel whose detail sheet is open (iPhone).
    @State private var detailItem: MediaItem?
    @State private var playback: PlaybackRequest?
    @State private var resolvingID: String?
    @State private var playError: String?

    private var isWide: Bool {
        #if os(iOS)
        horizontalSizeClass == .regular
        #else
        true
        #endif
    }

    /// The listed channels and the sidebar's groups, recomputed only when their inputs change: on Apple
    /// TV every focus move re-renders this view, and filtering hundreds of channels on each one made
    /// scrolling crawl.
    @State private var channels: [MediaItem] = []
    @State private var groups: [ChipOption<ChannelGroup>] = []

    private struct ListInputs: Hashable {
        let group: ChannelGroup
        let liveCount: Int
        let firstID: String?
        let lastID: String?
        let categoryCount: Int
        let favoriteIDs: [String]
    }

    private var listInputs: ListInputs {
        ListInputs(group: group, liveCount: store.liveItems.count,
                   firstID: store.liveItems.first?.id, lastID: store.liveItems.last?.id,
                   categoryCount: store.liveCategories.count, favoriteIDs: store.favoriteIDs)
    }

    private func groupChannels() -> [MediaItem] {
        switch group {
        case .all: store.liveItems
        case .favorites: store.favorites(.live)
        case .category(let id): store.liveItems.filter { $0.belongs(to: id) }
        }
    }

    /// Categories that still have channels once filters apply, with their channel counts.
    private func computeGroups() -> [ChipOption<ChannelGroup>] {
        let counts = Dictionary(store.liveItems.flatMap(\.categoryIds).map { ($0, 1) }, uniquingKeysWith: +)
        var options = [ChipOption(id: ChannelGroup.all, title: String(localized: "All Channels"), systemImage: "tv",
                                  count: store.liveItems.count)]
        let favorites = store.favorites(.live).count
        if favorites > 0 {
            options.append(ChipOption(id: .favorites, title: String(localized: "Favorites"), systemImage: "heart.fill", count: favorites))
        }
        options += store.liveCategories.compactMap { category in
            guard let count = counts[category.id] else { return nil }
            return ChipOption(id: .category(category.id), title: category.name, count: count)
        }
        return options
    }

    var body: some View {
        NavigationStack {
            Group {
                if isWide {
                    wideLayout
                } else {
                    compactLayout
                }
            }
            .background(SectionBackdrop())
            .tabScreenTitle(String(localized: "Live TV"))
            .providerToolbar()
            .modifier(BrowseSearch(text: $search, pullsDown: !isWide))
            .detailPresentation(item: $detailItem) { item in
                MediaDetailView(item: item)
            }
            .fullScreenCoverCompat(item: $playback) { request in
                PlayerView(request: request)
            }
        }
        // The search isn't an input: the sidebar and the unsearched list don't change while typing.
        .onChange(of: listInputs, initial: true) {
            groups = computeGroups()
            if !pickedFirstList, let first = groups.first(where: { if case .category = $0.id { true } else { false } }) {
                pickedFirstList = true
                if group == .all {
                    group = first.id
                    return
                }
            }
            if search.isEmpty { channels = groupChannels() }
        }
        .onChange(of: search) {
            if search.isEmpty { channels = groupChannels() }
        }
        .task(id: [AnyHashable(listInputs), AnyHashable(search)]) {
            guard !search.isEmpty else { return }
            if let found = await SearchDebounce.results(groupChannels(), matching: search) { channels = found }
        }
    }

    // MARK: Layouts

    private var wideLayout: some View {
        VStack(alignment: .leading, spacing: 12) {
            #if !os(tvOS)
            SectionHeader(title: String(localized: "Live TV"), section: .live)
            #endif
            HStack(spacing: 0) {
                CategorySidebar(options: groups, selection: $group)
                    .frame(width: Theme.sidebarWidth)
                Divider().overlay(.white.opacity(0.08))
                channelList
                    .frame(minWidth: Theme.channelListMinWidth, maxWidth: Theme.channelListMaxWidth)
                Divider().overlay(.white.opacity(0.08))
                if let channel = highlighted ?? channels.first {
                    ChannelInfoPanel(channel: channel, isResolving: resolvingID == channel.id, error: playError,
                                     // From the tap until the player is gone: between the request and the player's
                                     // appearance, a preview starting again took the decoder (sound, no picture).
                                     pausesPreview: resolvingID != nil || playback != nil) {
                        watch(channel)
                    }
                    .id(channel.id)
                } else {
                    ContentUnavailableView("No channels", systemImage: "tv.slash")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }

    /// The chips scroll with the channels: with them above the list, the navigation bar didn't find the
    /// scroll view and left an empty gap in place of the search field.
    private var compactLayout: some View {
        channelList(header: AnyView(VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: String(localized: "Live TV"), section: .live)
            CategoryChips(options: groups, selection: $group)
        }
        .padding(.vertical, 8)))
    }

    private var channelList: some View {
        channelList(header: nil)
    }

    private func channelList(header: AnyView?) -> some View {
        ChannelList(channels: channels, highlightedID: isWide ? highlightedID : nil, onSelect: select,
                    header: header, search: isWide ? nil : $search) { channel in
            highlighted = channel
            playError = nil
        }
        .onChange(of: group) { _, _ in highlighted = nil }
    }

    private var highlightedID: String? { (highlighted ?? channels.first)?.id }

    // MARK: Actions

    /// Large screens: the first click shows the channel's programme, the second one plays it.
    /// iPhone: opens the channel's detail sheet. Apple TV: plays it (focus shows the programme).
    private func select(_ channel: MediaItem) {
        #if os(tvOS)
        // Focus already shows the channel's programme.
        watch(channel)
        #else
        guard isWide else {
            detailItem = channel
            return
        }
        if channel.id == highlightedID {
            watch(channel)
        } else {
            highlighted = channel
            playError = nil
        }
        #endif
    }

    private func watch(_ channel: MediaItem) {
        guard resolvingID == nil else { return }
        resolvingID = channel.id
        playError = nil
        Task { @MainActor in
            defer { resolvingID = nil }
            do {
                var request = try await store.playbackRequest(for: channel)
                request.channelList = channels
                if let presentPlayer { presentPlayer(request) } else { playback = request }
            } catch {
                playError = error.localizedDescription
            }
        }
    }
}

// MARK: - Channel row

/// Logo, name, category and quality of a channel.
struct ChannelRow: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var guide: EPGStore
    let channel: MediaItem
    var isHighlighted = false

    var body: some View {
        HStack(spacing: 12) {
            ChannelLogo(channel: channel)
                .frame(width: Theme.channelLogoWidth, height: Theme.channelLogoWidth * 0.6)
            VStack(alignment: .leading, spacing: 2) {
                Text(channel.name)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                // What's on from the guide, else the channel's list.
                TimelineView(.everyMinute) { context in
                    let now = guide.current(for: channel, at: context.date)
                    Group {
                        if let now {
                            ProgrammeLine(entry: now, date: context.date)
                        } else if let next = guide.next(for: channel, at: context.date),
                                  next.start.timeIntervalSince(context.date) < 6 * 3600 {
                            // The provider no longer lists what's on: say what comes next and when.
                            UpcomingLine(entry: next)
                        } else {
                            Text(store.categoryName(channel.categoryId, kind: .live))
                                .font(.caption)
                                .foregroundStyle(Theme.textSecondary)
                                .lineLimit(1)
                        }
                    }
                    // Asks for the channel's short guide when nothing is on: on appearance, once the guide
                    // is ready to (a row shown before it was), and when the programme on now ends.
                    .task(id: "\(channel.id)-\(guide.shortGeneration)-\(now?.id ?? "-")") {
                        await guide.loadShortIfNeeded(for: channel)
                    }
                }
            }
            Spacer(minLength: 8)
            if let quality = ContentTags.quality(of: channel.name) {
                QualityBadge(text: quality)
            }
            if store.isFavorite(channel) {
                Image(systemName: "heart.fill")
                    .font(.caption)
                    .foregroundStyle(Theme.accent)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        #if os(tvOS)
        // The card button style draws the platter and the focus; the channel on show keeps a quiet fill.
        .background(
            RoundedRectangle(cornerRadius: Theme.cardCornerRadius)
                .fill(isHighlighted ? Color.white.opacity(0.1) : .clear)
        )
        #else
        .background(
            RoundedRectangle(cornerRadius: Theme.cardCornerRadius)
                .fill(isHighlighted ? Theme.accent.opacity(0.22) : Theme.surface.opacity(0.6))
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.cardCornerRadius)
                .strokeBorder(isHighlighted ? Theme.accent.opacity(0.7) : .clear)
        )
        #endif
        .contentShape(Rectangle())
    }
}

/// The programme on now in a channel row: its title, then how far it has gone and its time slot.
struct ProgrammeLine: View {
    let entry: EPGEntry
    let date: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(entry.title)
                .font(.caption.weight(.medium))
                .foregroundStyle(.white.opacity(0.85))
                .lineLimit(1)
            HStack(spacing: 8) {
                WatchProgressBar(fraction: entry.progress(at: date))
                    .frame(maxWidth: 120)
                    .clipShape(Capsule())
                (Text(entry.start, style: .time) + Text(verbatim: " – ") + Text(entry.end, style: .time))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
                    // The time slot keeps its width; the bar gives way on narrow rows.
                    .fixedSize()
            }
        }
    }
}

/// The next programme in a channel row, when the guide doesn't know what's on now: laid out like the
/// programme on now (title, then the time) but dimmer, with "Next" before its start time.
struct UpcomingLine: View {
    let entry: EPGEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(entry.title)
                .font(.caption.weight(.medium))
                .foregroundStyle(.white.opacity(0.6))
                .lineLimit(1)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("NEXT")
                    .font(.caption2.weight(.heavy))
                    .lineLimit(1)
                    .fixedSize()
                Text(entry.start, style: .time)
                    .font(.caption2.monospacedDigit())
                    .lineLimit(1)
                    .fixedSize()
            }
            .foregroundStyle(Theme.textSecondary)
        }
    }
}

/// Channel logo on a dark tile, letterboxed; generated artwork when the channel has none.
struct ChannelLogo: View {
    let channel: MediaItem

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.06))
            RemoteImage(url: channel.posterURL, maxPixelSize: 300) { image in
                image.resizable().scaledToFit().padding(6)
            } placeholder: {
                GeneratedArtwork(title: channel.name, kind: .live)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

/// "FHD", "4K"… as a small outlined capsule.
struct QualityBadge: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .overlay(Capsule().strokeBorder(.white.opacity(0.5)))
            .foregroundStyle(.white.opacity(0.85))
    }
}

// MARK: - Info panel

/// What's on the highlighted channel: logo, now / next from the EPG, Watch and Favorite.
struct ChannelInfoPanel: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var guide: EPGStore
    let channel: MediaItem
    let isResolving: Bool
    let error: String?
    /// A player is on its way or on screen: the preview lets go of the stream.
    let pausesPreview: Bool
    let onWatch: () -> Void

    @State private var isLoadingEPG = true

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                ChannelPreview(channel: channel, isPaused: pausesPreview, onWatch: onWatch)
                    .frame(maxWidth: 520)

                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(channel.name).font(.title2.weight(.bold))
                    if let quality = ContentTags.quality(of: channel.name) {
                        QualityBadge(text: quality)
                    }
                }

                HStack(spacing: 12) {
                    Button(action: onWatch) {
                        HStack {
                            if isResolving {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "play.fill")
                            }
                            Text(isResolving ? "Loading…" : "Watch")
                        }
                        .font(.headline)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 6)
                    }
                    .primaryActionStyle()
                    .disabled(isResolving)

                    Button {
                        store.toggleFavorite(channel)
                    } label: {
                        Image(systemName: store.isFavorite(channel) ? "heart.fill" : "heart")
                            .foregroundStyle(store.isFavorite(channel) ? Theme.accent : .white)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel(store.isFavorite(channel) ? "Remove from Favorites" : "Add to Favorites")
                }

                if let error {
                    Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }

                programme

                // The programme on now: its summary, poster, trailers and cast (TMDB / TVmaze).
                DetailExtras(item: channel,
                             programme: guide.schedule(for: channel, at: Date()).first { $0.start <= Date() }?.title)
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .task(id: "\(channel.id)-\(guide.shortGeneration)") { await loadEPG() }
    }

    @ViewBuilder
    private var programme: some View {
        let now = Date()
        let schedule = guide.schedule(for: channel, at: now)
        let current = schedule.first { $0.start <= now }
        let upcoming = schedule.filter { $0.start > now }.prefix(5)
        if let current {
            VStack(alignment: .leading, spacing: 8) {
                Text("NOW").font(.caption.weight(.heavy)).foregroundStyle(Theme.accent)
                Text(current.title).font(.title3.weight(.semibold))
                HStack {
                    Text(current.start, style: .time)
                    WatchProgressBar(fraction: current.progress(at: now))
                        .clipShape(Capsule())
                    Text(current.end, style: .time)
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(Theme.textSecondary)
                if let description = current.description, !description.isEmpty {
                    Text(description)
                        .font(.subheadline)
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(4)
                }
            }
        }
        if !upcoming.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("NEXT").font(.caption.weight(.heavy)).foregroundStyle(Theme.textSecondary)
                ForEach(upcoming) { entry in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(entry.start, style: .time)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(Theme.textSecondary)
                            .frame(width: 54, alignment: .leading)
                        Text(entry.title).font(.subheadline).lineLimit(1)
                    }
                }
            }
        }
        if current == nil && upcoming.isEmpty {
            Text(isLoadingEPG ? "Loading the programme…" : "No programme information for this channel.")
                .font(.subheadline)
                .foregroundStyle(Theme.textSecondary)
        }
    }

    /// The whole guide when it has what's on, else the channel's short guide (shared with the rows).
    private func loadEPG() async {
        isLoadingEPG = true
        defer { isLoadingEPG = false }
        await guide.loadShortIfNeeded(for: channel)
    }
}
