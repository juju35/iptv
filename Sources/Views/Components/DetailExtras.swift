import SwiftUI

/// The detail screen's videos (trailers first) and cast, under the summary and the episodes; for a live channel,
/// those of the programme on now, with its summary and poster. Nothing until they come, and nothing at all for a
/// title TMDB (or TVmaze) doesn't know.
struct DetailExtras: View {
    let item: MediaItem
    /// A live channel: the guide's title of what it shows now.
    var programme: String?

    @Environment(\.openURL) private var openURL
    @State private var extras: TitleExtras?
    /// Apple TV without the YouTube app: said once under the videos.
    @State private var needsYouTubeApp = false

    var body: some View {
        VStack(alignment: .leading, spacing: Self.sectionSpacing) {
            if item.kind == .live, let extras, extras.overview != nil {
                about(extras)
            }
            if let extras, !extras.videos.isEmpty {
                section("Trailers & Videos") {
                    ForEach(extras.videos) { video in
                        Button { open(video) } label: { VideoCard(video: video) }
                            .lockupButtonStyle()
                    }
                }
                if needsYouTubeApp {
                    Text("Install the YouTube app to watch these videos.")
                        .font(.footnote)
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            if let extras, !extras.cast.isEmpty {
                section("Cast") {
                    ForEach(extras.cast) { CastCard(member: $0) }
                }
            }
            if let credits = extras?.credits {
                Text(credits)
                    .font(.footnote)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .task(id: "\(item.id)|\(programme ?? "")") {
            extras = nil
            if item.kind != .live {
                extras = await TitleExtrasLoader.load(for: item)
            } else if let programme {
                extras = await TitleExtrasLoader.load(programme: programme)
            }
        }
    }

    /// The programme on now, as TMDB knows it: poster and summary.
    private func about(_ extras: TitleExtras) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("About This Programme").font(Self.titleFont)
            HStack(alignment: .top, spacing: 16) {
                if let poster = extras.posterURL {
                    RemoteImage(url: poster, maxPixelSize: 400) { image in
                        image.resizable().scaledToFill()
                    } placeholder: {
                        Theme.surface
                    }
                    .frame(width: Self.posterWidth, height: Self.posterWidth / Theme.posterAspect)
                    .clipShape(RoundedRectangle(cornerRadius: Theme.cardCornerRadius, style: .continuous))
                }
                if let overview = extras.overview {
                    Text(overview)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.85))
                        .lineLimit(8)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func section<Content: View>(_ title: LocalizedStringKey,
                                        @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(Self.titleFont)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: Self.itemSpacing) { content() }
                    .padding(.vertical, Self.focusRoom)
            }
            .scrollClipDisabled()
        }
    }

    /// The YouTube app on Apple TV (no browser there), else the video's page.
    private func open(_ video: TitleVideo) {
        #if os(tvOS)
        guard let url = video.appURL else {
            needsYouTubeApp = true
            return
        }
        openURL(url) { accepted in needsYouTubeApp = !accepted }
        #else
        if let url = video.pageURL { openURL(url) }
        #endif
    }

    #if os(tvOS)
    private static let sectionSpacing: CGFloat = 40
    private static let itemSpacing: CGFloat = 40
    private static let focusRoom: CGFloat = 24
    private static let titleFont = Font.title3.weight(.bold)
    private static let posterWidth: CGFloat = 180
    #else
    private static let sectionSpacing: CGFloat = 24
    private static let itemSpacing: CGFloat = 14
    private static let focusRoom: CGFloat = 0
    private static let titleFont = Font.title3.weight(.bold)
    private static let posterWidth: CGFloat = 96
    #endif
}

/// A video: its thumbnail (16:9) with a play badge, its name and kind.
private struct VideoCard: View {
    let video: TitleVideo

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            RemoteImage(url: video.thumbnailURL, maxPixelSize: 640) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                LinearGradient(colors: [Theme.accent.opacity(0.7), Theme.surface],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }
            .frame(width: Self.width, height: Self.width * 9 / 16)
            .overlay {
                Image(systemName: "play.fill")
                    .font(.system(size: Self.width * 0.07, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: Self.width * 0.2, height: Self.width * 0.2)
                    .background(.black.opacity(0.45), in: Circle())
                    .overlay(Circle().strokeBorder(.white.opacity(0.8), lineWidth: 2))
            }
            .clipShape(RoundedRectangle(cornerRadius: Theme.cardCornerRadius, style: .continuous))
            #if !os(macOS)
            .contentShape(.hoverEffect, RoundedRectangle(cornerRadius: Theme.cardCornerRadius, style: .continuous))
            #endif
            .lockupArtwork()
            Text(video.name)
                .font(Self.nameFont)
                .lineLimit(1)
            Text(video.label)
                .font(Self.labelFont)
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
        }
        .frame(width: Self.width, alignment: .leading)
    }

    #if os(tvOS)
    private static let width: CGFloat = 420
    private static let nameFont = Font.callout.weight(.semibold)
    private static let labelFont = Font.caption
    #else
    private static let width: CGFloat = 250
    private static let nameFont = Font.subheadline.weight(.semibold)
    private static let labelFont = Font.caption
    #endif
}

/// A cast member: round photo (initials without one), name and role.
private struct CastCard: View {
    let member: CastMember

    var body: some View {
        VStack(spacing: 6) {
            RemoteImage(url: member.photoURL, maxPixelSize: 300) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                ZStack {
                    LinearGradient(colors: [Theme.accent, Theme.surface], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Text(initials)
                        .font(.system(size: Self.size * 0.3, weight: .bold))
                        .foregroundStyle(.white.opacity(0.9))
                }
            }
            .frame(width: Self.size, height: Self.size)
            .clipShape(Circle())
            Text(member.name)
                .font(Self.nameFont)
                .lineLimit(2)
                .multilineTextAlignment(.center)
            if let role = member.role {
                Text(role)
                    .font(Self.roleFont)
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(width: Self.size + 16)
        #if os(tvOS)
        // Reachable with the remote, so the row scrolls.
        .focusable()
        #endif
    }

    private var initials: String {
        member.name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined()
    }

    #if os(tvOS)
    private static let size: CGFloat = 150
    private static let nameFont = Font.caption.weight(.semibold)
    private static let roleFont = Font.caption2
    #else
    private static let size: CGFloat = 84
    private static let nameFont = Font.caption.weight(.semibold)
    private static let roleFont = Font.caption2
    #endif
}

extension MediaDetailView {
    /// "1:02:03" or "12:34".
    static func timeText(_ seconds: Double) -> String {
        let total = Int(seconds)
        let (hours, minutes, secs) = (total / 3600, total / 60 % 60, total % 60)
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, secs)
            : String(format: "%d:%02d", minutes, secs)
    }
}
