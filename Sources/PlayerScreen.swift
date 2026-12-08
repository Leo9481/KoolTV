import SwiftUI
import AVFoundation
import AVKit
import Combine
import UIKit

struct PlayerScreen: View {
    let channels: [Channel]
    let initialChannel: Channel
    var onChannelChange: (Channel) -> Void = { _ in }

    @EnvironmentObject private var store: Store
    @EnvironmentObject private var epg: EPGStore
    @Environment(\.dismiss) private var dismiss
    @State private var currentIndex: Int
    @State private var player: AVPlayer?
    @State private var failure = false
    @State private var failureDetail: String?
    @State private var loading = true
    @State private var attempt = 0
    @State private var hadStartedPlaying = false
    @State private var autoRetried = false
    @State private var subscriptions = Set<AnyCancellable>()
    @State private var surfMode = true
    @State private var showOSD = true
    @State private var osdTask: Task<Void, Never>?
    @State private var modeBanner: String?
    @State private var modeBannerTask: Task<Void, Never>?

    init(channels: [Channel], initialChannel: Channel, onChannelChange: @escaping (Channel) -> Void = { _ in }) {
        self.channels = channels.isEmpty ? [initialChannel] : channels
        self.initialChannel = initialChannel
        self.onChannelChange = onChannelChange
        let idx = self.channels.firstIndex(where: { $0.id == initialChannel.id }) ?? 0
        _currentIndex = State(initialValue: idx)
    }

    private var channel: Channel {
        channels.indices.contains(currentIndex) ? channels[currentIndex] : initialChannel
    }

    private var playbackTaskID: String {
        "\(channel.id)#\(attempt)"
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if failure {
                Theme.background

                VStack(spacing: 24) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 48))
                        .foregroundStyle(Theme.accent)
                    Text(channel.available ? "Unable to play \(channel.name)." : "\(channel.name) is unavailable.")
                        .font(.title3.bold())
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                    if let failureDetail, !failureDetail.isEmpty {
                        Text(failureDetail)
                            .font(.callout)
                            .foregroundStyle(.white.opacity(0.65))
                            .multilineTextAlignment(.center)
                    }
                    HStack(spacing: 20) {
                        if channels.count > 1 {
                            Button("Previous") { stepChannel(-1) }
                                .buttonStyle(ActionPillButtonStyle())
                        }
                        Button("Retry") {
                            autoRetried = false
                            attempt += 1
                        }
                        .buttonStyle(ActionPillButtonStyle(prominent: true))
                        if channels.count > 1 {
                            Button("Next") { stepChannel(1) }
                                .buttonStyle(ActionPillButtonStyle())
                        }
                        Button("Back to channels") { dismiss() }
                            .buttonStyle(ActionPillButtonStyle())
                    }
                    .padding(.top, 8)
                }
                .padding(48)
                .frame(maxWidth: 920)
                .background(
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .fill(Theme.surface)
                        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Theme.border, lineWidth: 1))
                )
            } else {
                FullScreenPlayerView(
                    player: player,
                    surfMode: surfMode,
                    onPreviousChannel: { stepChannel(-1) },
                    onNextChannel: { stepChannel(1) },
                    onToggleSurfMode: { toggleSurfMode() },
                    onShowOSD: { flashOSD() }
                )
                .ignoresSafeArea()

                if loading {
                    VStack(spacing: 16) {
                        ProgressView()
                            .tint(.white)
                            .scaleEffect(1.3)
                        Text("Tuning \(channel.name)…")
                            .font(.headline)
                            .foregroundStyle(.white)
                    }
                    .padding(.horizontal, 36)
                    .padding(.vertical, 26)
                    .background(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .fill(Theme.surface.opacity(0.92))
                            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Theme.border, lineWidth: 1))
                    )
                    .allowsHitTesting(false)
                }

                // Channel Zap OSD Banner (bottom-left, auto-hides)
                if showOSD {
                    VStack {
                        Spacer()
                        HStack {
                            channelOSDBanner
                            Spacer()
                        }
                        .padding(.horizontal, 60)
                        .padding(.bottom, 54)
                    }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .allowsHitTesting(false)
                }

                // Mode Switch HUD Pill (top-center, auto-hides)
                if let modeBanner {
                    VStack {
                        Text(modeBanner)
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 28)
                            .padding(.vertical, 14)
                            .background(
                                Capsule()
                                    .fill(Theme.surfaceElevated.opacity(0.95))
                                    .overlay(Capsule().strokeBorder(Theme.accent.opacity(0.65), lineWidth: 1.5))
                            )
                            .shadow(color: .black.opacity(0.55), radius: 16, y: 8)
                            .padding(.top, 44)
                        Spacer()
                    }
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .allowsHitTesting(false)
                }
            }
        }
        .preferredColorScheme(.dark)
        .task(id: playbackTaskID) {
            stop()
            failure = false
            failureDetail = nil
            loading = true
            hadStartedPlaying = false
            flashOSD()
            do {
                let url = try await store.provider.playback(for: channel)
                try Task.checkCancellation()
                try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
                try? AVAudioSession.sharedInstance().setActive(true)
                let item = AVPlayerItem(url: url)
                let active = AVPlayer(playerItem: item)
                player = active
                item.publisher(for: \.status).receive(on: DispatchQueue.main).sink {
                    if $0 == .failed { fail(item.error?.localizedDescription) }
                }.store(in: &subscriptions)
                active.publisher(for: \.status).receive(on: DispatchQueue.main).sink {
                    if $0 == .failed { fail(active.error?.localizedDescription) }
                }.store(in: &subscriptions)
                active.publisher(for: \.timeControlStatus).receive(on: DispatchQueue.main).sink { status in
                    loading = status == .waitingToPlayAtSpecifiedRate
                    if status == .playing {
                        hadStartedPlaying = true
                        autoRetried = false
                    }
                }.store(in: &subscriptions)
                NotificationCenter.default.publisher(for: .AVPlayerItemFailedToPlayToEndTime, object: item)
                    .receive(on: DispatchQueue.main).sink { note in
                        let error = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
                        fail(error?.localizedDescription)
                    }.store(in: &subscriptions)
                active.play()
            } catch {
                if !Task.isCancelled { fail((error as? LocalizedError)?.errorDescription ?? error.localizedDescription) }
            }
        }
        .onDisappear {
            osdTask?.cancel()
            modeBannerTask?.cancel()
            stop()
        }
    }

    private var channelOSDBanner: some View {
        let accent = Theme.accentColor(for: channel)
        let isFav = store.favoriteSet.contains(channel.id)
        let nowNext = epg.nowNext(for: channel)
        return HStack(spacing: 18) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [accent.opacity(0.95), accent.opacity(0.55)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                Text(Theme.monogram(for: channel.name))
                    .font(.system(size: 24, weight: .black, design: .rounded))
                    .foregroundStyle(.white)
            }
            .frame(width: 60, height: 60)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    Text(channel.name)
                        .font(.title3.bold())
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if isFav {
                        Image(systemName: "star.fill")
                            .font(.callout)
                            .foregroundStyle(Theme.gold)
                    }
                }
                if let nowNext {
                    HStack(spacing: 10) {
                        Text(nowNext.now.title)
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.92))
                            .lineLimit(1)
                        Text(nowNext.now.timeRange)
                            .font(.caption.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(.white.opacity(0.6))
                    }
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.14))
                            Capsule()
                                .fill(Theme.accent)
                                .frame(width: max(4, geo.size.width * nowNext.now.progress()))
                        }
                    }
                    .frame(maxWidth: 420, maxHeight: 4)
                }
                HStack(spacing: 10) {
                    Text("\(currentIndex + 1) / \(channels.count)")
                        .font(.caption.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.85))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color.white.opacity(0.12)))
                    if let country = channel.country {
                        Text(country)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.8))
                    }
                    Text(surfMode ? "▲▼ Change channel · Hold ⏯ Controls" : "Player Controls · Hold ⏯ Channel Surf")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.55))
                }
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 16)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(Theme.surface.opacity(0.92))
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Theme.border, lineWidth: 1))
        )
        .shadow(color: .black.opacity(0.6), radius: 20, y: 10)
    }

    private func stepChannel(_ delta: Int) {
        guard channels.count > 1 else {
            flashOSD()
            return
        }
        autoRetried = false
        currentIndex = (currentIndex + delta + channels.count) % channels.count
        onChannelChange(channel)
        flashOSD()
    }

    private func toggleSurfMode() {
        surfMode.toggle()
        modeBannerTask?.cancel()
        withAnimation(.easeOut(duration: 0.2)) {
            modeBanner = surfMode
                ? "Channel Surf Mode · ▲▼ Change Channel"
                : "Player Controls Mode · Hold ⏯ to Zap"
        }
        modeBannerTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.25)) {
                modeBanner = nil
            }
        }
    }

    private func flashOSD() {
        osdTask?.cancel()
        withAnimation(.easeOut(duration: 0.2)) {
            showOSD = true
        }
        osdTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(3.5))
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.3)) {
                showOSD = false
            }
        }
    }

    private func fail(_ detail: String? = nil) {
        if hadStartedPlaying && !autoRetried && channel.resolver != nil {
            autoRetried = true
            hadStartedPlaying = false
            attempt += 1
            return
        }
        stop()
        loading = false
        failureDetail = detail
        failure = true
    }

    private func stop() {
        subscriptions.removeAll()
        player?.pause()
        player = nil
    }
}

private struct FullScreenPlayerView: UIViewControllerRepresentable {
    let player: AVPlayer?
    let surfMode: Bool
    let onPreviousChannel: () -> Void
    let onNextChannel: () -> Void
    let onToggleSurfMode: () -> Void
    let onShowOSD: () -> Void

    func makeUIViewController(context: Context) -> ChannelSurfingPlayerViewController {
        let controller = ChannelSurfingPlayerViewController()
        controller.onPreviousChannel = onPreviousChannel
        controller.onNextChannel = onNextChannel
        controller.onToggleSurfMode = onToggleSurfMode
        controller.onShowOSD = onShowOSD
        controller.update(player: player, surfMode: surfMode)
        return controller
    }

    func updateUIViewController(_ uiViewController: ChannelSurfingPlayerViewController, context: Context) {
        uiViewController.onPreviousChannel = onPreviousChannel
        uiViewController.onNextChannel = onNextChannel
        uiViewController.onToggleSurfMode = onToggleSurfMode
        uiViewController.onShowOSD = onShowOSD
        uiViewController.update(player: player, surfMode: surfMode)
    }
}

private final class ChannelSurfingPlayerViewController: UIViewController {
    var onPreviousChannel: (() -> Void)?
    var onNextChannel: (() -> Void)?
    var onToggleSurfMode: (() -> Void)?
    var onShowOSD: (() -> Void)?

    private let playerVC = AVPlayerViewController()
    private let surfCaptureView = SurfCaptureView()
    private var surfMode = true
    private var upSwipe: UISwipeGestureRecognizer!
    private var downSwipe: UISwipeGestureRecognizer!

    override var preferredFocusEnvironments: [UIFocusEnvironment] {
        surfMode ? [surfCaptureView] : [playerVC]
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        addChild(playerVC)
        playerVC.view.frame = view.bounds
        playerVC.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(playerVC.view)
        playerVC.didMove(toParent: self)

        surfCaptureView.frame = view.bounds
        surfCaptureView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        surfCaptureView.onUp = { [weak self] in self?.onPreviousChannel?() }
        surfCaptureView.onDown = { [weak self] in self?.onNextChannel?() }
        surfCaptureView.onSelect = { [weak self] in self?.onShowOSD?() }
        view.addSubview(surfCaptureView)

        // Long-press Play/Pause toggles between Channel Surf mode and normal Player Controls mode
        let longPressPlayPause = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPressPlayPause(_:)))
        longPressPlayPause.allowedPressTypes = [NSNumber(value: UIPress.PressType.playPause.rawValue)]
        longPressPlayPause.minimumPressDuration = 0.6
        view.addGestureRecognizer(longPressPlayPause)

        // Short-press Play/Pause toggles play/pause while in Channel Surf mode
        let tapPlayPause = UITapGestureRecognizer(target: self, action: #selector(handleTapPlayPause))
        tapPlayPause.allowedPressTypes = [NSNumber(value: UIPress.PressType.playPause.rawValue)]
        tapPlayPause.require(toFail: longPressPlayPause)
        surfCaptureView.addGestureRecognizer(tapPlayPause)

        // Siri Remote touch swipe Up/Down in Channel Surf mode
        upSwipe = UISwipeGestureRecognizer(target: self, action: #selector(handleSwipeUp))
        upSwipe.direction = .up
        surfCaptureView.addGestureRecognizer(upSwipe)

        downSwipe = UISwipeGestureRecognizer(target: self, action: #selector(handleSwipeDown))
        downSwipe.direction = .down
        surfCaptureView.addGestureRecognizer(downSwipe)

        applyMode()
    }

    func update(player: AVPlayer?, surfMode: Bool) {
        if playerVC.player !== player {
            playerVC.player = player
        }
        if self.surfMode != surfMode {
            self.surfMode = surfMode
            applyMode()
        }
    }

    private func applyMode() {
        playerVC.showsPlaybackControls = !surfMode
        playerVC.view.isUserInteractionEnabled = !surfMode
        surfCaptureView.isSurfEnabled = surfMode
        surfCaptureView.isUserInteractionEnabled = surfMode
        upSwipe?.isEnabled = surfMode
        downSwipe?.isEnabled = surfMode
        setNeedsFocusUpdate()
        updateFocusIfNeeded()
    }

    @objc private func handleLongPressPlayPause(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began else { return }
        onToggleSurfMode?()
    }

    @objc private func handleTapPlayPause() {
        guard surfMode, let player = playerVC.player else { return }
        if player.timeControlStatus == .playing {
            player.pause()
        } else {
            player.play()
        }
        onShowOSD?()
    }

    @objc private func handleSwipeUp() {
        guard surfMode else { return }
        onPreviousChannel?()
    }

    @objc private func handleSwipeDown() {
        guard surfMode else { return }
        onNextChannel?()
    }
}

private final class SurfCaptureView: UIView {
    var isSurfEnabled = true
    var onUp: (() -> Void)?
    var onDown: (() -> Void)?
    var onSelect: (() -> Void)?

    override var canBecomeFocused: Bool { isSurfEnabled }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        guard isSurfEnabled else {
            super.pressesBegan(presses, with: event)
            return
        }
        var unhandled = Set<UIPress>()
        for press in presses {
            switch press.type {
            case .upArrow:
                onUp?()
            case .downArrow:
                onDown?()
            case .leftArrow, .rightArrow:
                // Intentionally ignore Left/Right D-pad in fullscreen Channel Surf mode
                break
            case .select:
                onSelect?()
            default:
                unhandled.insert(press)
            }
        }
        if !unhandled.isEmpty {
            super.pressesBegan(unhandled, with: event)
        }
    }
}
