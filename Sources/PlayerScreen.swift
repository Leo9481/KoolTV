import SwiftUI
import AVKit
import Combine

struct PlayerScreen: View {
    let channel: Channel
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?
    @State private var failure = false
    @State private var loading = true
    @State private var attempt = 0
    @State private var subscriptions = Set<AnyCancellable>()

    var body: some View {
        ZStack {
            VideoPlayer(player: player).ignoresSafeArea()
            if failure {
                VStack(spacing: 24) {
                    Text(channel.available ? "Unable to play \(channel.name)." : "\(channel.name) is unavailable.")
                    Button("Retry") { attempt += 1 }
                    Button("Back to channels") { dismiss() }
                }.padding().background(.regularMaterial)
            } else if loading { ProgressView("Loading channel") }
        }
        .task(id: attempt) {
            stop()
            failure = false
            loading = true
            do {
                let url = try await store.provider.playback(for: channel)
                try Task.checkCancellation()
                let item = AVPlayerItem(url: url)
                let active = AVPlayer(playerItem: item)
                player = active
                item.publisher(for: \.status).receive(on: DispatchQueue.main).sink {
                    if $0 == .failed { failure = true }
                }.store(in: &subscriptions)
                active.publisher(for: \.timeControlStatus).receive(on: DispatchQueue.main).sink {
                    loading = $0 == .waitingToPlayAtSpecifiedRate
                }.store(in: &subscriptions)
                NotificationCenter.default.publisher(for: .AVPlayerItemFailedToPlayToEndTime, object: item)
                    .receive(on: DispatchQueue.main).sink { _ in failure = true }.store(in: &subscriptions)
                active.play()
            } catch { if !Task.isCancelled { failure = true } }
        }.onDisappear { stop() }
    }

    private func stop() {
        subscriptions.removeAll()
        player?.pause()
        player = nil
    }
}
