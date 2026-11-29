#if os(tvOS)
import SwiftUI

/// Apple TV transport for the VLC engine, modelled on the system player's: what plays (channel and programme,
/// series and episode, or movie), progress bar with elapsed and
/// remaining time at the bottom, driven from the remote rather than on-screen buttons.
///
/// - Select or Play/Pause: pause / resume (and show the bar)
/// - Left / right: back / forward 10 seconds; paused, they move the playhead instead
/// - Swiping on the remote's touch surface while paused: drags the playhead; playback goes there once the
///   finger rests (or on Select / Play)
/// - Up / down: previous / next channel when zapping through a list, else show the bar
/// - Down in an episode's last 30 seconds: next episode (see `UpNextButton`)
/// - Menu: hide the bar, or leave the player when it's hidden or paused
struct TVTransportOverlay: View {
    let controller: VLCPlayerController
    let request: PlaybackRequest
    let switcher: ChannelSwitcher?
    let onClose: () -> Void
    @Environment(\.upNext) private var upNext

    @State private var isVisible = true
    @State private var hideTask: Task<Void, Never>?
    /// "−10" / "+10" flashed in the middle after a skip.
    @State private var skip: Int?
    @State private var skipTask: Task<Void, Never>?
    @FocusState private var isFocused: Bool
    /// A swipe also sends a left / right move: that one is not a 10-second step on top of the drag.
    @State private var lastSwipe = Date.distantPast

    var body: some View {
        ZStack(alignment: .bottom) {
            // Takes the focus, hence the remote's presses, over the whole screen.
            Color.clear

            RemoteSwipe { fraction in
                guard !controller.isPlaying, controller.isSeekable else { return }
                controller.scrub(bySeconds: Double(fraction) * Self.swipeSpan(controller.progressSample?.duration))
                lastSwipe = .now
                show()
            }

            if isVisible {
                bar.transition(.opacity)
            }

            if let skip {
                skipBadge(skip)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.opacity)
            }
        }
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .focusable()
        .focused($isFocused)
        .onAppear {
            isFocused = true
            scheduleHide()
        }
        .onDisappear {
            hideTask?.cancel()
            skipTask?.cancel()
        }
        .onPlayPauseCommand { togglePlayback() }
        .onTapGesture { togglePlayback() }
        .onMoveCommand(perform: move)
        .onExitCommand {
            if isVisible && controller.isPlaying {
                withAnimation { isVisible = false }
            } else {
                onClose()
            }
        }
        .onChange(of: controller.isPlaying) { _, playing in
            if playing { scheduleHide() } else { show() }
        }
        .animation(.easeOut(duration: 0.25), value: isVisible)
        .animation(.easeOut(duration: 0.2), value: skip)
    }

    // MARK: Bar

    private var bar: some View {
        VStack(alignment: .leading, spacing: 22) {
            NowPlayingInfo(request: request)

            if controller.isSeekable {
                ProgressTrack(fraction: Double(controller.displayedPosition))
                HStack {
                    Label(controller.scrubTimeText ?? controller.elapsedText,
                          systemImage: controller.isPlaying ? "play.fill" : "pause.fill")
                    Spacer()
                    Text(controller.remainingText)
                }
                .font(.callout.monospacedDigit())
                .foregroundStyle(.white.opacity(0.8))
            } else {
                HStack(spacing: 24) {
                    Label("LIVE", systemImage: "circle.fill")
                        .font(.callout.weight(.bold))
                        .foregroundStyle(Theme.accent)
                    if !controller.isPlaying {
                        Image(systemName: "pause.fill")
                    }
                    if switcher != nil {
                        Label("Channels", systemImage: "chevron.up.chevron.down")
                            .font(.callout)
                            .foregroundStyle(.white.opacity(0.7))
                    }
                }
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 90)
        .padding(.top, 160)
        .padding(.bottom, 70)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LinearGradient(colors: [.clear, .black.opacity(0.8)], startPoint: .top, endPoint: .bottom)
        )
    }

    private func skipBadge(_ seconds: Int) -> some View {
        Image(systemName: seconds < 0 ? "gobackward.10" : "goforward.10")
            .font(.system(size: 64, weight: .semibold))
            .foregroundStyle(.white)
            .padding(40)
            .background(.ultraThinMaterial, in: Circle())
    }

    // MARK: Remote

    private func move(_ direction: MoveCommandDirection) {
        switch direction {
        case .left, .right:
            let seconds = direction == .left ? -10 : 10
            if controller.isPlaying {
                jump(seconds)
            } else if Date.now.timeIntervalSince(lastSwipe) > 0.4 {
                controller.scrub(bySeconds: Double(seconds))
                show()
            }
        case .up:
            if let switcher { switcher.previous() } else { show() }
        case .down:
            if let switcher {
                switcher.next()
            } else if let upNext, isNearEnd(controller.progressSample) {
                upNext.play()
            } else {
                show()
            }
        @unknown default:
            show()
        }
    }

    private func togglePlayback() {
        controller.commitScrub()
        controller.togglePlayPause()
        show()
    }

    private func jump(_ seconds: Int) {
        guard controller.isSeekable else {
            show()
            return
        }
        controller.jump(seconds: Int32(seconds))
        skip = seconds
        skipTask?.cancel()
        skipTask = Task {
            try? await Task.sleep(for: .seconds(0.8))
            guard !Task.isCancelled else { return }
            skip = nil
        }
        show()
    }

    private func show() {
        isVisible = true
        scheduleHide()
    }

    /// Seconds a swipe across the whole touch surface moves the playhead: an eighth of the video, a minute at least.
    private static func swipeSpan(_ duration: Double?) -> Double {
        max(60, (duration ?? 0) / 8)
    }

    /// Hides the bar a few seconds after the last press while playing; it stays while paused.
    private func scheduleHide() {
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled, controller.isPlaying else { return }
            isVisible = false
        }
    }
}

/// The system player's thin progress capsule with a playhead.
private struct ProgressTrack: View {
    let fraction: Double

    var body: some View {
        GeometryReader { proxy in
            let clamped = min(max(fraction, 0), 1)
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.25))
                Capsule().fill(.white)
                    .frame(width: proxy.size.width * clamped)
                Circle().fill(.white)
                    .frame(width: 22, height: 22)
                    .shadow(radius: 4)
                    .offset(x: proxy.size.width * clamped - 11)
            }
        }
        .frame(height: 10)
    }
}
/// Swipes on the Siri Remote's touch surface, as fractions of its width. The recognizer sits on the window, so it
/// sees the swipes whichever view has the focus, without taking the focus itself.
private struct RemoteSwipe: UIViewRepresentable {
    let onSwipe: (CGFloat) -> Void

    func makeUIView(context: Context) -> SwipeView {
        let view = SwipeView()
        view.isUserInteractionEnabled = false
        view.onSwipe = onSwipe
        return view
    }

    func updateUIView(_ view: SwipeView, context: Context) {
        view.onSwipe = onSwipe
    }

    final class SwipeView: UIView {
        var onSwipe: ((CGFloat) -> Void)?
        private lazy var recognizer: UIPanGestureRecognizer = {
            let recognizer = UIPanGestureRecognizer(target: self, action: #selector(pan(_:)))
            recognizer.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirect.rawValue)]
            recognizer.cancelsTouchesInView = false
            return recognizer
        }()

        override func didMoveToWindow() {
            super.didMoveToWindow()
            recognizer.view?.removeGestureRecognizer(recognizer)
            window?.addGestureRecognizer(recognizer)
        }

        @objc private func pan(_ recognizer: UIPanGestureRecognizer) {
            guard let view = recognizer.view, recognizer.state == .changed else { return }
            let translation = recognizer.translation(in: view)
            recognizer.setTranslation(.zero, in: view)
            onSwipe?(translation.x / max(view.bounds.width, 1))
        }
    }
}
#endif
