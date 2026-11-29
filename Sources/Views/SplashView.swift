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
            // The icon across the whole screen: its gradient edge to edge, no tile around the TV.
            AppMark.gradient.ignoresSafeArea()
            GeometryReader { proxy in
                let side = min(proxy.size.width, proxy.size.height) * 1.05
                AppMark(showsTile: false)
                    .frame(width: side, height: side)
                    .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
                status
                    .padding(Self.spacing / 2)
                    // Readable over the icon's lower edge.
                    .background(.black.opacity(0.3), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .padding(.bottom, Self.bottomInset)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    // Close to the bottom edge, under the TV's stand.
                    .ignoresSafeArea(edges: .bottom)
            }
        }
        .contentShape(Rectangle())
        .task(id: provider?.id) {
            offersWayOut = false
            try? await Task.sleep(for: .seconds(6))
            withAnimation { offersWayOut = true }
        }
    }

    /// The provider loading, and after a while the way out.
    private var status: some View {
        VStack(spacing: Self.spacing) {
            VStack(spacing: 10) {
                    ProgressView()
                        .tint(.white)
                        #if os(macOS)
                        .controlSize(.large)
                        #endif
                    if let provider {
                        Text(provider.name)
                            .font(Self.nameFont)
                            .foregroundStyle(.white.opacity(0.85))
                    }
                    Text("Loading…")
                        .font(Self.statusFont)
                        .foregroundStyle(Theme.textSecondary)
                }
            if offersWayOut {
                wayOut
                    .transition(.opacity)
            }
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
    private static let spacing: CGFloat = 36
    private static let bottomInset: CGFloat = 24
    private static let nameFont = Font.title2.weight(.semibold)
    private static let statusFont = Font.title3
    #elseif os(macOS)
    private static let spacing: CGFloat = 22
    private static let bottomInset: CGFloat = 16
    private static let nameFont = Font.title.weight(.semibold)
    private static let statusFont = Font.title3
    #else
    private static let spacing: CGFloat = 22
    private static let bottomInset: CGFloat = 16
    private static let nameFont = Font.headline
    private static let statusFont = Font.subheadline
    #endif
}

/// The app icon drawn in SwiftUI (the icon itself can't be loaded as an image): a TV with its antennas on the violet
/// gradient, its screen a window on a starry night (crescent moon, hills), the play glyph traced by a constellation.
/// Positions from `design/render_icons.py`, in the icon's 1024-point space.
private struct AppMark: View {
    /// The icon's rounded tile; off on the splash, where its gradient fills the screen.
    var showsTile = true

    static let gradient = LinearGradient(colors: [Color(red: 0.18, green: 0.10, blue: 0.54),
                                                  Color(red: 0.36, green: 0.17, blue: 0.85),
                                                  Color(red: 0.71, green: 0.48, blue: 1.0)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing)

    private static let frame = Color(red: 0.96, green: 0.93, blue: 1)
    private static let window = CGRect(x: 226, y: 312, width: 572, height: 400)
    private struct Star {
        let centre: CGPoint
        let radius: CGFloat
        var opacity = 1.0
    }

    /// Some of the icon's stars.
    private static let stars: [Star] = [
        Star(centre: CGPoint(x: 571, y: 407), radius: 4, opacity: 0.9), Star(centre: CGPoint(x: 289, y: 367), radius: 2, opacity: 0.7),
        Star(centre: CGPoint(x: 299, y: 589), radius: 2, opacity: 0.5), Star(centre: CGPoint(x: 328, y: 552), radius: 4, opacity: 0.5),
        Star(centre: CGPoint(x: 486, y: 376), radius: 4, opacity: 0.5), Star(centre: CGPoint(x: 366, y: 444), radius: 2, opacity: 0.9),
        Star(centre: CGPoint(x: 646, y: 355), radius: 2, opacity: 0.5), Star(centre: CGPoint(x: 376, y: 478), radius: 4, opacity: 0.5),
        Star(centre: CGPoint(x: 360, y: 622), radius: 3, opacity: 0.9), Star(centre: CGPoint(x: 425, y: 382), radius: 2, opacity: 0.7),
        Star(centre: CGPoint(x: 677, y: 490), radius: 4, opacity: 0.9), Star(centre: CGPoint(x: 704, y: 515), radius: 3, opacity: 0.5),
        Star(centre: CGPoint(x: 547, y: 598), radius: 4, opacity: 0.7),
    ]
    private static let constellation: [CGPoint] = [CGPoint(x: 450, y: 440), CGPoint(x: 450, y: 600),
                                                   CGPoint(x: 590, y: 520)]

    var body: some View {
        GeometryReader { proxy in
            let unit = proxy.size.width / 1024
            ZStack(alignment: .topLeading) {
                if showsTile {
                    RoundedRectangle(cornerRadius: 230 * unit, style: .continuous).fill(Self.gradient)
                }
                antennas(unit)
                RoundedRectangle(cornerRadius: 132 * unit, style: .continuous)
                    .fill(Self.frame)
                    .shadow(color: Color(red: 0.03, green: 0.01, blue: 0.11).opacity(0.55), radius: 30 * unit, y: 30 * unit)
                    .frame(width: 672 * unit, height: 500 * unit)
                    .offset(x: 176 * unit, y: 262 * unit)
                sky(unit)
                    .frame(width: Self.window.width * unit, height: Self.window.height * unit)
                    .clipShape(RoundedRectangle(cornerRadius: 96 * unit, style: .continuous))
                    .offset(x: Self.window.minX * unit, y: Self.window.minY * unit)
                Capsule().fill(Self.frame)
                    .frame(width: 132 * unit, height: 16 * unit)
                    .offset(x: 446 * unit, y: 796 * unit)
            }
        }
    }

    private func antennas(_ unit: CGFloat) -> some View {
        ZStack(alignment: .topLeading) {
            Path { path in
                path.move(to: CGPoint(x: 480 * unit, y: 270 * unit))
                path.addLine(to: CGPoint(x: 398 * unit, y: 158 * unit))
                path.move(to: CGPoint(x: 544 * unit, y: 270 * unit))
                path.addLine(to: CGPoint(x: 640 * unit, y: 165 * unit))
            }
            .stroke(Self.frame, style: StrokeStyle(lineWidth: 14 * unit, lineCap: .round))
            ForEach([CGPoint(x: 398, y: 158), CGPoint(x: 640, y: 165)], id: \.x) { tip in
                Circle().fill(Self.frame)
                    .frame(width: 38 * unit, height: 38 * unit)
                    .offset(x: (tip.x - 19) * unit, y: (tip.y - 19) * unit)
            }
        }
    }

    /// The window's night, in the window's own coordinates.
    private func sky(_ unit: CGFloat) -> some View {
        let origin = Self.window.origin
        func point(_ left: CGFloat, _ top: CGFloat) -> CGPoint { CGPoint(x: (left - origin.x) * unit, y: (top - origin.y) * unit) }
        return ZStack(alignment: .topLeading) {
            RadialGradient(colors: [Color(red: 0.16, green: 0.08, blue: 0.44), Color(red: 0.04, green: 0.02, blue: 0.13)],
                           center: UnitPoint(x: 0.5, y: 0.1), startRadius: 0, endRadius: 520 * unit)
            ForEach(Self.stars.indices, id: \.self) { index in
                let star = Self.stars[index]
                Circle().fill(.white.opacity(star.opacity))
                    .frame(width: star.radius * 2 * unit, height: star.radius * 2 * unit)
                    .position(point(star.centre.x, star.centre.y))
            }
            // The crescent: a pale disc, half hidden by one the colour of the sky.
            Circle().fill(Color(red: 0.95, green: 0.91, blue: 1)).frame(width: 92 * unit, height: 92 * unit)
                .position(point(700, 390))
            Circle().fill(Color(red: 0.11, green: 0.05, blue: 0.32)).frame(width: 84 * unit, height: 84 * unit)
                .position(point(722, 374))
            Path { path in
                path.move(to: point(226, 650))
                path.addQuadCurve(to: point(520, 640), control: point(380, 600))
                path.addQuadCurve(to: point(798, 620), control: point(660, 680))
                path.addLine(to: point(798, 712))
                path.addLine(to: point(226, 712))
                path.closeSubpath()
            }
            .fill(Color(red: 0.23, green: 0.12, blue: 0.66).opacity(0.8))
            Path { path in
                path.addLines(Self.constellation.map { point($0.x, $0.y) })
                path.closeSubpath()
            }
            .stroke(.white.opacity(0.5), lineWidth: 4 * unit)
            let dots = constellationDots()
            ForEach(dots.indices, id: \.self) { index in
                let dot = dots[index]
                Circle().fill(.white)
                    .frame(width: dot.radius * 2 * unit, height: dot.radius * 2 * unit)
                    .shadow(color: .white.opacity(0.8), radius: 6 * unit)
                    .position(point(dot.centre.x, dot.centre.y))
            }
        }
    }

    /// Four stars along each side of the play glyph, the corners brighter.
    private func constellationDots() -> [Star] {
        let corners = Self.constellation
        var dots: [Star] = []
        for side in 0..<3 {
            let start = corners[side]
            let end = corners[(side + 1) % 3]
            for step in 0..<4 {
                let fraction = CGFloat(step) / 4
                let centre = CGPoint(x: start.x + (end.x - start.x) * fraction, y: start.y + (end.y - start.y) * fraction)
                dots.append(Star(centre: centre, radius: step == 0 ? 11 : 7))
            }
        }
        return dots
    }
}
