import SwiftUI

extension EnvironmentValues {
    /// Opens the player over the whole window (macOS); nil where players are presented modally.
    @Entry var presentPlayer: PresentPlayerAction?
    /// Closes the window-overlay player; nil when the player is a sheet or full-screen cover.
    @Entry var closePlayer: ClosePlayerAction?
}

/// Equatable wrapper so re-setting the environment value doesn't invalidate readers on every update.
/// All instances compare equal: `MainTabView` always installs the same behavior (show the overlay player).
struct PresentPlayerAction: Equatable {
    let action: (PlaybackRequest) -> Void

    func callAsFunction(_ request: PlaybackRequest) { action(request) }

    static func == (lhs: Self, rhs: Self) -> Bool { true }
}

/// Equatable wrapper so re-setting the environment value doesn't invalidate readers on every update.
/// All instances compare equal: `MainTabView` always installs the same behavior (dismiss the overlay player).
struct ClosePlayerAction: Equatable {
    let action: () -> Void

    func callAsFunction() { action() }

    static func == (lhs: Self, rhs: Self) -> Bool { true }
}
