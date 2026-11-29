import SwiftUI

/// Shown over the app while the selected provider's lists load (launch, provider switch): the app's
/// mark, the provider and a spinner, instead of screens that look ready but don't respond yet.
struct SplashView: View {
    @EnvironmentObject private var store: AppStore
    let provider: Provider?
    /// After a few seconds: a provider slow to answer shouldn't hold the app.
    @State private var offersWayOut = false

    var body: some View {
        ZStack {
            AppBackdrop()
            VStack(spacing: Self.spacing) {
                AppMark()
                    .frame(width: Self.markSize, height: Self.markSize)
                Text(verbatim: "IPTV")
                    .font(Self.titleFont)
                    .foregroundStyle(.white)
                VStack(spacing: 10) {
                    ProgressView()
                        .tint(.white)
                    if let provider {
                        Text(provider.name)
                            .font(.headline)
                            .foregroundStyle(.white.opacity(0.85))
                    }
                    Text("Loading…")
                        .font(.subheadline)
                        .foregroundStyle(Theme.textSecondary)
                }
                if offersWayOut {
                    wayOut
                        .transition(.opacity)
                }
            }
        }
        .contentShape(Rectangle())
        .task(id: provider?.id) {
            offersWayOut = false
            try? await Task.sleep(for: .seconds(6))
            withAnimation { offersWayOut = true }
        }
    }

    /// Another provider, or the app as it is while this one keeps loading.
    private var wayOut: some View {
        VStack(spacing: 12) {
            ForEach(store.providers.filter { $0.id != provider?.id }) { other in
                Button {
                    store.selectedProviderID = other.id
                } label: {
                    Text("Switch to \(other.name)")
                        .frame(maxWidth: 320)
                }
            }
            Button("Continue without waiting") { store.stopPreparing() }
        }
        .buttonStyle(.bordered)
        .tint(.white)
    }

    #if os(tvOS)
    private static let markSize: CGFloat = 220
    private static let spacing: CGFloat = 36
    private static let titleFont = Font.largeTitle.weight(.bold)
    #else
    private static let markSize: CGFloat = 120
    private static let spacing: CGFloat = 22
    private static let titleFont = Font.title.weight(.bold)
    #endif
}

/// The app icon drawn in SwiftUI (the icon itself can't be loaded as an image): a deck of three screens tilted on
/// the violet gradient (cyan, pink, then the dark one in front playing). Positions from `design/render_icons.py`,
/// in fractions of the side (1024 there).
private struct AppMark: View {
    var body: some View {
        GeometryReader { proxy in
            let side = proxy.size.width
            ZStack {
                RoundedRectangle(cornerRadius: side * 0.225, style: .continuous)
                    .fill(LinearGradient(colors: [Color(red: 0.18, green: 0.10, blue: 0.54),
                                                  Color(red: 0.36, green: 0.17, blue: 0.85),
                                                  Color(red: 0.71, green: 0.48, blue: 1.0)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                ZStack {
                    screen(side, CGRect(x: 330, y: 170, width: 500, height: 330),
                           [Color(red: 0.48, green: 0.84, blue: 1), Color(red: 0.42, green: 0.36, blue: 1)])
                        .opacity(0.9)
                    screen(side, CGRect(x: 270, y: 250, width: 540, height: 360),
                           [Color(red: 1, green: 0.48, blue: 0.85), Color(red: 0.54, green: 0.30, blue: 1)])
                    screen(side, CGRect(x: 200, y: 350, width: 600, height: 410),
                           [Color(red: 0.11, green: 0.05, blue: 0.32), Color(red: 0.23, green: 0.11, blue: 0.62)])
                        .overlay {
                            RoundedRectangle(cornerRadius: side * 0.078, style: .continuous)
                                .strokeBorder(.white.opacity(0.55), lineWidth: max(1, side * 0.006))
                                .frame(width: side * 600 / 1024, height: side * 410 / 1024)
                                .position(x: side * 500 / 1024, y: side * 555 / 1024)
                        }
                    Image(systemName: "play.fill")
                        .font(.system(size: side * 0.15, weight: .bold))
                        .foregroundStyle(.white)
                        .position(x: side * 505 / 1024, y: side * 535 / 1024)
                }
                .rotationEffect(.degrees(-8))
            }
        }
    }

    /// A screen of the deck: `rect` in the icon's 1024-point space.
    private func screen(_ side: CGFloat, _ rect: CGRect, _ colors: [Color]) -> some View {
        RoundedRectangle(cornerRadius: side * 0.072, style: .continuous)
            .fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
            .shadow(color: Color(red: 0.07, green: 0.02, blue: 0.24).opacity(0.5), radius: side * 0.024, y: side * 0.02)
            .frame(width: side * rect.width / 1024, height: side * rect.height / 1024)
            .position(x: side * rect.midX / 1024, y: side * rect.midY / 1024)
    }
}
