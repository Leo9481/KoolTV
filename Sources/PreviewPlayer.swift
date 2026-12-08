import SwiftUI
import AVFoundation
import Combine
import UIKit

struct PreviewVideoLayer: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlayerLayerView {
        let view = PlayerLayerView()
        view.playerLayer.player = player
        return view
    }

    func updateUIView(_ uiView: PlayerLayerView, context: Context) {
        if uiView.playerLayer.player !== player {
            uiView.playerLayer.player = player
        }
    }

    final class PlayerLayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            backgroundColor = .clear
            playerLayer.videoGravity = .resizeAspectFill
        }

        required init?(coder: NSCoder) { nil }
    }
}

@MainActor
final class PreviewController: ObservableObject {
    enum State: Equatable {
        case idle
        case waiting
        case loading
        case playing
        case failed
    }

    @Published private(set) var activeChannelID: String?
    @Published private(set) var state: State = .idle
    @Published private(set) var player: AVPlayer?

    private var task: Task<Void, Never>?
    private var subscriptions = Set<AnyCancellable>()

    func schedule(channel: Channel?, provider: any LiveProvider, enabled: Bool) {
        guard enabled, let channel, channel.available else {
            stop()
            return
        }
        if channel.id == activeChannelID && state != .idle && state != .failed {
            return
        }
        stop()
        activeChannelID = channel.id
        state = .waiting

        task = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .seconds(3))
                try Task.checkCancellation()
                guard let self, self.activeChannelID == channel.id else { return }
                self.state = .loading

                let url = try await provider.playback(for: channel)
                try Task.checkCancellation()
                guard self.activeChannelID == channel.id else { return }

                try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
                try? AVAudioSession.sharedInstance().setActive(true)

                let item = AVPlayerItem(url: url)
                let active = AVPlayer(playerItem: item)
                self.player = active

                item.publisher(for: \.status)
                    .receive(on: DispatchQueue.main)
                    .sink { [weak self] status in
                        if status == .failed { self?.fail() }
                    }
                    .store(in: &self.subscriptions)

                active.publisher(for: \.status)
                    .receive(on: DispatchQueue.main)
                    .sink { [weak self] status in
                        if status == .failed { self?.fail() }
                    }
                    .store(in: &self.subscriptions)

                active.publisher(for: \.timeControlStatus)
                    .receive(on: DispatchQueue.main)
                    .sink { [weak self] status in
                        guard let self, self.activeChannelID == channel.id else { return }
                        if status == .playing {
                            self.state = .playing
                        }
                    }
                    .store(in: &self.subscriptions)

                active.play()
            } catch {
                if !Task.isCancelled {
                    self?.fail()
                }
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        subscriptions.removeAll()
        player?.pause()
        player = nil
        activeChannelID = nil
        state = .idle
    }

    private func fail() {
        subscriptions.removeAll()
        player?.pause()
        player = nil
        state = .failed
    }
}

struct HeroPreviewBar: View {
    let channel: Channel?
    let isFavorite: Bool
    let nowNext: EPGNowNext?
    @ObservedObject var preview: PreviewController

    var body: some View {
        let accent = channel.map(Theme.accentColor(for:)) ?? Theme.accent
        let isPreviewingThis = channel != nil && preview.activeChannelID == channel?.id

        HStack(spacing: 28) {
            if let channel {
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [accent.opacity(0.95), accent.opacity(0.55)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    Text(Theme.monogram(for: channel.name))
                        .font(.system(size: 30, weight: .black, design: .rounded))
                        .foregroundStyle(.white)
                }
                .frame(width: 82, height: 82)
                .shadow(color: accent.opacity(0.45), radius: 12, y: 4)

                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 12) {
                        Text(channel.name)
                            .font(.title2.bold())
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        if isFavorite {
                            Image(systemName: "star.fill")
                                .font(.callout)
                                .foregroundStyle(Theme.gold)
                        }
                    }

                    if let nowNext {
                        VStack(alignment: .leading, spacing: 6) {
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
                            .frame(maxWidth: 460, maxHeight: 5)
                            if let next = nowNext.next {
                                Text("Next: \(next.title) (\(next.timeRange))")
                                    .font(.caption2)
                                    .foregroundStyle(.white.opacity(0.55))
                                    .lineLimit(1)
                            }
                        }
                    }

                    HStack(spacing: 10) {
                        if let country = channel.country {
                            Text(country)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white.opacity(0.85))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(Capsule().fill(Color.white.opacity(0.10)))
                        }
                        if let category = channel.category {
                            Text(category)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white.opacity(0.75))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(Capsule().fill(Color.white.opacity(0.08)))
                        }
                        statusPill(isPreviewingThis: isPreviewingThis, available: channel.available)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text("KoolTV Live")
                        .font(.title2.bold())
                        .foregroundStyle(.white)
                    Text("Select a channel to watch live, or hold Select to favourite.")
                        .font(.callout)
                        .foregroundStyle(.white.opacity(0.65))
                }
            }

            Spacer(minLength: 16)

            // 16:9 Non-focusable Live Mini-Player
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.black.opacity(0.75))

                if let channel {
                    if isPreviewingThis, let player = preview.player {
                        PreviewVideoLayer(player: player)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    } else {
                        ZStack {
                            LinearGradient(
                                colors: [accent.opacity(0.22), Color.black.opacity(0.85)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                            VStack(spacing: 6) {
                                Image(systemName: "play.tv")
                                    .font(.title2)
                                    .foregroundStyle(.white.opacity(0.45))
                                Text(isPreviewingThis && preview.state == .loading ? "Connecting…" : "Live Preview")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.white.opacity(0.5))
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }

                    if isPreviewingThis && preview.state == .loading {
                        ProgressView()
                            .tint(.white)
                    }

                    if isPreviewingThis && preview.state == .playing {
                        VStack {
                            HStack {
                                HStack(spacing: 5) {
                                    Circle()
                                        .fill(Theme.accent)
                                        .frame(width: 7, height: 7)
                                    Text("LIVE")
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundStyle(.white)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Capsule().fill(Color.black.opacity(0.72)))
                                Spacer()
                            }
                            Spacer()
                        }
                        .padding(10)
                    }
                }
            }
            .frame(width: 288, height: 162)
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(
                        isPreviewingThis && preview.state == .playing
                            ? Theme.accent.opacity(0.75)
                            : Color.white.opacity(0.12),
                        lineWidth: 1.5
                    )
            )
        }
        .padding(.horizontal, 26)
        .padding(.vertical, 16)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(Theme.surface)
                LinearGradient(
                    colors: [accent.opacity(0.20), .clear],
                    startPoint: .leading,
                    endPoint: .center
                )
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            }
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Theme.border, lineWidth: 1)
        )
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private func statusPill(isPreviewingThis: Bool, available: Bool) -> some View {
        if !available {
            Text("Unavailable")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.red.opacity(0.9))
        } else if isPreviewingThis && preview.state == .playing {
            HStack(spacing: 6) {
                Circle().fill(Theme.accent).frame(width: 8, height: 8)
                Text("Live Preview")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
            }
        } else if isPreviewingThis && preview.state == .loading {
            Text("Loading preview…")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.7))
        } else {
            Text("Hold Select to favourite · Stay 3s to preview")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.55))
        }
    }
}
