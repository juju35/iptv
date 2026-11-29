import SwiftUI

/// Channel zapping offered to the players while a live channel plays from a list.
struct ChannelSwitcher {
    let channelName: String
    let previous: () -> Void
    let next: () -> Void
    let toggleList: () -> Void
    /// The channel list is open (Apple TV: the remote's swipes then move in it, not in the player).
    var isListShown = false
}

extension EnvironmentValues {
    /// Set by `PlayerView` when the playing channel belongs to a list of several channels.
    @Entry var channelSwitcher: ChannelSwitcher?
}

/// Previous / next channel and channel list buttons, with the channel name, for the player controls.
/// On the Mac, ⌘↑ / ⌘↓ switch channels.
struct ChannelSwitchBar: View {
    @Environment(\.channelSwitcher) private var switcher

    var body: some View {
        if let switcher {
            HStack(spacing: 14) {
                Button(action: switcher.previous) {
                    Image(systemName: "chevron.up")
                }
                .commandShortcut(.upArrow)
                .accessibilityLabel("Previous channel")

                Text(switcher.channelName)
                    .font(.headline)
                    .lineLimit(1)

                Button(action: switcher.next) {
                    Image(systemName: "chevron.down")
                }
                .commandShortcut(.downArrow)
                .accessibilityLabel("Next channel")

                Button(action: switcher.toggleList) {
                    Image(systemName: "list.bullet")
                }
                .accessibilityLabel("Channel list")
            }
            .font(.title3.weight(.semibold))
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(.ultraThinMaterial, in: Capsule())
        }
    }
}

/// Channels of the list being watched, over the side of the player; picking one switches to it.
struct ChannelListPanel: View {
    let channels: [MediaItem]
    let current: MediaItem?
    let onSelect: (MediaItem) -> Void
    let onClose: () -> Void

    #if os(tvOS)
    /// Apple TV: the playing channel takes the focus when the list opens; swipes then move through the list.
    @FocusState private var focused: String?
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Channels").font(.headline)
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark.circle.fill").font(.title3)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close channel list")
            }
            .padding(.horizontal, Self.inset)
            .padding(.top, Self.topInset)
            .padding(.bottom, 12)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(channels) { channel in
                            Button { onSelect(channel) } label: {
                                ChannelRow(channel: channel, isHighlighted: channel.id == current?.id)
                            }
                            #if os(tvOS)
                            // The sidebar's rows: white under the focus, nothing behind the others (the card
                            // style stacked a platter behind each one and spilled past the panel).
                            .buttonStyle(SidebarRowStyle(isSelected: false))
                            .focused($focused, equals: channel.id)
                            #else
                            .buttonStyle(.plain)
                            #endif
                            .id(channel.id)
                        }
                    }
                    .padding(.horizontal, Self.inset)
                    .padding(.bottom, Self.topInset)
                }
                #if os(tvOS)
                // The focused row grows a little: room for it.
                .scrollClipDisabled()
                #endif
                .onAppear {
                    if let current { proxy.scrollTo(current.id, anchor: .center) }
                    #if os(tvOS)
                    focused = current?.id ?? channels.first?.id
                    #endif
                }
            }
        }
        // Apple TV: the player ignores the screen's safe area, so the panel keeps clear of the edge itself.
        .padding(.trailing, Self.edgeInset)
        .frame(width: Theme.channelListMinWidth + Self.inset * 2 + Self.edgeInset)
        .frame(maxHeight: .infinity)
        // The screens' background, in the icon's colours, rather than a grey material over the picture.
        .background(AppBackdrop())
        .foregroundStyle(.white)
        #if os(tvOS)
        // Menu closes the list, back to the player.
        .onExitCommand(perform: onClose)
        #endif
    }

    #if os(tvOS)
    private static let inset: CGFloat = 36
    private static let topInset: CGFloat = 60
    private static let edgeInset: CGFloat = 60
    #else
    private static let inset: CGFloat = 12
    private static let topInset: CGFloat = 16
    private static let edgeInset: CGFloat = 0
    #endif
}

private extension View {
    /// ⌘ + `key`, where keyboards exist (not on tvOS).
    @ViewBuilder
    func commandShortcut(_ key: KeyEquivalent) -> some View {
        #if os(tvOS)
        self
        #else
        keyboardShortcut(key, modifiers: .command)
        #endif
    }
}
