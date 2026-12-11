import Foundation
import AVFoundation
import MediaPlayer
import Network
import AuthenticationServices
import CryptoKit
import UIKit
import Observation

/// Swift wrapper around the Rust librespot engine (built into the app as a static library).
/// The engine registers this iPhone as a Spotify Connect device ("LiteSpot") and plays audio itself.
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

    static let deviceName = "LiteSpot (\(UIDevice.current.name))"

    var status: Status = .off
    var hasCredentials = false
    var isBusy = false
    var quality: Quality = Quality(rawValue: UserDefaults.standard.integer(forKey: "quality")) ?? .best {
        didSet { UserDefaults.standard.set(quality.rawValue, forKey: "quality") }
    }
    /// Set by PlayerStore. Not observed by SwiftUI, so engine events never re-render the whole UI.
    @ObservationIgnored var onEvent: ((Int32) -> Void)?
    /// Playback truth straight from the engine (the Web API lags behind by a second or more).
    @ObservationIgnored private(set) var localPlaying = false
    @ObservationIgnored private var localPosition = 0
    @ObservationIgnored private var localPositionAt = Date()

    func localProgress(at date: Date = Date()) -> Int {
        localPlaying ? localPosition + Int(date.timeIntervalSince(localPositionAt) * 1000) : localPosition
    }

    @ObservationIgnored private(set) var deviceID: String?
    @ObservationIgnored private var authSession: ASWebAuthenticationSession?
    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private let anchor = EngineAnchor()

    private let cacheDir: String = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("engine", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.path
    }()

    private init() {
        hasCredentials = ls_has_credentials(cacheDir)
        ls_set_callback { kind, position in
            DispatchQueue.main.async { Engine.shared.handle(kind: kind, position: position) }
        }
        observeAudioSession()
    }

    var isReady: Bool { status == .ready }

    // MARK: Lifecycle

    func startIfPossible() {
        guard hasCredentials, status == .off || isError else { return }
        start(token: nil)
    }

    private var isError: Bool { if case .error = status { return true } else { return false } }

    func start(token: String?) {
        activateAudioSession()
        status = .connecting
        _ = ls_start(cacheDir, Self.deviceName, token ?? "", Int32(quality.rawValue))
    }

    func restart() {
        guard hasCredentials else { return }
        start(token: nil)
    }

    /// Called when the app comes to the foreground: reconnect if iOS dropped the connection.
    func ensureRunning() {
        let s = ls_status()
        if hasCredentials && (s == 0 || s == 3) { start(token: nil) }
    }

    func logout() {
        ls_logout(cacheDir)
        hasCredentials = false
        status = .off
        deviceID = nil
    }

    private func handle(kind: Int32, position: UInt32) {
        switch kind {
        case 0:
            status = .ready
            hasCredentials = true
            if let p = ls_copy_device_id() { deviceID = String(cString: p); ls_free_string(p) }
        case 9:
            var msg = "Unbekannter Fehler"
            if let p = ls_copy_error() { msg = String(cString: p); ls_free_string(p) }
            status = .error(msg)
        case 10:
            status = .off
        case 1:
            localPlaying = true; localPosition = Int(position); localPositionAt = Date()
        case 2:
            localPlaying = false; localPosition = Int(position); localPositionAt = Date()
        case 3:
            localPlaying = false
        case 5, 7:
            localPosition = Int(position); localPositionAt = Date()
        case 11:
            activateAudioSession()
            AudioOutput.shared.start()
            return
        case 12:
            AudioOutput.shared.stop()
            return
        default:
            break
        }
        onEvent?(kind)
    }

    func copyLog() -> String {
        guard let p = ls_copy_log() else { return "" }
        defer { ls_free_string(p) }
        return String(cString: p)
    }

    // MARK: Direct control (instant, works from the lock screen)

    func playPause() { _ = ls_play_pause() }
    func play() { _ = ls_play() }
    func pause() { _ = ls_pause() }
    func next() { _ = ls_next() }
    func previous() { _ = ls_prev() }
    func seek(_ ms: Int) { _ = ls_seek(UInt32(max(ms, 0))) }

    // MARK: Audio session

    private func activateAudioSession() {
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.playback, mode: .default, policy: .longFormAudio)
        try? s.setActive(true)
    }

    private func observeAudioSession() {
        let nc = NotificationCenter.default
        nc.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { note in
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            if type == .began {
                _ = ls_pause()
            } else if let o = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt,
                      AVAudioSession.InterruptionOptions(rawValue: o).contains(.shouldResume) {
                try? AVAudioSession.sharedInstance().setActive(true)
                _ = ls_play()
            }
        }
        nc.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { note in
            guard let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable else { return }
            _ = ls_pause() // headphones unplugged / disconnected
        }
    }

    // MARK: One-time login for playback (OAuth PKCE, loopback redirect like librespot)

    private static let clientID = "65b708073fc0480ea92a077233ca87bd"
    private static let port: UInt16 = 8898
    private static var redirect: String { "http://127.0.0.1:\(port)/login" }

    func activate() async {
        isBusy = true
        defer { isBusy = false; stopListener() }
        let verifier = Self.randomString(64)
        var comps = URLComponents(string: "https://accounts.spotify.com/authorize")!
        comps.queryItems = [
            .init(name: "client_id", value: Self.clientID),
            .init(name: "response_type", value: "code"),
            .init(name: "redirect_uri", value: Self.redirect),
            .init(name: "code_challenge_method", value: "S256"),
            .init(name: "code_challenge", value: Self.challenge(verifier)),
            .init(name: "scope", value: "streaming"),
        ]
        do {
            let code = try await waitForCode(authURL: comps.url!)
            let token = try await exchange(code: code, verifier: verifier)
            start(token: token)
        } catch let e as ASWebAuthenticationSessionError where e.code == .canceledLogin {
        } catch {
            status = .error(error.localizedDescription)
        }
    }

    private func waitForCode(authURL: URL) async throws -> String {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<String, Error>) in
            var finished = false
            let finish: (Result<String, Error>) -> Void = { [weak self] result in
                DispatchQueue.main.async {
                    guard !finished else { return }
                    finished = true
                    self?.authSession?.cancel()
                    cont.resume(with: result)
                }
            }
            do {
                let params = NWParameters.tcp
                params.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: Self.port)!)
                params.allowLocalEndpointReuse = true
                let l = try NWListener(using: params)
                l.newConnectionHandler = { conn in
                    conn.start(queue: .main)
                    conn.receive(minimumIncompleteLength: 1, maximumLength: 16384) { data, _, _, _ in
                        let req = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                        let path = req.split(separator: " ").dropFirst().first.map(String.init) ?? ""
                        let items = URLComponents(string: "http://127.0.0.1" + path)?.queryItems ?? []
                        let html = "<html><body style='font-family:-apple-system;background:#000;color:#fff;text-align:center;padding-top:30vh'><h2>Fertig ✓</h2><p>Du kannst zu LiteSpot zurück.</p></body></html>"
                        let resp = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(html.utf8.count)\r\nConnection: close\r\n\r\n\(html)"
                        conn.send(content: resp.data(using: .utf8), completion: .contentProcessed { _ in conn.cancel() })
                        if let code = items.first(where: { $0.name == "code" })?.value {
                            finish(.success(code))
                        } else if let err = items.first(where: { $0.name == "error" })?.value {
                            finish(.failure(NSError(domain: "LiteSpot", code: 1, userInfo: [NSLocalizedDescriptionKey: "Spotify meldet: \(err)"])))
                        }
                    }
                }
                l.start(queue: .main)
                listener = l
            } catch {
                finish(.failure(error))
                return
            }

            let s = ASWebAuthenticationSession(url: authURL, callbackURLScheme: "litespot") { url, error in
                if let error { finish(.failure(error)) }
                else if url != nil { finish(.failure(NSError(domain: "LiteSpot", code: 2))) }
            }
            s.presentationContextProvider = anchor
            s.prefersEphemeralWebBrowserSession = false
            authSession = s
            s.start()
        }
    }

    private func stopListener() {
        listener?.cancel()
        listener = nil
        authSession = nil
    }

    private func exchange(code: String, verifier: String) async throws -> String {
        var req = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let params = [
            "grant_type": "authorization_code",
            "code": code,
            "redirect_uri": Self.redirect,
            "client_id": Self.clientID,
            "code_verifier": verifier,
        ]
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        req.httpBody = params.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? $0.value)" }
            .joined(separator: "&").data(using: .utf8)
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard (resp as? HTTPURLResponse)?.statusCode == 200,
              let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let token = obj["access_token"] as? String else {
            throw NSError(domain: "LiteSpot", code: 3, userInfo: [NSLocalizedDescriptionKey: "Token-Fehler: \(String(data: data, encoding: .utf8) ?? "")"])
        }
        return token
    }

    private static func randomString(_ n: Int) -> String {
        let chars = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789")
        return String((0..<n).map { _ in chars.randomElement()! })
    }

    private static func challenge(_ v: String) -> String {
        Data(SHA256.hash(data: Data(v.utf8))).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

private final class EngineAnchor: NSObject, ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.compactMap(\.keyWindow).first ?? ASPresentationAnchor()
    }
}

// MARK: - Audio output (pulls PCM from the engine; handles AirPods/route changes)

final class AudioOutput {
    static let shared = AudioOutput()
    private let engine = AVAudioEngine()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)!
    private var wantRunning = false

    private init() {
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
        NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            // Route changed (e.g. AirPods connected): restart if we were playing.
            guard let self, self.wantRunning else { return }
            self.engine.prepare()
            try? self.engine.start()
        }
    }

    func start() {
        wantRunning = true
        guard !engine.isRunning else { return }
        engine.prepare()
        do { try engine.start() } catch {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                guard let self, self.wantRunning, !self.engine.isRunning else { return }
                try? self.engine.start()
            }
        }
    }

    /// Paused = no render callbacks = no CPU.
    func stop() {
        wantRunning = false
        engine.pause()
    }
}

// MARK: - Lock screen / Control Center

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
        c.playCommand.addTarget { _ in Task { @MainActor in await player.remote(.play) }; return .success }
        c.pauseCommand.addTarget { _ in Task { @MainActor in await player.remote(.pause) }; return .success }
        c.togglePlayPauseCommand.addTarget { _ in Task { @MainActor in await player.remote(.toggle) }; return .success }
        c.nextTrackCommand.addTarget { _ in Task { @MainActor in await player.remote(.next) }; return .success }
        c.previousTrackCommand.addTarget { _ in Task { @MainActor in await player.remote(.previous) }; return .success }
        c.changePlaybackPositionCommand.addTarget { e in
            guard let e = e as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            Task { @MainActor in await player.remote(.seek(Int(e.positionTime * 1000))) }
            return .success
        }
    }

    nonisolated static func makeArtwork(_ data: Data) -> MPMediaItemArtwork? {
        guard let img = UIImage(data: data) else { return nil }
        return MPMediaItemArtwork(boundsSize: img.size) { _ in img }
    }

    func update(state: PlaybackState?, fetchedAt: Date, local: Bool) {
        let center = MPNowPlayingInfoCenter.default()
        guard local, let s = state, let t = s.item else {
            center.nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: t.name,
            MPMediaItemPropertyArtist: t.artistLine,
            MPMediaItemPropertyAlbumTitle: t.album?.name ?? "",
            MPMediaItemPropertyPlaybackDuration: Double(t.durationMs) / 1000,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: Double(s.progressMs) / 1000 + (s.isPlaying ? Date().timeIntervalSince(fetchedAt) : 0),
            MPNowPlayingInfoPropertyPlaybackRate: s.isPlaying ? 1.0 : 0.0,
        ]
        let url = art(t.album?.images, small: true)
        if url == artworkURL, let artwork { info[MPMediaItemPropertyArtwork] = artwork }
        center.nowPlayingInfo = info
        center.playbackState = s.isPlaying ? .playing : .paused

        if url != artworkURL, let url {
            artworkURL = url
            artwork = nil
            Task {
                guard let result = try? await URLSession.shared.data(from: url),
                      let a = Self.makeArtwork(result.0) else { return }
                guard url == self.artworkURL else { return }
                self.artwork = a
                var i = center.nowPlayingInfo ?? [:]
                i[MPMediaItemPropertyArtwork] = a
                center.nowPlayingInfo = i
            }
        }
    }
}
