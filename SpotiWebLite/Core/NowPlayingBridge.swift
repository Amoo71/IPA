import Foundation
import MediaPlayer
import UIKit

/// Mirrors the web player's now-playing info to the lock screen / Control Center,
/// and routes the lock screen buttons back into the web player.
@MainActor
final class NowPlayingBridge {
    static let shared = NowPlayingBridge()
    private var artworkURL: URL?
    private var artwork: MPMediaItemArtwork?
    private var registered = false

    func update(_ s: WebPlayer.State?) {
        let center = MPNowPlayingInfoCenter.default()
        guard Appearance.shared.lockScreen, let s else {
            center.nowPlayingInfo = nil
            return
        }
        if !registered { registerCommands() }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: s.title,
            MPMediaItemPropertyArtist: s.artist,
            MPMediaItemPropertyAlbumTitle: s.album,
            MPMediaItemPropertyPlaybackDuration: Double(s.durationMs) / 1000,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: Double(s.positionMs) / 1000,
            MPNowPlayingInfoPropertyPlaybackRate: s.playing ? 1.0 : 0.0,
        ]
        if s.artwork == artworkURL, let artwork { info[MPMediaItemPropertyArtwork] = artwork }
        center.nowPlayingInfo = info
        center.playbackState = s.playing ? .playing : .paused

        guard s.artwork != artworkURL else { return }
        artworkURL = s.artwork
        artwork = nil
        guard let url = s.artwork else { return }
        Task {
            guard let data = try? await URLSession.shared.data(from: url).0,
                  let img = UIImage(data: data) else {
                if url == self.artworkURL { self.artworkURL = nil }      // weak network: next update tries again
                return
            }
            guard url == self.artworkURL else { return }
            let a = MPMediaItemArtwork(boundsSize: img.size) { _ in img }
            self.artwork = a
            var i = center.nowPlayingInfo ?? [:]
            i[MPMediaItemPropertyArtwork] = a
            center.nowPlayingInfo = i
        }
    }

    private func registerCommands() {
        registered = true
        let c = MPRemoteCommandCenter.shared()
        c.playCommand.addTarget { _ in Task { @MainActor in Playback.command("play") }; return .success }
        c.pauseCommand.addTarget { _ in Task { @MainActor in Playback.command("pause") }; return .success }
        c.togglePlayPauseCommand.addTarget { _ in Task { @MainActor in Playback.command("toggle") }; return .success }
        c.nextTrackCommand.addTarget { _ in Task { @MainActor in Playback.command("next") }; return .success }
        c.previousTrackCommand.addTarget { _ in Task { @MainActor in Playback.command("prev") }; return .success }
        c.changePlaybackPositionCommand.addTarget { e in
            guard let e = e as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let ms = Int(e.positionTime * 1000)
            Task { @MainActor in Playback.command("seek", ms) }
            return .success
        }
    }
}
