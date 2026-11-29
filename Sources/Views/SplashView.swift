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
            Theme.background.ignoresSafeArea()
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

/// The app icon drawn in SwiftUI (the icon itself can't be loaded as an image): frosted screens stacked
/// on the violet gradient, a play glyph on the front one.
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
                pane(side, size: CGSize(width: 0.51, height: 0.35), offset: CGPoint(x: 0.07, y: -0.15), opacity: 0.16)
                pane(side, size: CGSize(width: 0.55, height: 0.38), offset: CGPoint(x: 0.04, y: -0.05), opacity: 0.22)
                pane(side, size: CGSize(width: 0.59, height: 0.41), offset: CGPoint(x: -0.01, y: 0.08), opacity: 0.4)
                Image(systemName: "play.fill")
                    .font(.system(size: side * 0.16, weight: .bold))
                    .foregroundStyle(.white)
                    .offset(x: side * 0.005, y: side * 0.08)
            }
        }
    }

    /// A glass pane of the mark; `size` and `offset` in fractions of the mark's side.
    private func pane(_ side: CGFloat, size: CGSize, offset: CGPoint, opacity: Double) -> some View {
        RoundedRectangle(cornerRadius: side * 0.09, style: .continuous)
            .fill(.white.opacity(opacity))
            .overlay(RoundedRectangle(cornerRadius: side * 0.09, style: .continuous)
                .strokeBorder(.white.opacity(opacity + 0.25), lineWidth: max(1, side * 0.006)))
            .frame(width: side * size.width, height: side * size.height)
            .offset(x: side * offset.x, y: side * offset.y)
    }
}
