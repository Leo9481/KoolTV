import XCTest
import AVFoundation

final class StationTests: XCTestCase {
    @MainActor
    func testLiveResolverPlaybackAndRemoteRecovery() async throws {
        let root = URL(string: "https://localhost:18443")!
        let provider = JSONProvider()
        let feed = root.appendingPathComponent("feed")
        let catalogue = try await provider.catalogue(at: feed)
        let channel = try XCTUnwrap(catalogue.first)
        let player = AVPlayer(url: try await provider.playback(for: channel))
        player.currentItem?.preferredForwardBufferDuration = 2
        player.automaticallyWaitsToMinimizeStalling = false
        player.play()
        defer { player.pause() }
        var played = false
        for _ in 0..<120 {
            if player.timeControlStatus == .playing && player.currentTime().seconds > 0 {
                played = true
                break
            }
            if player.currentItem?.status == .failed { break }
            try await Task.sleep(nanoseconds: 250_000_000)
        }
        XCTAssertTrue(played, "Live HLS did not advance: \(String(describing: player.currentItem?.error)), status \(player.timeControlStatus.rawValue), time \(player.currentTime().seconds).")

        let saved = Library(channels: catalogue, favorites: [channel.id]).backup
        let object = root.appendingPathComponent("backup")
        _ = try await Transport.request(object, upload: JSONEncoder().encode(saved))
        let remoteData = try await Transport.request(object)
        var freshInstall = Library()
        try freshInstall.restore(JSONDecoder().decode(Backup.self, from: remoteData), replace: true)
        XCTAssertEqual(freshInstall.favorites, [channel.id])
        XCTAssertFalse(try XCTUnwrap(freshInstall.channels.first).available)
        try freshInstall.apply(catalogue, from: feed)
        XCTAssertTrue(try XCTUnwrap(freshInstall.channels.first).available)
    }
}
