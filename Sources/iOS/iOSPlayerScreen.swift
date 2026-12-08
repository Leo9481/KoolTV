import SwiftUI
import AVFoundation
import AVKit
import Combine
import UIKit

struct iOSPlayerScreen: View {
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
        let nowNext = epg.nowNext(for: channel)
        ZStack {
            Color.black.ignoresSafeArea()

            if failure {
                iOSTheme.background

                VStack(spacing: 18) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 40))
                        .foregroundStyle(iOSTheme.accent)
                    Text(channel.available ? "Unable to play \(channel.name)." : "\(channel.name) is unavailable.")
                        .font(.headline)
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                    if let failureDetail, !failureDetail.isEmpty {
                        Text(failureDetail)
                            .font(.footnote)
                            .foregroundStyle(.white.opacity(0.65))
                            .multilineTextAlignment(.center)
                    }
                    HStack(spacing: 12) {
                        if channels.count > 1 {
                            Button {
                                stepChannel(-1)
                            } label: {
                                Label("Prev", systemImage: "chevron.left")
                            }
                            .buttonStyle(.bordered)
                        }
                        Button("Retry") {
                            autoRetried = false
                            attempt += 1
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(iOSTheme.accent)
                        if channels.count > 1 {
                            Button {
                                stepChannel(1)
                            } label: {
                                Label("Next", systemImage: "chevron.right")
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                    Button("Back to channels") { dismiss() }
                        .buttonStyle(.bordered)
                        .padding(.top, 4)
                }
                .padding(28)
                .frame(maxWidth: 440)
                .background(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(iOSTheme.surface)
                        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(iOSTheme.border, lineWidth: 1))
                )
                .padding(24)
            } else {
                VStack(spacing: 0) {
                    // Compact Top Channel Zapper Bar
                    HStack(spacing: 12) {
                        Button {
                            dismiss()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.body.weight(.bold))
                                .foregroundStyle(.white)
                                .frame(width: 36, height: 36)
                                .background(Circle().fill(Color.white.opacity(0.14)))
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            Text(channel.name)
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            HStack(spacing: 8) {
                                Text("\(currentIndex + 1) / \(channels.count)")
                                    .font(.caption2.weight(.bold))
                                    .monospacedDigit()
                                    .foregroundStyle(.white.opacity(0.75))
                                if let nowNext {
                                    Text(nowNext.now.title)
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.white.opacity(0.85))
                                        .lineLimit(1)
                                } else if let country = channel.country {
                                    Text(country)
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.white.opacity(0.65))
                                }
                            }
                        }

                        Spacer(minLength: 8)

                        Button {
                            store.toggle(channel.id)
                        } label: {
                            Image(systemName: store.favoriteSet.contains(channel.id) ? "star.fill" : "star")
                                .font(.body)
                                .foregroundStyle(store.favoriteSet.contains(channel.id) ? iOSTheme.gold : .white.opacity(0.75))
                                .frame(width: 36, height: 36)
                                .background(Circle().fill(Color.white.opacity(0.12)))
                        }

                        if channels.count > 1 {
                            HStack(spacing: 6) {
                                Button { stepChannel(-1) } label: {
                                    Image(systemName: "chevron.up")
                                        .font(.body.weight(.bold))
                                        .foregroundStyle(.white)
                                        .frame(width: 36, height: 36)
                                        .background(Circle().fill(Color.white.opacity(0.14)))
                                }
                                Button { stepChannel(1) } label: {
                                    Image(systemName: "chevron.down")
                                        .font(.body.weight(.bold))
                                        .foregroundStyle(.white)
                                        .frame(width: 36, height: 36)
                                        .background(Circle().fill(Color.white.opacity(0.14)))
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(iOSTheme.canvas.opacity(0.95))

                    ZStack {
                        iOSAVPlayerView(player: player)
                            .ignoresSafeArea(edges: .bottom)

                        if loading {
                            VStack(spacing: 12) {
                                ProgressView().tint(.white)
                                Text("Tuning \(channel.name)…")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(.white)
                            }
                            .padding(.horizontal, 22)
                            .padding(.vertical, 16)
                            .background(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .fill(iOSTheme.surface.opacity(0.92))
                                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(iOSTheme.border, lineWidth: 1))
                            )
                            .allowsHitTesting(false)
                        }
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
        .statusBarHidden(true)
        .task(id: playbackTaskID) {
            stop()
            failure = false
            failureDetail = nil
            loading = true
            hadStartedPlaying = false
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
        .onDisappear { stop() }
    }

    private func stepChannel(_ delta: Int) {
        guard channels.count > 1 else { return }
        autoRetried = false
        currentIndex = (currentIndex + delta + channels.count) % channels.count
        onChannelChange(channel)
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

private struct iOSAVPlayerView: UIViewControllerRepresentable {
    let player: AVPlayer?

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.allowsPictureInPicturePlayback = true
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        controller.showsPlaybackControls = true
        controller.player = player
        return controller
    }

    func updateUIViewController(_ uiViewController: AVPlayerViewController, context: Context) {
        if uiViewController.player !== player {
            uiViewController.player = player
        }
    }
}
