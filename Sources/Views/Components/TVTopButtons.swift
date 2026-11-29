#if os(tvOS)
import SwiftUI

/// The provider switcher at the top right, centred on the tab bar's buttons (measured: the system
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
        ProviderMenu()
            .menuStyle(.button)
            // Styled like the tab bar: Liquid Glass where the system has it, its buttons' height.
            .modifier(TabBarLikeStyle(height: buttonHeight))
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
#endif
