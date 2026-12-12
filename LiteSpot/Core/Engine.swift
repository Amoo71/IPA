import Foundation
import AVFoundation
import MediaPlayer
import UIKit
import Observation

/// Swift wrapper around the Rust librespot engine (built into the app as a static library).
/// The engine plays audio itself and is controlled directly – no Web API round trips.
@MainActor
@Observable
final class Engine {
    static let shared = Engine()

    enum Status: Equatable { case off, connecting, ready, error(String) }

    enum Quality: Int, CaseIterable, Identifiable {
        case best = 320, normal = 160, saver = 96
        var id: Int { rawValue }
        var label: String {
            switch self {
            case .best: return "Beste Qualität (320 kbit/s)"
            case .normal: return "Normal (160 kbit/s)"
            case .saver: return "Data Saver (96 kbit/s)"
            }
        }
    }

    static let deviceName = "LiteSpot (iPhone)"

    var status: Status = .off
    var hasCredentials = false
    var quality: Quality = Quality(rawValue: UserDefaults.standard.integer(forKey: "quality")) ?? .best

    @ObservationIgnored private(set) var deviceID: String?
    @ObservationIgnored private(set) var username: String?
    /// Set by PlayerStore; not observed by SwiftUI, so engine events never re-render the whole UI.
    @ObservationIgnored var onEvent: ((Int32, UInt32, String?) -> Void)?

    let cacheDir: String = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("engine", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.path
    }()

    private init() {
        hasCredentials = ls_has_credentials(cacheDir)
        ls_set_callback { kind, value, json in
            let payload = json.map { String(cString: $0) }
            DispatchQueue.main.async { Engine.shared.handle(kind: kind, value: value, json: payload) }
        }
    }

    var isReady: Bool { status == .ready }
    var isConnecting: Bool { status == .connecting }

    // MARK: Lifecycle

    /// `token` is only needed right after a login; afterwards stored credentials are used.
    func start(token: String?) {
        status = .connecting
        _ = ls_start(cacheDir, Self.deviceName, token ?? "", Int32(quality.rawValue))
    }

    /// Reconnect if iOS dropped the connection while the app was suspended.
    func ensureRunning() {
        let s = ls_status()
        if hasCredentials && (s == 0 || s == 3) && status != .connecting { start(token: nil) }
    }

    func setQuality(_ q: Quality) {
        quality = q
        UserDefaults.standard.set(q.rawValue, forKey: "quality")
        if hasCredentials { start(token: nil) }
    }

    func stop() {
        ls_stop()
        status = .off
    }

    func logout() {
        ls_logout(cacheDir)
        hasCredentials = false
        status = .off
        deviceID = nil
        username = nil
    }

    private func handle(kind: Int32, value: UInt32, json: String?) {
        switch kind {
        case 0:
            status = .ready
            hasCredentials = true
            if let json, let data = json.data(using: .utf8),
               let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                deviceID = o["device_id"] as? String
                username = o["username"] as? String
            }
        case 9:
            var msg = "Unbekannter Fehler"
            if let p = ls_copy_error() { msg = String(cString: p); ls_free_string(p) }
            status = .error(msg)
        case 10:
            status = .off
        case 11:
            AudioOutput.shared.engineWantsOutput(true)
            return
        case 12:
            AudioOutput.shared.engineWantsOutput(false)
            return
        default:
            break
        }
        onEvent?(kind, value, json)
    }

    // MARK: Control (instant – handled by the local engine)

    @discardableResult
    func load(context: String, track: String?, shuffle: Bool) -> Bool {
        ls_load_context(context, track ?? "", shuffle) == 0
    }

    @discardableResult
    func load(tracks: [String], index: Int, shuffle: Bool) -> Bool {
        ls_load_tracks(tracks.joined(separator: "\n"), UInt32(max(index, 0)), shuffle) == 0
    }

    @discardableResult
    func addToQueue(_ uri: String) -> Bool { ls_add_to_queue(uri) == 0 }

    func playPause() { _ = ls_play_pause() }
    func play() { _ = ls_play() }
    func pause() { _ = ls_pause() }
    func next() { _ = ls_next() }
    func previous() { _ = ls_prev() }
    func seek(_ ms: Int) { _ = ls_seek(UInt32(max(ms, 0))) }
    func setShuffle(_ on: Bool) { _ = ls_shuffle(on) }
    func setRepeat(_ mode: Int) { _ = ls_repeat(Int32(mode)) }

    func copyLog() -> String {
        guard let p = ls_copy_log() else { return "" }
        defer { ls_free_string(p) }
        return String(cString: p)
    }

    nonisolated static func log(_ message: String) {
        ls_log(message)
    }
}

// MARK: - Audio output: AVAudioEngine pulls PCM from the engine (handles AirPods / route changes)

final class AudioOutput {
    static let shared = AudioOutput()

    private let engine = AVAudioEngine()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)!
    private var configured = false
    private var engineWants = false
    private var toneUntil = Date.distantPast

    private init() {}

    private func configureIfNeeded() {
        guard !configured else { return }
        configured = true
        let node = AVAudioSourceNode(format: format) { _, _, frameCount, abl -> OSStatus in
            let buffers = UnsafeMutableAudioBufferListPointer(abl)
            guard buffers.count >= 2,
                  let l = buffers[0].mData?.assumingMemoryBound(to: Float.self),
                  let r = buffers[1].mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            _ = ls_render(l, r, frameCount)
            return noErr
        }
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)

        let nc = NotificationCenter.default
        nc.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            guard let self else { return }
            Engine.log("audio route/config changed → \(self.routeName)")
            if self.engineWants { self.startEngine() }
        }
        nc.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { note in
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            if type == .began {
                Engine.log("audio interrupted")
                _ = ls_pause()
            } else if let o = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt,
                      AVAudioSession.InterruptionOptions(rawValue: o).contains(.shouldResume) {
                _ = ls_play()
            }
        }
        nc.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { note in
            guard let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable else { return }
            _ = ls_pause() // headphones unplugged / AirPods taken out
        }
        nc.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            Engine.log("media services reset")
            if self.engineWants { self.startEngine() }
        }
    }

    var routeName: String {
        AVAudioSession.sharedInstance().currentRoute.outputs.map(\.portName).joined(separator: ", ")
    }

    func engineWantsOutput(_ on: Bool) {
        engineWants = on
        if on { startEngine() } else if Date() > toneUntil { stopEngine() }
    }

    /// Plays a short beep through the exact same path the music uses.
    func testTone() {
        ls_test_tone()
        toneUntil = Date().addingTimeInterval(1.0)
        startEngine()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) { [weak self] in
            guard let self, !self.engineWants else { return }
            self.stopEngine()
        }
    }

    private func startEngine() {
        configureIfNeeded()
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, options: [])
            try session.setActive(true)
        } catch {
            Engine.log("AVAudioSession error: \(error.localizedDescription)")
        }
        if engine.isRunning {
            ls_set_output_running(true)
            return
        }
        engine.prepare()
        do {
            try engine.start()
            ls_set_output_running(true)
            Engine.log("audio output running → \(routeName)")
        } catch {
            ls_set_output_running(false)
            Engine.log("AVAudioEngine start failed: \(error.localizedDescription) – retrying")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                guard let self, self.engineWants, !self.engine.isRunning else { return }
                do {
                    try self.engine.start()
                    ls_set_output_running(true)
                    Engine.log("audio output running (retry) → \(self.routeName)")
                } catch {
                    Engine.log("AVAudioEngine retry failed: \(error.localizedDescription)")
                }
            }
        }
    }

    /// Paused = no render callbacks = no CPU.
    private func stopEngine() {
        ls_set_output_running(false)
        engine.pause()
    }
}

// MARK: - Lock screen / Control Center / headphone buttons

@MainActor
final class NowPlaying {
    static let shared = NowPlaying()
    private var artworkURL: URL?
    private var artwork: MPMediaItemArtwork?
    private var configured = false

    func configure(player: PlayerStore) {
        guard !configured else { return }
        configured = true
        let c = MPRemoteCommandCenter.shared()
        c.playCommand.addTarget { _ in Task { @MainActor in player.resume() }; return .success }
        c.pauseCommand.addTarget { _ in Task { @MainActor in player.pause() }; return .success }
        c.togglePlayPauseCommand.addTarget { _ in Task { @MainActor in player.togglePlay() }; return .success }
        c.nextTrackCommand.addTarget { _ in Task { @MainActor in player.next() }; return .success }
        c.previousTrackCommand.addTarget { _ in Task { @MainActor in player.previous() }; return .success }
        c.changePlaybackPositionCommand.addTarget { e in
            guard let e = e as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            Task { @MainActor in player.seek(Int(e.positionTime * 1000)) }
            return .success
        }
    }

    nonisolated static func makeArtwork(_ data: Data) -> MPMediaItemArtwork? {
        guard let img = UIImage(data: data) else { return nil }
        return MPMediaItemArtwork(boundsSize: img.size) { _ in img }
    }

    func clear() {
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    func update(player: PlayerStore) {
        let center = MPNowPlayingInfoCenter.default()
        // In the remote mode the Spotify app owns the lock screen.
        guard player.mode == .engine, let t = player.track else {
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
                guard let result = try? await URLSession.shared.data(from: url),
                      let a = Self.makeArtwork(result.0), url == self.artworkURL else { return }
                self.artwork = a
                var i = center.nowPlayingInfo ?? [:]
                i[MPMediaItemPropertyArtwork] = a
                center.nowPlayingInfo = i
            }
        }
    }
}
