import Foundation
import Observation
import UIKit
import AVFoundation
import MediaPlayer

/// Multi-source playback: local files, Audius streaming, Spotify remote control.
@MainActor
@Observable
final class PlayerStore {
    enum Mode: String { case local, audius, spotifyRemote, spotifyWeb }

    var track: NowTrack?
    var isPlaying = false
    var isLoading = false
    var shuffle = false
    var repeatMode = 0          // 0 off, 1 context, 2 track
    var toast: String?
    var mode: Mode = .audius
    var queue: [NowTrack] = []
    var queueIndex = 0

    @ObservationIgnored private(set) var positionMs = 0
    @ObservationIgnored private(set) var positionAt = Date()
    var positionEpoch = 0

    // Audio engine for local files & Audius
    @ObservationIgnored private var avPlayer: AVPlayer?
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var itemObserver: NSKeyValueObservation?
    @ObservationIgnored private var endObserver: NSObjectProtocol?
    @ObservationIgnored private let api: SpotifyAPI?
    @ObservationIgnored private var toastTask: Task<Void, Never>?
    @ObservationIgnored private var pollTask: Task<Void, Never>?

    init(api: SpotifyAPI? = nil) {
        self.api = api
        setupAudioSession()
        setupRemoteCommands()
        setupEndObserver()
        SpotifyWebEngine.shared.onState = { [weak self] s in self?.applyWeb(s) }
    }

    private var web: SpotifyWebEngine { .shared }

    // MARK: Spotify web player mirror

    private func applyWeb(_ s: SpotifyWebEngine.State) {
        // Only take over when the web player is actually playing, or we are already mirroring it.
        guard s.playing || mode == .spotifyWeb else { return }
        if mode != .spotifyWeb {
            stopAVPlayer()
            stopPolling()
            queue = []
            mode = .spotifyWeb
        }
        let t = NowTrack(uri: "spotifyweb:\(s.title)|\(s.artist)", name: s.title, artists: [s.artist],
                         album: s.album, coverURL: s.artwork, durationMs: s.durationMs, source: .spotify)
        var changed = false
        if t != track { track = t; changed = true }
        if isLoading { isLoading = false }
        if isPlaying != s.playing { isPlaying = s.playing; changed = true }
        if changed || abs(progress(at: Date()) - s.positionMs) > 1500 { setPosition(s.positionMs); changed = true }
        if changed { updateNowPlaying() }
    }

    // MARK: Audio session

    private func setupAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .default, options: [])
        try? session.setActive(true)

        NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            Task { @MainActor [weak self] in
                if type == .began { self?.pause() }
                else if let o = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt,
                        AVAudioSession.InterruptionOptions(rawValue: o).contains(.shouldResume) {
                    self?.resume()
                }
            }
        }
        NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable else { return }
            Task { @MainActor [weak self] in self?.pause() }
        }
    }

    private func setupEndObserver() {
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.handleTrackEnd() }
        }
    }

    // MARK: Progress

    func progress(at date: Date) -> Int {
        guard isPlaying else { return positionMs }
        let p = positionMs + Int(date.timeIntervalSince(positionAt) * 1000)
        return min(p, track?.durationMs ?? p)
    }

    private func setPosition(_ ms: Int) {
        positionMs = ms
        positionAt = Date()
        positionEpoch &+= 1
    }

    // MARK: - Play commands

    /// Play a list of tracks at a given index.
    func play(tracks: [NowTrack], at index: Int = 0) {
        guard !tracks.isEmpty else { return }
        queue = shuffle ? tracks.shuffled() : tracks
        queueIndex = max(0, min(index, queue.count - 1))
        playCurrentQueueItem()
    }

    /// Play a single track.
    func playSingle(_ track: NowTrack) {
        play(tracks: [track], at: 0)
    }

    private func playCurrentQueueItem() {
        guard queueIndex < queue.count else {
            stop()
            return
        }
        let t = queue[queueIndex]
        if t.source != .spotify, mode == .spotifyWeb || web.state?.playing == true { web.command("pause") }
        self.track = t
        isLoading = true
        isPlaying = false
        setPosition(0)

        switch t.source {
        case .local:
            playLocal(t)
        case .audius:
            playAudius(t)
        case .spotify:
            playSpotifyRemote(t)
        }
        updateNowPlaying()
    }

    // MARK: Local playback

    private func playLocal(_ t: NowTrack) {
        guard let fileName = t.localFileName else { return }
        let url = LocalFileManager.shared.fileURL(for: LocalTrack(
            id: fileName, title: t.name, artist: t.artistLine,
            album: t.album, durationMs: t.durationMs,
            fileName: fileName, artworkFile: nil
        ))
        mode = .local
        startAVPlayer(url: url)
    }

    // MARK: Audius playback

    private func playAudius(_ t: NowTrack) {
        guard let id = t.audiusID,
              let url = AudiusAPI.shared.streamURL(trackID: id) else {
            showToast("Stream-URL nicht verfügbar")
            isLoading = false
            return
        }
        mode = .audius
        startAVPlayer(url: url)
    }

    // MARK: AVPlayer (shared for local + Audius)

    private func startAVPlayer(url: URL) {
        stopAVPlayer()

        let item = AVPlayerItem(url: url)
        avPlayer = AVPlayer(playerItem: item)

        // Observe when ready to play
        itemObserver = item.observe(\.status) { [weak self] item, _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch item.status {
                case .readyToPlay:
                    self.avPlayer?.play()
                    self.isPlaying = true
                    self.isLoading = false
                    self.startTimeTracking()
                case .failed:
                    self.isLoading = false
                    self.showToast("Abspielen fehlgeschlagen")
                default:
                    break
                }
            }
        }
    }

    private func stopAVPlayer() {
        if let obs = timeObserver { avPlayer?.removeTimeObserver(obs); timeObserver = nil }
        itemObserver?.invalidate(); itemObserver = nil
        avPlayer?.pause()
        avPlayer = nil
    }

    private func startTimeTracking() {
        guard let player = avPlayer else { return }
        if let obs = timeObserver { player.removeTimeObserver(obs) }
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self] time in
            Task { @MainActor [weak self] in
                self?.setPosition(Int(time.seconds * 1000))
            }
        }
    }

    // MARK: Spotify remote

    private func playSpotifyRemote(_ t: NowTrack) {
        stopAVPlayer()
        mode = .spotifyWeb
        web.play(uri: t.uri)
        showToast("Spielt über Spotify Web …")
    }

    private func playSpotifyAppRemote(_ t: NowTrack) {
        mode = .spotifyRemote
        guard let api else { return }
        isLoading = true
        Task {
            do {
                try await api.remotePlay(context: nil, uris: [t.uri], offsetURI: nil, deviceID: nil)
                isPlaying = true
                isLoading = false
                startPolling()
            } catch {
                // Try opening Spotify app
                if let url = URL(string: "spotify:") { _ = await UIApplication.shared.open(url) }
                showToast("Spotify-App wird geöffnet …")
                isLoading = false
            }
        }
    }

    // MARK: Remote polling

    private func startPolling() {
        guard mode == .spotifyRemote, pollTask == nil, let api else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if let s = try? await api.playbackState() {
                    self.isPlaying = s.isPlaying
                    self.setPosition(s.progressMs)
                    if let item = s.item {
                        let t = NowTrack(track: item)
                        if t.uri != self.track?.uri { self.track = t }
                    }
                }
                try? await Task.sleep(for: .seconds(15))
            }
        }
    }

    private func stopPolling() { pollTask?.cancel(); pollTask = nil }

    // MARK: Track end / next / prev

    private func handleTrackEnd() {
        switch repeatMode {
        case 2: // repeat track
            setPosition(0)
            avPlayer?.seek(to: .zero)
            avPlayer?.play()
        case 1: // repeat queue
            queueIndex = (queueIndex + 1) % queue.count
            playCurrentQueueItem()
        default:
            if queueIndex + 1 < queue.count {
                queueIndex += 1
                playCurrentQueueItem()
            } else {
                stop()
            }
        }
    }

    func next() {
        if mode == .spotifyWeb { web.command("next"); return }
        if mode == .spotifyRemote {
            Task { try? await api?.remoteNext(); try? await Task.sleep(for: .milliseconds(500)) }
            return
        }
        guard !queue.isEmpty else { return }
        if shuffle {
            queueIndex = Int.random(in: 0..<queue.count)
        } else if queueIndex + 1 < queue.count {
            queueIndex += 1
        } else if repeatMode == 1 {
            queueIndex = 0
        } else {
            stop(); return
        }
        playCurrentQueueItem()
    }

    func previous() {
        if mode == .spotifyWeb { web.command("prev"); return }
        if mode == .spotifyRemote {
            Task { try? await api?.remotePrevious() }
            return
        }
        // If more than 3s in, restart; otherwise go back
        if progress(at: Date()) > 3000 {
            seek(0)
            return
        }
        guard !queue.isEmpty else { return }
        queueIndex = max(0, queueIndex - 1)
        playCurrentQueueItem()
    }

    func togglePlay() {
        guard track != nil else { return }
        if isPlaying { pause() } else { resume() }
    }

    func resume() {
        if mode == .spotifyWeb {
            web.command("play")
        } else if mode == .spotifyRemote {
            Task { try? await api?.remoteResume() }
        } else {
            avPlayer?.play()
        }
        isPlaying = true
        positionAt = Date()
        updateNowPlaying()
    }

    func pause() {
        if mode == .spotifyWeb {
            positionMs = progress(at: Date())
            web.command("pause")
        } else if mode == .spotifyRemote {
            Task { try? await api?.remotePause() }
        } else {
            positionMs = progress(at: Date())
            avPlayer?.pause()
        }
        isPlaying = false
        updateNowPlaying()
    }

    func stop() {
        if mode == .spotifyWeb { web.command("pause") }
        stopAVPlayer()
        stopPolling()
        isPlaying = false
        isLoading = false
        track = nil
        NowPlaying.shared.clear()
    }

    func seek(_ ms: Int) {
        setPosition(max(ms, 0))
        if mode == .spotifyWeb {
            web.command("seek", max(ms, 0))
        } else if mode == .spotifyRemote {
            Task { try? await api?.remoteSeek(ms) }
        } else {
            avPlayer?.seek(to: CMTime(seconds: Double(ms) / 1000, preferredTimescale: 600))
        }
        updateNowPlaying()
    }

    func toggleShuffle() {
        shuffle.toggle()
        if mode == .spotifyWeb { web.command("shuffle"); return }
        if shuffle && !queue.isEmpty {
            let current = queue[queueIndex]
            queue.shuffle()
            if let i = queue.firstIndex(where: { $0.uri == current.uri }) { queueIndex = i }
        }
    }

    func cycleRepeat() {
        repeatMode = (repeatMode + 1) % 3
        if mode == .spotifyWeb { web.command("repeat") }
    }

    func addToQueue(_ t: NowTrack) {
        queue.insert(t, at: queueIndex + 1)
        showToast("Zur Warteschlange hinzugefügt")
    }

    // MARK: Now Playing (lock screen)

    private func setupRemoteCommands() {
        let c = MPRemoteCommandCenter.shared()
        c.playCommand.addTarget { [weak self] _ in Task { @MainActor in self?.resume() }; return .success }
        c.pauseCommand.addTarget { [weak self] _ in Task { @MainActor in self?.pause() }; return .success }
        c.togglePlayPauseCommand.addTarget { [weak self] _ in Task { @MainActor in self?.togglePlay() }; return .success }
        c.nextTrackCommand.addTarget { [weak self] _ in Task { @MainActor in self?.next() }; return .success }
        c.previousTrackCommand.addTarget { [weak self] _ in Task { @MainActor in self?.previous() }; return .success }
        c.changePlaybackPositionCommand.addTarget { [weak self] e in
            guard let e = e as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            Task { @MainActor in self?.seek(Int(e.positionTime * 1000)) }
            return .success
        }
    }

    func updateNowPlaying() {
        NowPlaying.shared.update(player: self)
    }

    // MARK: Toast

    func showToast(_ text: String) {
        toast = text
        toastTask?.cancel()
        toastTask = Task {
            try? await Task.sleep(for: .seconds(2.4))
            if !Task.isCancelled { toast = nil }
        }
    }
}

// MARK: - Lock screen

@MainActor
final class NowPlaying {
    static let shared = NowPlaying()
    private var artworkURL: URL?
    private var artwork: MPMediaItemArtwork?

    func clear() {
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    func update(player: PlayerStore) {
        let center = MPNowPlayingInfoCenter.default()
        guard player.mode != .spotifyRemote, let t = player.track else {
            center.nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: t.name,
            MPMediaItemPropertyArtist: t.artistLine,
            MPMediaItemPropertyAlbumTitle: t.album,
            MPMediaItemPropertyPlaybackDuration: Double(t.durationMs) / 1000,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: Double(player.progress(at: Date())) / 1000,
            MPNowPlayingInfoPropertyPlaybackRate: player.isPlaying ? 1.0 : 0.0,
        ]
        if t.coverURL == artworkURL, let artwork { info[MPMediaItemPropertyArtwork] = artwork }
        center.nowPlayingInfo = info
        center.playbackState = player.isPlaying ? .playing : .paused

        if t.coverURL != artworkURL, let url = t.coverURL {
            artworkURL = url
            artwork = nil
            Task {
                // For local files, load from disk
                let data: Data?
                if url.isFileURL {
                    data = try? Data(contentsOf: url)
                } else {
                    data = try? await URLSession.shared.data(from: url).0
                }
                guard let data, let img = UIImage(data: data) else { return }
                let a = MPMediaItemArtwork(boundsSize: img.size) { _ in img }
                guard url == self.artworkURL else { return }
                self.artwork = a
                var i = center.nowPlayingInfo ?? [:]
                i[MPMediaItemPropertyArtwork] = a
                center.nowPlayingInfo = i
            }
        }
    }
}
