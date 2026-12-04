import SwiftUI

@main
struct IPTVApp: App {
    @StateObject private var store = AppStore()
    @StateObject private var epg = EPGStore()
    @StateObject private var homeLayout = HomeLayoutStore()

    init() {
        CloudSettings.shared.start()
        EncryptedDNS.apply()
        #if os(tvOS)
        // The selected tab in the icon's violet when the focus is elsewhere (Live TV keeps the bar on screen),
        // not the system's white; the rest of the app keeps the system's white-on-focus buttons.
        UITabBar.appearance().tintColor = UIColor(Theme.accent)
        #endif
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .environmentObject(epg)
                .environmentObject(homeLayout)
                .preferredColorScheme(.dark)
                .task { await store.reload() }
                #if os(tvOS)
                // Continue Watching on the Top Shelf, and its links back into the app.
                .task { TopShelfPublisher.shared.start(with: store) }
                .onOpenURL { store.openTopShelfLink($0) }
                #endif
                // Once the provider's channels are known (cached or fresh), load its guide.
                .task(id: store.catalogUpdatedAt) { await epg.refresh(using: store) }
        }
        #if os(macOS)
        .windowStyle(.hiddenTitleBar)
        #endif
    }
}

struct RootView: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        if store.providers.isEmpty {
            OnboardingView()
        } else {
            #if os(macOS)
            // The Mac shows the splash in place of the tab view: its tabs and provider button live in the window's
            // toolbar, which neither an overlay covers nor came back once hidden (after a provider switch).
            if store.isPreparing {
                SplashView(provider: store.selectedProvider)
                    .ignoresSafeArea()
                    .transition(.opacity)
            } else {
                MainTabView()
                    .transition(.opacity)
            }
            #else
            MainTabView()
                // Not focusable nor usable under the splash (Apple TV's focus would move behind it), and not
                // seen either: the tab bar and the provider button stayed visible around it.
                .disabled(store.isPreparing)
                .opacity(store.isPreparing ? 0 : 1)
                // Covers the whole screen (and takes its touches) until the provider's lists are on screen.
                .overlay {
                    if store.isPreparing {
                        SplashView(provider: store.selectedProvider)
                            .ignoresSafeArea()
                            .transition(.opacity)
                    }
                }
                .animation(.easeOut(duration: 0.3), value: store.isPreparing)
            #endif
        }
    }
}

enum MainTab: Hashable {
    case home, live, movies, series, settings
    #if os(tvOS)
    case search
    #endif
}

struct MainTabView: View {
    @EnvironmentObject private var store: AppStore
    #if os(tvOS)
    // No Settings tab on Apple TV (see `showingSettings`).
    @State private var tab: MainTab = Demo.isOn && Demo.screen.tab != .settings ? Demo.screen.tab : .home
    #else
    @State private var tab: MainTab = Demo.isOn ? Demo.screen.tab : .home
    #endif
    /// Bumped when a tab is left, so it comes back reset (scroll, filters, selection). Artwork stays
    /// in `ImageLoader`'s memory cache and shows again at once.
    @State private var resets: [MainTab: Int] = [:]
    #if os(tvOS)
    @State private var launchFocusPlaced = false
    /// A Top Shelf title opens once the splash is gone: its page takes the focus, not the tab bar.
    @State private var opensTopShelfTitle = false
    /// Screenshot mode: `-demoScreen settings` opens it.
    @State private var showingSettings = Demo.isOn && Demo.screen.tab == .settings
    #endif
    #if os(macOS)
    /// Player shown over the whole window: macOS sheets can't fill it.
    @State private var windowPlayback: PlaybackRequest?
    #endif

    var body: some View {
        TabView(selection: $tab) {
            HomeView()
                .id(resets[.home, default: 0])
                #if os(tvOS)
                // At launch (and after a provider switch) the focus goes to the Home tab in the tab bar, not to
                // the hero's Play button nor the provider switcher: they can't take it until the tab bar has, once
                // the splash is gone (under it the whole tab view is disabled, so the bar can't take it either).
                .disabled(!launchFocusPlaced)
                .task(id: store.isPreparing) {
                    launchFocusPlaced = false
                    guard !store.isPreparing else { return }
                    if opensTopShelfTitle {
                        opensTopShelfTitle = false
                        launchFocusPlaced = true
                        return
                    }
                    try? await Task.sleep(for: .milliseconds(300))
                    guard !Task.isCancelled else { return }
                    // The focus engine doesn't always pick the tab bar by itself: ask for it.
                    TabBarFocus.focusSelectedTab()
                    try? await Task.sleep(for: .milliseconds(400))
                    guard !Task.isCancelled else { return }
                    launchFocusPlaced = true
                }
                #endif
                .tabItem { AppSection.home.tabLabel("Home", systemImage: "house.fill") }
                .tag(MainTab.home)
            // No empty tabs: a provider with no movies or no series doesn't get their tab.
            if !store.missingKinds.contains(.movie) {
                BrowseView(kind: .movie, title: String(localized: "Movies"))
                    .id(resets[.movies, default: 0])
                    .tabItem { AppSection.movies.tabLabel("Movies", systemImage: "film") }
                    .tag(MainTab.movies)
            }
            if !store.missingKinds.contains(.series) {
                BrowseView(kind: .series, title: String(localized: "Series"))
                    .id(resets[.series, default: 0])
                    .tabItem { AppSection.series.tabLabel("Series", systemImage: "play.rectangle.on.rectangle") }
                    .tag(MainTab.series)
            }
            // After the on-demand tabs.
            LiveTVView()
                .id(resets[.live, default: 0])
                .tabItem { AppSection.live.tabLabel("Live TV", systemImage: "tv") }
                .tag(MainTab.live)
            #if os(tvOS)
            // Last, a magnifying glass alone: the only place to search on Apple TV.
            SearchView()
                .id(resets[.search, default: 0])
                .tabItem { Image(systemName: "magnifyingglass") }
                .tag(MainTab.search)
            #else
            // Apple TV opens Settings from the provider menu: the tab bar keeps to content.
            SettingsView()
                .id(resets[.settings, default: 0])
                .tabItem { AppSection.settings.tabLabel("Settings", systemImage: "gearshape") }
                .tag(MainTab.settings)
            #endif
        }
        // Home's shortcuts to Movies, Series and Live TV.
        .environment(\.openTab, OpenTabAction { tab = $0 })
        .brandTint()
        .keyboardDismissal()
        .onChange(of: tab) { left, _ in resets[left, default: 0] += 1 }
        // The shown tab went away (e.g. switched to a provider without series): back to Home.
        .onChange(of: store.missingKinds) { _, missing in
            if (tab == .movies && missing.contains(.movie)) || (tab == .series && missing.contains(.series)) {
                tab = .home
            }
        }
        #if os(tvOS)
        .tvProviderSwitcher(isEnabled: launchFocusPlaced)
        // A Top Shelf title opens on Home, over whatever was on screen.
        .onChange(of: store.topShelfOpenings) {
            showingSettings = false
            tab = .home
            // At launch or with a provider switch, a splash comes first.
            opensTopShelfTitle = store.isPreparing || store.topShelfRequest?.awaitsSwitch == true
        }
        #endif
        .background(AppBackdrop())
        #if os(tvOS)
        .environment(\.showSettings, ShowSettingsAction { showingSettings = true })
        .fullScreenCover(isPresented: $showingSettings) {
            // Opaque: a full-screen cover is transparent on Apple TV and the tab showed through.
            SettingsView()
                .background(AppBackdrop())
        }
        #else
        .environment(\.showSettings, ShowSettingsAction { tab = .settings })
        #endif
        #if os(macOS)
        .environment(\.presentPlayer, PresentPlayerAction { windowPlayback = $0 })
        .overlay {
            if let request = windowPlayback {
                PlayerView(request: request)
                    .id(request.id)
                    .environment(\.closePlayer, ClosePlayerAction { windowPlayback = nil })
                    .ignoresSafeArea()
            }
        }
        // The title bar and tabs stay hidden for the whole playback: only the player's own controls show.
        .toolbar(windowPlayback != nil ? .hidden : .automatic, for: .windowToolbar)
        #endif
        #if os(iOS)
        // Screenshot mode: `-demoScreen player` shows the player's fold layout over the tabs.
        .overlay {
            if Demo.isOn && Demo.screen == .player {
                if #available(iOS 27.1, *) { DemoPlayerView() }
            }
        }
        #endif
    }
}

extension Demo.Screen {
    /// The tab a demo screen opens on.
    var tab: MainTab {
        switch self {
        case .home, .player: return .home
        case .live: return .live
        case .movies: return .movies
        case .series, .detail: return .series
        case .settings: return .settings
        case .search:
            #if os(tvOS)
            return .search
            #else
            return .home
            #endif
        }
    }
}

#if os(tvOS)
/// Moves Apple TV's focus to the tab bar, onto its selected tab (Home at launch).
enum TabBarFocus {
    @MainActor
    static func focusSelectedTab() {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        guard let window = windows.first(where: \.isKeyWindow) ?? windows.first,
              let tabBar = tabBar(in: window), let focusSystem = UIFocusSystem.focusSystem(for: window) else { return }
        focusSystem.requestFocusUpdate(to: tabBar)
        focusSystem.updateFocusIfNeeded()
    }

    /// Where the tab bar draws its buttons, in window coordinates (the bar's own frame is taller).
    @MainActor
    static func buttonsFrame() -> CGRect? {
        guard let found = windowAndTabBar() else { return nil }
        let (window, tabBar) = found
        let frames = buttons(of: tabBar).map { $0.convert($0.bounds, to: window) }
        guard let first = frames.first else { return tabBar.convert(tabBar.bounds, to: window) }
        return frames.dropFirst().reduce(first) { $0.union($1) }
    }

    @MainActor
    static func windowAndTabBar() -> (UIWindow, UITabBar)? {
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        guard let window = windows.first(where: \.isKeyWindow) ?? windows.first, let tabBar = tabBar(in: window)
        else { return nil }
        return (window, tabBar)
    }

    private static func buttons(of tabBar: UITabBar) -> [UIView] {
        tabBar.subviews.flatMap { [$0] + $0.subviews }
            .filter { String(describing: type(of: $0)).contains("Button") && $0.bounds.width > 0 }
    }

    private static func tabBar(in view: UIView) -> UITabBar? {
        if let tabBar = view as? UITabBar { return tabBar }
        return view.subviews.lazy.compactMap(tabBar(in:)).first
    }
}
#endif
