import SwiftUI

// MARK: - Categories

/// An entry of the category sidebar / chips.
struct ChipOption<ID: Hashable>: Identifiable {
    let id: ID
    let title: String
    var systemImage: String?
    var count: Int?
}

/// Vertical category list with counts (large screens).
struct CategorySidebar<ID: Hashable>: View {
    let options: [ChipOption<ID>]
    @Binding var selection: ID

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Self.rowSpacing) {
                ForEach(options) { option in
                    row(option)
                }
            }
            .padding(Self.padding)
        }
        #if os(tvOS)
        // The focused row grows a little: room for it.
        .scrollClipDisabled()
        #else
        .background(Theme.surface.opacity(0.35))
        #endif
    }

    @ViewBuilder
    private func row(_ option: ChipOption<ID>) -> some View {
        let isSelected = option.id == selection
        let button = Button {
            selection = option.id
        } label: {
            HStack(spacing: 10) {
                if let systemImage = option.systemImage {
                    Image(systemName: systemImage).frame(width: Self.iconWidth)
                }
                Text(option.title).lineLimit(1)
                Spacer(minLength: 4)
                if let count = option.count {
                    Text("\(count)")
                        .font(Self.countFont)
                        .foregroundStyle(.secondary)
                }
            }
            .font(Self.rowFont.weight(isSelected ? .semibold : .regular))
            .padding(.horizontal, Self.rowInset.width)
            .padding(.vertical, Self.rowInset.height)
            #if !os(tvOS)
            .background(RoundedRectangle(cornerRadius: 8).fill(isSelected ? Self.selectionFill : .clear))
            #endif
            .contentShape(Rectangle())
        }
        #if os(tvOS)
        button.buttonStyle(SidebarRowStyle(isSelected: isSelected))
        #else
        button.buttonStyle(.plain)
        #endif
    }

    // (Computed: generic types can't have static stored properties.)
    #if os(tvOS)
    private static var iconWidth: CGFloat { 40 }
    private static var rowFont: Font { .callout }
    private static var countFont: Font { .caption.monospacedDigit() }
    private static var rowSpacing: CGFloat { 6 }
    private static var padding: CGFloat { 24 }
    private static var rowInset: CGSize { CGSize(width: 22, height: 14) }
    #else
    private static var countFont: Font { .caption.monospacedDigit() }
    private static var rowSpacing: CGFloat { 2 }
    private static var padding: CGFloat { 8 }
    private static var rowInset: CGSize { CGSize(width: 12, height: 8) }
    private static var iconWidth: CGFloat { 18 }
    private static var rowFont: Font { .subheadline }
    private static var selectionFill: Color { Theme.accent.opacity(0.9) }
    #endif
}

#if os(tvOS)
/// Apple TV list row: the icon's violet under the focus, a quiet fill for the selected one, nothing behind the
/// others (the card style stacked a platter behind every row). White text throughout: rows whose own texts are
/// white (channel rows) stayed unreadable on a white focus.
struct SidebarRowStyle: ButtonStyle {
    let isSelected: Bool

    func makeBody(configuration: Configuration) -> some View {
        Row(configuration: configuration, isSelected: isSelected)
    }

    private struct Row: View {
        @Environment(\.isFocused) private var isFocused
        let configuration: ButtonStyleConfiguration
        let isSelected: Bool

        var body: some View {
            configuration.label
                .foregroundStyle(Color.white.opacity(isFocused || isSelected ? 1 : 0.75))
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(isFocused ? Theme.accent : Color.white.opacity(isSelected ? 0.14 : 0))
                )
                .scaleEffect(isFocused ? 1.04 : configuration.isPressed ? 0.98 : 1)
                .shadow(color: .black.opacity(isFocused ? 0.35 : 0), radius: 14, y: 8)
                .animation(.easeOut(duration: 0.15), value: isFocused)
        }
    }
}
#endif

/// Horizontal, scrolling category chips.
struct CategoryChips<ID: Hashable>: View {
    let options: [ChipOption<ID>]
    @Binding var selection: ID

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 8) {
                ForEach(options) { option in
                    chip(option)
                }
            }
            .padding(.horizontal)
            #if os(tvOS)
            .padding(.vertical, 20)
            #endif
        }
        #if os(tvOS)
        .scrollClipDisabled()
        #endif
    }

    @ViewBuilder
    private func chip(_ option: ChipOption<ID>) -> some View {
        let isSelected = option.id == selection
        #if os(tvOS)
        // System capsules: translucent, white when focused; the selected one stays filled.
        Button {
            selection = option.id
        } label: {
            label(option)
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .overlay {
            if isSelected {
                Capsule().strokeBorder(.white.opacity(0.9), lineWidth: 3)
            }
        }
        #else
        Button {
            selection = option.id
        } label: {
            label(option)
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(Capsule().fill(isSelected ? Theme.accent : Theme.surface))
                .foregroundStyle(isSelected ? .white : Theme.textSecondary)
        }
        .buttonStyle(.plain)
        #endif
    }

    private func label(_ option: ChipOption<ID>) -> some View {
        HStack(spacing: 6) {
            if let systemImage = option.systemImage {
                Image(systemName: systemImage)
            }
            Text(option.title).lineLimit(1)
        }
        #if os(tvOS)
        .font(.callout.weight(.semibold))
        #else
        .font(.subheadline.weight(.semibold))
        #endif
    }
}

// MARK: - Favorites context menu

/// Long press (or right click) on a channel, movie or series to add or remove it from the favorites.
private struct FavoriteContextMenu: ViewModifier {
    @EnvironmentObject private var store: AppStore
    let item: MediaItem
    /// Offers to drop the item from Continue Watching (in that row).
    let inContinueWatching: Bool

    func body(content: Content) -> some View {
        content.contextMenu {
            Button {
                store.toggleFavorite(item)
            } label: {
                // Channels have favorites; movies and series go to My List.
                switch (item.kind == .live, store.isFavorite(item)) {
                case (true, true): Label("Remove from Favorites", systemImage: "heart.slash")
                case (true, false): Label("Add to Favorites", systemImage: "heart")
                case (false, true): Label("Remove from My List", systemImage: "checkmark")
                case (false, false): Label("Add to My List", systemImage: "plus")
                }
            }
            if inContinueWatching {
                Button(role: .destructive) {
                    store.removeFromContinueWatching(item)
                } label: {
                    Label("Remove from Continue Watching", systemImage: "xmark.circle")
                }
            }
        }
    }
}

extension View {
    /// Long press (right click on the Mac): add to / remove from the favorites, and in the Continue Watching row,
    /// drop the movie or series from it.
    func favoriteContextMenu(_ item: MediaItem, inContinueWatching: Bool = false) -> some View {
        modifier(FavoriteContextMenu(item: item, inContinueWatching: inContinueWatching))
    }
}
