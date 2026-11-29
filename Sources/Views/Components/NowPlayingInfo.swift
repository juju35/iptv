import SwiftUI

/// What plays, shown with the player controls: the channel's logo or the poster, then the channel with the
/// programme on now (title, time slot, progress, summary) and the next one, kept current by the minute; the
/// series and the episode, or the movie's title.
struct NowPlayingInfo: View {
    @EnvironmentObject private var guide: EPGStore
    let request: PlaybackRequest
    /// Height of the poster or still; the iPhone Duo panel has room for a larger one.
    var posterHeight = Self.defaultPosterHeight
    /// A live channel: the poster of the programme on now (TMDB, through the metadata cache), shown instead of
    /// the channel's logo when there is one.
    @State private var programmePoster: URL?

    var body: some View {
        HStack(alignment: .top, spacing: Self.artworkSpacing) {
            artwork
            details
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.6), radius: 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: programmeOnNow) {
            programmePoster = nil
            guard let programmeOnNow else { return }
            programmePoster = await TitleExtrasLoader.load(programme: programmeOnNow)?.posterURL
        }
    }

    /// The title of what the channel shows now (checked again whenever the view updates).
    private var programmeOnNow: String? {
        request.channel.flatMap { guide.current(for: $0, at: Date())?.title }
    }

    /// The programme's poster on a live channel (its logo until it comes, or without one), else the channel's logo
    /// on its tile, else the poster or episode still at its own aspect ratio.
    @ViewBuilder private var artwork: some View {
        if let channel = request.channel, let poster = programmePoster {
            RemoteImage(url: poster, maxPixelSize: 400) { image in
                image.resizable().scaledToFit()
            } placeholder: {
                ChannelLogo(channel: channel)
                    .frame(width: Self.logoSize.width, height: Self.logoSize.height)
            }
            // Half again as tall as `posterHeight`: a portrait poster, otherwise narrow beside the text.
            .frame(maxWidth: posterHeight * 16 / 9 * 1.5, maxHeight: posterHeight * 1.5)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            // The channel stays in sight: its logo on the poster's corner.
            .overlay(alignment: .bottomTrailing) {
                ChannelLogo(channel: channel)
                    .frame(width: Self.logoSize.width * 0.6, height: Self.logoSize.height * 0.6)
                    .shadow(color: .black.opacity(0.5), radius: 4)
                    .offset(x: Self.logoSize.width * 0.12, y: Self.logoSize.height * 0.12)
            }
            .fixedSize(horizontal: true, vertical: false)
            .padding(.trailing, Self.logoSize.width * 0.12)
        } else if let channel = request.channel {
            ChannelLogo(channel: channel)
                .frame(width: Self.logoSize.width, height: Self.logoSize.height)
        } else if let url = request.artworkURL ?? request.fallbackArtworkURL {
            RemoteImage(url: url, maxPixelSize: 400) { image in
                image.resizable().scaledToFit()
            } placeholder: {
                // Episode still missing: the series' poster, else the generated artwork.
                RemoteImage(url: url == request.fallbackArtworkURL ? nil : request.fallbackArtworkURL,
                            maxPixelSize: 400) { image in
                    image.resizable().scaledToFit()
                } placeholder: {
                    GeneratedArtwork(title: request.title, kind: .movie)
                        .aspectRatio(Theme.posterAspect, contentMode: .fit)
                }
            }
            // As large as a live programme's poster.
            .frame(maxWidth: posterHeight * 16 / 9 * 1.5, maxHeight: posterHeight * 1.5)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .fixedSize(horizontal: true, vertical: false)
        }
    }

    private var details: some View {
        TimelineView(.everyMinute) { context in
            VStack(alignment: .leading, spacing: 6) {
                Text(request.channel?.name ?? request.title)
                    .font(Self.titleFont)
                    .lineLimit(1)
                if let channel = request.channel {
                    let now = guide.current(for: channel, at: context.date)
                    if let now {
                        programme(now, at: context.date)
                    }
                    if let next = guide.next(for: channel, at: now?.end ?? context.date) {
                        upcoming(next)
                    }
                } else {
                    if let subtitle = request.subtitle {
                        Text(subtitle)
                            .font(Self.detailFont)
                            .foregroundStyle(.white.opacity(0.85))
                            .lineLimit(1)
                    }
                    if let summary = request.summary, !summary.isEmpty {
                        Text(summary)
                            .font(Self.detailFont)
                            .foregroundStyle(.white.opacity(0.75))
                            .lineLimit(Self.summaryLines)
                            .frame(maxWidth: Self.descriptionWidth, alignment: .leading)
                    }
                }
            }
            // Fetches the channel's short guide when the whole one has nothing on now, again once a
            // programme ends, and for the new channel after a channel switch.
            .task(id: refreshKey(at: context.date)) {
                if let channel = request.channel { await guide.loadShortIfNeeded(for: channel) }
            }
        }
    }

    private func refreshKey(at date: Date) -> String {
        guard let channel = request.channel else { return request.title }
        return "\(channel.id)-\(guide.current(for: channel, at: date)?.id ?? "none")"
    }

    private func programme(_ entry: EPGEntry, at date: Date) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("NOW")
                    .font(Self.badgeFont)
                    .foregroundStyle(Theme.accent)
                Text(entry.title)
                    .font(Self.programmeFont)
                    .lineLimit(1)
            }
            HStack(spacing: 10) {
                Text(entry.start, style: .time)
                WatchProgressBar(fraction: entry.progress(at: date))
                    .frame(maxWidth: Self.progressWidth)
                    .clipShape(Capsule())
                Text(entry.end, style: .time)
            }
            .font(Self.timeFont)
            .foregroundStyle(.white.opacity(0.75))
            if let description = entry.description, !description.isEmpty {
                Text(description)
                    .font(Self.detailFont)
                    .foregroundStyle(.white.opacity(0.75))
                    .lineLimit(2)
                    .frame(maxWidth: Self.descriptionWidth, alignment: .leading)
            }
        }
    }

    private func upcoming(_ entry: EPGEntry) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("NEXT")
                .font(Self.badgeFont)
                .foregroundStyle(.white.opacity(0.6))
            Text(entry.start, style: .time)
                .font(Self.timeFont)
            Text(entry.title)
                .lineLimit(1)
        }
        .font(Self.detailFont)
        .foregroundStyle(.white.opacity(0.75))
    }

    #if os(tvOS)
    private static let titleFont = Font.title3.weight(.semibold)
    private static let programmeFont = Font.headline
    private static let detailFont = Font.callout
    private static let timeFont = Font.callout.monospacedDigit()
    private static let badgeFont = Font.caption.weight(.heavy)
    private static let progressWidth: CGFloat = 360
    private static let logoSize = CGSize(width: 180, height: 108)
    static let defaultPosterHeight: CGFloat = 180
    private static let artworkSpacing: CGFloat = 28
    private static let descriptionWidth: CGFloat = 900
    private static let summaryLines = 2
    #else
    private static let titleFont = Font.headline
    private static let programmeFont = Font.subheadline.weight(.semibold)
    private static let detailFont = Font.subheadline
    private static let timeFont = Font.caption.monospacedDigit()
    private static let badgeFont = Font.caption2.weight(.heavy)
    private static let progressWidth: CGFloat = 220
    private static let logoSize = CGSize(width: 96, height: 58)
    static let defaultPosterHeight: CGFloat = 96
    private static let artworkSpacing: CGFloat = 14
    private static let descriptionWidth: CGFloat = 520
    private static let summaryLines = 3
    #endif
}
