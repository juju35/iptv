import SwiftUI

/// Dark, cinematic theme (original palette).
enum Theme {
    /// A very dark indigo from the icon: under the screens' violet glows (`AppBackdrop`), and what fades and
    /// bars blend into. Dark enough for white and grey text to read on it everywhere.
    static let background = Color(red: 0.045, green: 0.035, blue: 0.095)
    static let surface = Color(red: 0.10, green: 0.085, blue: 0.16)
    /// The icon's violet, lightened to read on the dark background.
    static let accent = Color(red: 0.49, green: 0.30, blue: 1.0)
    static let textSecondary = Color.white.opacity(0.65)
    /// Secondary text in list rows: on Apple TV the focused row turns white, so follow the row's own
    /// (focus-aware) foreground instead of a fixed light grey.
    static var rowSecondary: AnyShapeStyle {
        #if os(tvOS)
        AnyShapeStyle(.secondary)
        #else
        AnyShapeStyle(textSecondary)
        #endif
    }

    static let posterAspect: CGFloat = 2.0 / 3.0
    static let cardCornerRadius: CGFloat = 10

    /// Posters in Home's rows: smaller on Apple TV, so the billboard and a row and a half fit on screen.
    #if os(tvOS)
    static let rowPosterWidth: CGFloat = 200
    #else
    static let rowPosterWidth: CGFloat = posterWidth
    #endif

    #if os(tvOS)
    static let posterWidth: CGFloat = 260
    static let sidebarWidth: CGFloat = 380
    static let channelListMinWidth: CGFloat = 520
    static let channelListMaxWidth: CGFloat = 700
    static let channelLogoWidth: CGFloat = 110
    #elseif os(macOS)
    static let posterWidth: CGFloat = 170
    static let sidebarWidth: CGFloat = 230
    static let channelListMinWidth: CGFloat = 300
    static let channelListMaxWidth: CGFloat = 440
    static let channelLogoWidth: CGFloat = 64
    #else
    static let posterWidth: CGFloat = 120
    static let sidebarWidth: CGFloat = 240
    static let channelListMinWidth: CGFloat = 300
    static let channelListMaxWidth: CGFloat = 420
    static let channelLogoWidth: CGFloat = 64
    #endif
}

/// The screens' background in the icon's colours: the dark indigo with two soft violet glows (top left, bottom
/// right), kept faint so text stays readable over them.
struct AppBackdrop: View {
    var body: some View {
        ZStack {
            Theme.background
            RadialGradient(colors: [Color(red: 0.36, green: 0.17, blue: 0.85).opacity(0.32), .clear],
                           center: .topLeading, startRadius: 0, endRadius: Self.glowRadius)
            RadialGradient(colors: [Color(red: 0.18, green: 0.10, blue: 0.54).opacity(0.38), .clear],
                           center: .bottomTrailing, startRadius: 0, endRadius: Self.glowRadius * 1.1)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    #if os(tvOS)
    private static let glowRadius: CGFloat = 1300
    #else
    private static let glowRadius: CGFloat = 700
    #endif
}
