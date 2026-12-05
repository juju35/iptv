import SwiftUI

/// The app's sections, each with its logo: a constellation in the night sky of the icon's screen.
enum AppSection {
    case home, movies, series, live, settings

    /// The logo in the asset catalog: a vector drawn in its own colours, beside the section's title. Too fine for the
    /// tab bars and the sidebar, which show `symbol`.
    var logo: String {
        switch self {
        case .home: "SectionHome"
        case .movies: "SectionMovies"
        case .series: "SectionSeries"
        case .live: "SectionLive"
        case .settings: "SectionSettings"
        }
    }

    /// The SF Symbol of the tab bars, the sidebar and Home's shortcuts: the logos' fine constellations were not
    /// legible at that size.
    var symbol: String {
        switch self {
        case .home: "house.fill"
        case .movies: "film"
        case .series: "play.rectangle.on.rectangle"
        case .live: "tv"
        case .settings: "gearshape"
        }
    }

    /// A tab's label: the section's symbol (Apple TV's tab bar shows the titles alone).
    func tabLabel(_ title: LocalizedStringKey) -> some View {
        Label(title, systemImage: symbol)
    }
}

/// A tab's background: the app's backdrop with the icon's night sky (stars, the Play constellation, the moon and
/// the hills) across the top, fading into it so lists and chips stay readable over it.
struct SectionBackdrop: View {
    var body: some View {
        ZStack(alignment: .top) {
            AppBackdrop()
            Color.clear
                .frame(height: Self.height)
                // Right-aligned: on a narrow screen the moon and the Play constellation, on the right of the
                // picture, stay in view.
                .overlay(alignment: .topTrailing) {
                    Image("HeaderNight")
                        .resizable()
                        .scaledToFill()
                }
                .clipped()
                .mask {
                    LinearGradient(stops: [.init(color: .black, location: 0),
                                           .init(color: .black.opacity(0.6), location: 0.5),
                                           .init(color: .clear, location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                }
                .opacity(0.85)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    #if os(tvOS)
    private static let height: CGFloat = 460
    #elseif os(macOS)
    private static let height: CGFloat = 240
    #else
    private static let height: CGFloat = 280
    #endif
}

/// A tab's title at the top of its content, after the section's logo; Live TV adds the live dot and the time.
/// The navigation bar's own title is removed (`tabScreenTitle`), so it isn't shown twice.
struct SectionHeader: View {
    let title: String
    let section: AppSection

    var body: some View {
        HStack(spacing: Self.spacing) {
            Image(section.logo)
                .resizable()
                .frame(width: Self.logoSize, height: Self.logoSize)
                .accessibilityHidden(true)
            Text(title)
                .font(Self.font)
                .lineLimit(1)
            if section == .live {
                LiveClock()
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal)
        .padding(.top, 4)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    #if os(macOS)
    private static let logoSize: CGFloat = 30
    private static let spacing: CGFloat = 10
    private static let font = Font.title.bold()
    #else
    private static let logoSize: CGFloat = 38
    private static let spacing: CGFloat = 12
    private static let font = Font.largeTitle.bold()
    #endif
}

/// The live dot and the time, refreshed each minute.
private struct LiveClock: View {
    private static let red = Color(red: 1.0, green: 0.42, blue: 0.37)

    var body: some View {
        TimelineView(.everyMinute) { context in
            HStack(spacing: 6) {
                Circle()
                    .fill(Self.red)
                    .frame(width: 8, height: 8)
                Text(context.date, format: .dateTime.hour().minute())
                    .monospacedDigit()
            }
            .font(.headline)
            .foregroundStyle(Self.red)
        }
    }
}
