import SwiftUI

/// Opens another tab of the main tab view: Home's shortcuts.
struct OpenTabAction {
    let open: (MainTab) -> Void

    func callAsFunction(_ tab: MainTab) { open(tab) }
}

extension EnvironmentValues {
    @Entry var openTab = OpenTabAction { _ in }
}

/// Top of Home, over the icon's night sky: the app's icon and name. No shortcuts to the sections: they repeated the
/// tab bar or the sidebar on every device (My List has its own row).
struct HomeHeader: View {
    var body: some View {
        brand
            .padding(.horizontal)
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
