import SwiftUI

/// Opens another tab of the main tab view: Home's shortcuts.
struct OpenTabAction {
    let open: (MainTab) -> Void

    func callAsFunction(_ tab: MainTab) { open(tab) }
}

extension EnvironmentValues {
    @Entry var openTab = OpenTabAction { _ in }
}

/// Top of Home, over the icon's night sky: the app's icon and name; on iPhone, iPad and Mac, shortcuts to Movies,
/// Series, Live TV and My List (Apple TV reaches them from its tab bar).
struct HomeHeader: View {
    /// My List's "See All"; nil while it is empty.
    let onMyList: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            brand
                .padding(.horizontal)
            #if !os(tvOS)
            HomeShortcuts(onMyList: onMyList)
            #endif
        }
    }

    private var brand: some View {
        HStack(spacing: Self.spacing) {
            Image("AppLogo")
                .resizable()
                .frame(width: Self.logoSize, height: Self.logoSize)
                .clipShape(.rect(cornerRadius: Self.logoSize * 0.225, style: .continuous))
                .accessibilityHidden(true)
            Text(verbatim: "Zaptiva")
                .font(Self.font)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    #if os(tvOS)
    private static let logoSize: CGFloat = 56
    private static let spacing: CGFloat = 16
    private static let font = Font.title2.bold()
    #elseif os(macOS)
    private static let logoSize: CGFloat = 30
    private static let spacing: CGFloat = 10
    private static let font = Font.title.bold()
    #else
    private static let logoSize: CGFloat = 38
    private static let spacing: CGFloat = 12
    private static let font = Font.largeTitle.bold()
    #endif
}

#if !os(tvOS)
/// Movies, Series, Live TV and My List, each after its section's logo; a provider without movies or series has no
/// such tab, so no shortcut either.
private struct HomeShortcuts: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.openTab) private var openTab
    let onMyList: (() -> Void)?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if !store.missingKinds.contains(.movie) {
                    chip("Movies", section: .movies) { openTab(.movies) }
                }
                if !store.missingKinds.contains(.series) {
                    chip("Series", section: .series) { openTab(.series) }
                }
                chip("Live TV", section: .live) { openTab(.live) }
                if let onMyList {
                    chip("My List", section: nil, action: onMyList)
                }
            }
            .padding(.horizontal)
        }
    }

    /// My List has no section of its own: no logo.
    private func chip(_ title: LocalizedStringKey, section: AppSection?,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let section {
                    Image(section.logo)
                        .resizable()
                        .frame(width: 18, height: 18)
                        .accessibilityHidden(true)
                }
                Text(title)
            }
            .font(.subheadline.weight(.medium))
            .padding(.leading, section == nil ? 14 : 8)
            .padding(.trailing, 14)
            .padding(.vertical, 7)
            .background(Capsule().fill(Theme.surface))
            .foregroundStyle(.white)
        }
        .buttonStyle(.plain)
    }
}
#endif
