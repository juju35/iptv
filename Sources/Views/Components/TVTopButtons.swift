#if os(tvOS)
import SwiftUI

/// Search and the provider switcher at the top right, centred on the tab bar's buttons (measured: the system
/// doesn't say where it draws them), as far from the right edge as the bar's first button from the left.
struct TVTopButtons: View {
    let isEnabled: Bool
    /// Window coordinates of the tab bar's buttons: vertical centre and left edge.
    @State private var barCentre: CGFloat = 89
    @State private var barInset: CGFloat = 53
    /// Height of the bar's buttons: these take the same.
    @State private var buttonHeight: CGFloat = 70
    @State private var height: CGFloat = 0

    var body: some View {
        HStack(spacing: 24) {
            // Left from search: the focus engine doesn't find the tab bar there by itself.
            TabBarFocusGuide()
                .frame(width: 40, height: buttonHeight)
            TVSearchButton()
            ProviderMenu()
                .menuStyle(.button)
        }
        // Styled like the tab bar, each on its own: Liquid Glass where the system has it, its buttons' height.
        .modifier(TabBarLikeStyle(height: buttonHeight))
        // One focus section (not drawn): right from search reaches the switcher.
        .focusSection()
        .disabled(!isEnabled)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        .padding(.top, max(0, barCentre - height / 2))
        .padding(.trailing, barInset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        .ignoresSafeArea()
        .task {
            // The bar lays out after the first frame.
            for delay in [0.3, 1.0] {
                try? await Task.sleep(for: .seconds(delay))
                guard let frame = TabBarFocus.buttonsFrame(), frame.midY > 0 else { continue }
                barCentre = frame.midY
                barInset = max(frame.minX, 40)
                if frame.height > 30 { buttonHeight = frame.height }
            }
        }
    }
}

/// The tab bar's look: the system's Liquid Glass buttons (tvOS 26), else a translucent capsule, white with dark text
/// under the focus.
private struct TabBarLikeStyle: ViewModifier {
    let height: CGFloat

    func body(content: Content) -> some View {
        if #available(tvOS 26.0, *) {
            // The system's own glass buttons keep the system's height, as the tab bar does.
            content
                .buttonStyle(.glass)
                .buttonBorderShape(.capsule)
        } else {
            content.buttonStyle(TabBarLikeButtonStyle(height: height))
        }
    }
}

/// Like the tab bar before Liquid Glass: a translucent capsule, white with dark text under the focus.
private struct TabBarLikeButtonStyle: ButtonStyle {
    let height: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        Label(configuration: configuration, height: height)
    }

    private struct Label: View {
        @Environment(\.isFocused) private var isFocused
        let configuration: ButtonStyleConfiguration
        let height: CGFloat

        var body: some View {
            configuration.label
                .font(.headline)
                .foregroundStyle(isFocused ? Color.black : Color.white.opacity(0.85))
                .padding(.horizontal, 28)
                .frame(height: height)
                .background {
                    if isFocused {
                        Capsule().fill(Color.white)
                    } else {
                        Capsule().fill(.regularMaterial)
                    }
                }
                .scaleEffect(isFocused ? 1.05 : configuration.isPressed ? 0.97 : 1)
                .animation(.easeOut(duration: 0.15), value: isFocused)
        }
    }
}

/// An invisible focus guide left of the search button that hands the focus to the tab bar (its selected tab).
/// Off while the focus is in the bar, so moving right from the bar still reaches the search button.
private struct TabBarFocusGuide: UIViewRepresentable {
    func makeUIView(context: Context) -> GuideView { GuideView() }

    func updateUIView(_ view: GuideView, context: Context) {}

    final class GuideView: UIView {
        private let guide = UIFocusGuide()
        private var observer: NSObjectProtocol?

        override init(frame: CGRect) {
            super.init(frame: frame)
            addLayoutGuide(guide)
            NSLayoutConstraint.activate([
                guide.leadingAnchor.constraint(equalTo: leadingAnchor),
                guide.trailingAnchor.constraint(equalTo: trailingAnchor),
                guide.topAnchor.constraint(equalTo: topAnchor),
                guide.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
            observer = NotificationCenter.default.addObserver(
                forName: UIFocusSystem.didUpdateNotification, object: nil, queue: .main
            ) { [weak self] note in
                let context = note.userInfo?[UIFocusSystem.focusUpdateContextUserInfoKey] as? UIFocusUpdateContext
                let next = context?.nextFocusedItem as? UIView
                MainActor.assumeIsolated { self?.update(focused: next) }
            }
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        deinit {
            if let observer { NotificationCenter.default.removeObserver(observer) }
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            update(focused: nil)
        }

        private func update(focused: UIView?) {
            guard let tabBar = TabBarFocus.windowAndTabBar()?.1 else {
                guide.isEnabled = false
                return
            }
            guide.preferredFocusEnvironments = [tabBar]
            guide.isEnabled = !(focused?.isDescendant(of: tabBar) ?? false)
        }
    }
}

/// Apple TV's search: a magnifying glass beside the provider switcher, opening the search screen over the tabs.
private struct TVSearchButton: View {
    /// Screenshot mode: `-demoScreen search` opens it.
    @State private var isSearching = Demo.isOn && Demo.screen == .search

    var body: some View {
        Button {
            isSearching = true
        } label: {
            Image(systemName: "magnifyingglass")
        }
        .accessibilityLabel("Search")
        .fullScreenCover(isPresented: $isSearching) {
            // Opaque: a full-screen cover is transparent on Apple TV and the tab showed through.
            SearchView()
                .background(Theme.background.ignoresSafeArea())
        }
    }
}
#endif
