import SwiftUI
import AVFoundation
import AVKit
import Combine

struct PlayerScreen: View {
    let channel: Channel
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?
    @State private var failure = false
    @State private var failureDetail: String?
    @State private var loading = true
    @State private var attempt = 0
    @State private var subscriptions = Set<AnyCancellable>()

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
                        Button("Retry") { attempt += 1 }
                            .buttonStyle(ActionPillButtonStyle(prominent: true))
                        Button("Back to channels") { dismiss() }
                            .buttonStyle(ActionPillButtonStyle())
                    }
                    .padding(.top, 8)
                }
                .padding(48)
                .frame(maxWidth: 780)
                .background(
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .fill(Theme.surface)
                        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Theme.border, lineWidth: 1))
                )
            } else {
                VideoPlayer(player: player).ignoresSafeArea()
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
                }
            }
        }
        .preferredColorScheme(.dark)
        .task(id: attempt) {
            stop()
            failure = false
            failureDetail = nil
            loading = true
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
                active.publisher(for: \.timeControlStatus).receive(on: DispatchQueue.main).sink {
                    loading = $0 == .waitingToPlayAtSpecifiedRate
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
        }.onDisappear { stop() }
    }

    private func fail(_ detail: String? = nil) {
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
